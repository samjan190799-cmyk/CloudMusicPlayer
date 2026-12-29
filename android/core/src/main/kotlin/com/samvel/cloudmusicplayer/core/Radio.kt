package com.samvel.cloudmusicplayer.core

import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** Очередь плеера глазами радио и волны. Все обращения — на главном потоке */
interface Deck {
    /** Чья очередь играет: «radio:g14», «wave», альбом… */
    val context: String?
    val current: Song?
    /** Песни, которые ещё не звучали */
    val upcoming: List<Song>
    fun append(songs: List<Song>, context: String)
    fun replaceUpcoming(songs: List<Song>, context: String)
}

/** Очередь, которая не кончается: радио или «Моя волна» */
interface Endless {
    val context: String
    /** Впереди мало песен — добавить */
    fun work()
    fun songStarted(song: Song)
    fun favoriteChanged(song: Song, videoId: String?, isFavorite: Boolean)
    /** Поставили 👎. Возвращает, как это отменить */
    fun disliked(song: Song, videoId: String?): () -> Unit
    /** Мнение об исполнителях изменилось */
    fun tasteChanged()
    /** Очередь вернулась после перезапуска приложения */
    fun resume(upcoming: List<Song>)
}

/**
 * Один запуск станции: её плейлисты, план и ответы на ♥ и 👎. Включили другую — у неё свой запуск, и запоздавшие
 * ответы прежней до неё не дойдут. Состояние — на главном потоке (`scope`), в сеть ходят отдельные функции
 */
class RadioSession(val station: RadioStation, private val deck: Deck, private val scope: CoroutineScope) : Endless {
    override val context: String get() = station.context
    /** На YouTube что-то нашлось, но всё отсеял фильтр содержания */
    var hadSongs = false
        private set

    private val mix = RadioMix(RadioMemoryStore[station.id] ?: RadioMemory(), ContentFilter.hidesExplicit)
    /** Песни с подписями каталога: второй раз не ищем */
    private val captioned = HashMap<String, Song>()

    private val curated = RadioStations.curated(station.id).toSet()
    private val curatedSongs = HashSet<String>()
    private val seeds = RadioStations.seeds(station.id)
    /** Проверенные источники и те из них, что отложены: YouTube их не открыл */
    private val trusted = curated + seeds
    private var postponed = if (isCuratedClosed) popularFirst(curated.toList()) else emptyList()
    /** Источники, до которых ещё не дошли: сначала проверенные, потом плейлисты из поиска */
    private val playlists = ((if (isCuratedClosed) emptyList() else popularFirst(curated.toList())) + seeds.shuffled()).toMutableList()
    private val queries = station.queries.toMutableList()
    /** Плейлисты, которые однажды не ответили: пробуем ещё раз, но не бесконечно */
    private val retried = HashSet<String>()
    /** Для чего уже просили «похожее» (номера роликов) */
    private val expanded = HashSet<String>()
    private var hasChart = false
    /** Что не успело прозвучать в прошлый раз */
    private val left = mix.memory.next.takeIf { !mix.isOutdated }.orEmpty()
    private var hasStock = false
    /** Песни, с которыми станция приходит на телефон */
    private var stock = setOf<String>()
    /** Подписи каталога ждём недолго, а если он промолчал — в следующий раз ещё меньше */
    private var captionPatience = 5_000L
    /** Сколько песен подряд оказалось из другого жанра */
    private var strangersInRow = 0
    /** Чужие оказались все песни по всем запросам — жанрам больше не верим: молчащая станция хуже */
    private var ignoresGenres = false
    /** Впереди песни, подобранные по старым правилам */
    private var hasOldPlan = false

    private var isWorking = false
    /** Песни, которым только что поставили ♥: загрузить похожее (номера роликов) */
    private val newLikes = ArrayDeque<String>()
    private var needsNewPlan = false
    /** Пока план подбирался, песня могла уже прозвучать: второй раз подряд она не нужна */
    private var lastHeard = emptyList<String>()
    private var isClosed = false

    init {
        mix.forgetLikes { !RadioGuard.fits(it.song, station) }
    }

    private val isPlaying: Boolean get() = !isClosed && deck.context == context
    fun close() { isClosed = true }

    // MARK: Начало

    /**
     * Первые песни. Музыка начинается, как только их набралось несколько, — остальное подбирается уже под неё. YouTube
     * отвечает не каждой сети и не сразу: долго его не ждём, начинаем с запаса, а найденное встанет следом
     */
    suspend fun begin(): List<Song> = scope.async {
        val started = Core.now()
        fun isLate() = isClosed || Core.now() - started > 30_000
        // Ищем, пока не наберётся на первые песни
        suspend fun findFirst() {
            while (!isLate() && mix.freshCount < 8) if (!loadMore(8)) return
        }
        // Станция помнит, что на ней нравилось: пара недавних ♥ — сразу в плане
        val likedIds = mix.memory.liked.takeLast(6).shuffled().take(2).map { it.videoId }
        val liked = scope.launch { expand(likedIds, isLiked = true) }
        var search = scope.launch { findFirst(); liked.join() }
        withDeadline(startPatience) { search.join() }
        startPatience = if (search.isActive || hasStock) 2_000 else 5_000
        val ready = mutableListOf<Song>()
        while (ready.size < 4 && !isLate()) {
            if (mix.freshCount < 8) addStock()
            val next = nextSongs(8, ready.map { RadioMix.artistKey(it.artist) })
            ready += next
            // Всё, что нашлось, оказалось чужим: берём запас, потом ищем дальше и только потом сдаёмся
            if (next.isNotEmpty() || mix.freshCount > 0 || addStock()) continue
            if (!search.isActive) search = scope.launch { findFirst() }
            withDeadline(8_000) { search.join() }
            if (mix.freshCount == 0) break
        }
        ready
    }.await()

    override fun resume(upcoming: List<Song>) {
        val fitting = upcoming.filter { RadioGuard.fits(it, station, isChecked = true) }
        if (fitting.size < upcoming.size) deck.replaceUpcoming(fitting, context)
        mix.reserve(fitting)
        hasOldPlan = mix.isOutdated
        if (hasOldPlan) replan()
    }

    /** Память станции стёрли */
    fun forget() = mix.forget()

    // MARK: Что происходит с песнями

    override fun songStarted(song: Song) {
        mix.hear(song)
        lastHeard = (lastHeard + song.key).takeLast(10)
        remember()
        if (hasOldPlan) replan()
    }

    override fun favoriteChanged(song: Song, videoId: String?, isFavorite: Boolean) {
        val video = videoId ?: song.videoId ?: return
        if (!isFavorite) {
            if (!mix.unlike(video, song)) return
            mix.removeSource("RD$video")
            remember()
            replan()
            return
        }
        // Песня не из жанра станции: ♥ на ней станцию не поворачивает
        if (song.id !in captioned && !RadioGuard.fits(song, station, isChecked = true)) return
        mix.like(song, video)
        remember()
        newLikes += video
        work()
    }

    override fun disliked(song: Song, videoId: String?): () -> Unit {
        val video = videoId ?: song.videoId ?: ""
        val wasLiked = mix.unlike(video, song)
        mix.removeSource("RD$video")
        mix.dislike(song)
        remember()
        replan()
        return {
            mix.undoDislike(song)
            if (wasLiked) mix.like(song, video)
            remember()
        }
    }

    override fun tasteChanged() = replan()

    /** Вкус изменился — песни, которые ещё не звучали, подобрать заново */
    private fun replan() {
        needsNewPlan = true
        work()
    }

    private fun remember() = RadioMemoryStore.save(station.id, mix.memory.copy(next = mix.spare(30).takeIf { it.size >= 8 } ?: left))

    // MARK: Подбор

    /** Держит впереди запас песен. Одна работа за раз: сначала ♥ и 👎 (новый план), потом запас */
    override fun work() {
        if (isWorking) return
        isWorking = true
        scope.launch {
            var misses = 0
            try {
                while (isPlaying && misses < 4) {
                    val video = newLikes.removeLastOrNull()
                    if (video != null) {
                        // YouTube мог отказать — ещё попытка: ♥ должно быть слышно
                        if (expand(listOf(video), isLiked = true) == 0) expand(listOf(video), isLiked = true)
                        makeNewPlan("RD$video")
                    } else if (needsNewPlan) {
                        needsNewPlan = false
                        makeNewPlan(null)
                    } else if (deck.upcoming.size < TARGET) {
                        val isAdded = addSongs()
                        misses = if (isAdded) 0 else misses + 1
                        // YouTube не ответил — дадим ему передохнуть
                        if (!isAdded) delay(misses * 1_500L)
                    } else break
                }
            } finally {
                isWorking = false
            }
        }
    }

    private suspend fun addSongs(): Boolean {
        val songs = nextSongs(gather(30), artists(deck.upcoming)).filter { it.key !in lastHeard }
        if (!isPlaying || songs.isEmpty()) { mix.release(songs); return false }
        deck.append(songs, context)
        return true
    }

    /** Поиск новых песен идёт сам по себе, один за раз */
    private var search: Job? = null

    /**
     * Чтобы было из чего выбирать. Готовые песни поиска не ждут; нет их — ждём, но не тогда, когда музыка вот-вот замолчит:
     * YouTube может думать и минуту. Возвращает, сколько песен взять
     */
    private suspend fun gather(wanted: Int): Int {
        if (mix.freshCount >= wanted) return PORTION
        val job = search?.takeIf { it.isActive } ?: scope.launch { loadMore(wanted) }.also { search = it }
        while (mix.freshCount < 8 && withDeadline(5_000) { job.join() } == null) if (isUrgent) { addStock(); break }
        // Новое вот-вот придёт — звучавшим очередь не забиваем
        return if (job.isActive) mix.freshCount.coerceIn(3, PORTION) else PORTION
    }

    /** ♥ или 👎: песни, которые ещё не звучали, подбираем заново */
    private suspend fun makeNewPlan(source: String?) {
        val old = deck.upcoming
        mix.release(old)
        val songs = nextSongs(gather(PORTION), artists(emptyList()), source).filter { it.key !in lastHeard }
        if (!isPlaying) return
        if (songs.isEmpty()) { mix.reserve(old); return }
        deck.replaceUpcoming(songs, context)
        mix.reserve(deck.upcoming)
        hasOldPlan = false
    }

    /** Музыка вот-вот замолчит: дослушивают последние песни или листают их одну за другой */
    private val isUrgent: Boolean get() = !isPlaying || deck.upcoming.size < 4

    /** Исполнители, которые прозвучат перед новыми песнями: один и тот же не должен идти подряд */
    private fun artists(upcoming: List<Song>): List<String> = (listOfNotNull(deck.current) + upcoming).map { RadioMix.artistKey(it.artist) }

    /** Следующие песни плана с подписями каталога. Фильтр содержания может отсеять часть, а то и все */
    private suspend fun nextSongs(count: Int, after: List<String>, source: String? = null): List<Song> {
        val opinions = Library.opinions()
        val picked = mix.take(count, after, source, opinions::weight)
        val found = captions(picked.filter { it.id !in captioned })
        val ready = mutableListOf<Song>()
        for (song in picked) {
            val isNew = song.id !in captioned
            val shown = captioned[song.id] ?: found[song.id] ?: song
            if (!RadioSongs.isAllowed(shown)) { mix.drop(shown); continue }
            if (isNew && !ignoresGenres) {
                if (!RadioGuard.fits(shown, station, song, song.id in curatedSongs)) { mix.refuse(shown); strangersInRow += 1; continue }
                strangersInRow = 0
                mix.approve(song)
            }
            if (isNew && mix.isTwin(shown)) { mix.drop(song, onlyVideo = true); continue }
            captioned[song.id] = shown
            mix.reserve(listOf(shown))
            ready += shown
        }
        if (strangersInRow >= 12) {
            // Этот запрос приносит чужое — перейдём к следующему
            strangersInRow = 0
            ignoresGenres = queries.isEmpty()
            playlists.removeAll { it !in trusted }
        }
        return ready
    }

    /** Обложка, название, альбом и пометка «E» — тем песням, которые нашлись в каталоге. Долго музыка их не ждёт */
    private suspend fun captions(songs: List<Song>): Map<String, Song> {
        // Пока музыка не заиграла, её не задерживаем: у песен запаса имена уже точные, остальным хватит каталога, который отвечает сразу
        val isStarting = !isPlaying
        val unknown = if (isStarting) songs.filter { it.id !in stock } else songs
        if (unknown.isEmpty()) return emptyMap()
        val found = ConcurrentHashMap<String, Song>()
        withDeadline(if (isStarting) minOf(captionPatience, 1_000) else if (isUrgent) minOf(captionPatience, 2_500) else captionPatience) {
            coroutineScope { unknown.map { song -> async { Catalog.caption(song, isQuick = isStarting)?.let { found[song.id] = it } } }.awaitAll() }
        }
        captionPatience = if (found.isEmpty()) 1_500 else 5_000
        return found
    }

    // MARK: Откуда песни

    private val loading = Mutex()

    /** Чтобы не звучавших песен было не меньше `wanted`. true — они есть или нашлось что-то новое. Одна загрузка за раз: вторая ждёт первую */
    private suspend fun loadMore(wanted: Int): Boolean =
        mix.freshCount >= wanted || loading.withLock { mix.freshCount >= wanted || findMore() || addStock() }

    /** Песни, которые от ответов YouTube не зависят: не прозвучавшие в прошлый раз и те, с которыми станция приходит на телефон */
    private fun addStock(): Boolean {
        if (hasStock) return false
        hasStock = true
        val starters = RadioStations.starters(station.id)
        stock = starters.map { it.id }.toSet()
        curatedSongs += stock
        val songs = RadioSongs.curate(left + starters).filter { RadioGuard.fits(it, station, isChecked = it.id in curatedSongs) }
        val count = mix.add(RadioMix.Source("stock", RadioMix.Kind.Station, songs.map(RadioMix::Item)))
        // Имена у этих песен уже точные, а обложка придёт и потом
        captionPatience = 1_500
        Core.log("Радио «${station.title}»: YouTube песен не дал, из запаса — $count")
        return count > 0
    }

    /**
     * Ещё песен: проверенные источники станции, потом плейлисты из поиска, потом похожее на её песни, потом запас,
     * в крайнем случае — чарт страны. true — нашлось то, что ещё не звучало
     */
    private suspend fun findMore(): Boolean {
        // Плейлисты, где всё уже звучало, листаем не до конца: похожее найдётся быстрее
        for (attempt in 0 until 4) {
            if (playlists.isEmpty() && queries.isEmpty() && postponed.isEmpty()) break
            if (playlists.isEmpty()) {
                val found = if (queries.isEmpty()) null else findPlaylists()
                if (found != null) {
                    queries -= found.first
                    playlists += popularFirst(found.second)
                } else {
                    // Ни на один запрос не ответили — вернёмся к ним в следующий раз, а пока — к отложенным
                    playlists += postponed
                    postponed = emptyList()
                }
                if (playlists.isEmpty()) break
            }
            val ids = playlists.take(3)
            repeat(ids.size) { playlists.removeAt(0) }
            val pages = loadSources(ids)
            if (pages.isEmpty()) {
                // Нет связи — эти же плейлисты в следующий раз
                if (!YouTube.isReachable()) { playlists.addAll(0, ids); return false }
                // Проверенные источники здесь не открываются — отложим их, а музыку найдём поиском
                if (ids.any { it in trusted } && queries.isNotEmpty()) {
                    postponed = (ids + playlists).filter { it in trusted }
                    playlists.removeAll { it in trusted }
                    continue
                }
            }
            val answered = pages.map { it.id }.toSet()
            playlists += ids.filter { it !in answered && retried.add(it) }
            if (curated.isNotEmpty() && answered.isNotEmpty()) isCuratedClosed = postponed.isNotEmpty() && answered.none { it in curated }
            if (pages.sumOf(::addStation) > 0) return true
        }
        // Плейлисты кончились (или YouTube не отвечает на поиск) — музыка вокруг песен, которые в них были
        val around = mix.stationSongs.mapNotNull { it.videoId }.filter { it !in expanded }.shuffled().take(3)
        if (expand(around, isLiked = false) > 0 || addStock()) return true

        if (hasChart) return false
        val chart = withDeadline(15_000) { Catalog.chart(if (station.scene != null) "ru" else Apple.country) }.orEmpty()
        hasChart = chart.isNotEmpty()
        hadSongs = hadSongs || hasChart
        val fitting = RadioSongs.curate(chart).filter { RadioGuard.fits(it, station) && (it.genres.isNotEmpty() || station.scene != null) }
        return mix.add(RadioMix.Source("chart", RadioMix.Kind.Station, fitting.map(RadioMix::Item))) > 0
    }

    /** Плейлисты и «похожее» на опорные песни станции. Пусто — всё равно что отказ: иначе станция перебрала бы так все источники и сдалась, не дойдя до поиска */
    private suspend fun loadSources(ids: List<String>): List<Page> =
        load(ids, { it in curated }) { id -> (if (id.startsWith("VL")) YouTube.playlist(id).videos else YouTube.mix(id))?.ifEmpty { null } }

    private fun addStation(page: Page): Int {
        val isList = page.id.startsWith("VL")
        // «Miles Davis: Jazz Classics» — один исполнитель, а не жанр
        if (isList && page.id !in curated && station.scene == null && RadioGuard.isOneArtist(page.items.map { it.artist })) return 0
        if (page.id in curated) curatedSongs += page.items.map { it.song.id }
        if (!isList) expanded += page.id
        return add(page, if (isList) page.id else "RD${page.id}", RadioMix.Kind.Station)
    }

    /**
     * Плейлисты по одному из запросов станции. Обычно YouTube отвечает за секунду; молчит три — спрашиваем ещё и другими
     * словами: отказ (бывает, когда с одного адреса идёт много запросов) может тянуться до 10 с
     */
    private suspend fun findPlaylists(): Pair<String, List<String>>? = coroutineScope {
        val answers = Channel<Pair<String, List<String>>?>(Channel.UNLIMITED)
        val asked = queries.toList()
        val jobs = asked.mapIndexed { index, query ->
            launch {
                delay(index * 3_000L)
                val found = withDeadline(PATIENCE) { YouTube.searchPlaylists(query) }
                answers.send(found?.let { items ->
                    val suited = items.filter { RadioGuard.suits(it.title, station) }
                    query to suited.ifEmpty { items }.map { it.id }
                })
            }
        }
        var result: Pair<String, List<String>>? = null
        for (attempt in asked.indices) { result = answers.receive(); if (result != null) break }
        jobs.forEach { it.cancel() }
        result
    }

    /** Похожее на ролики — как автопродолжение в самом YouTube. Возвращает, сколько нашлось нового */
    private suspend fun expand(videoIds: List<String>, isLiked: Boolean): Int {
        val pages = load(videoIds.filter { isLiked || it !in expanded }, { false }) { YouTube.mix(it) }
        expanded += pages.map { it.id }
        return pages.sumOf { page ->
            val source = "RD${page.id}"
            // Похожее могли загрузить раньше, просто в запас, — с ♥ оно важнее
            if (isLiked) mix.removeSource(source)
            add(page, source, if (isLiked) RadioMix.Kind.Liked else RadioMix.Kind.Similar)
        }
    }

    private fun add(page: Page, source: String, kind: RadioMix.Kind): Int {
        hadSongs = hadSongs || page.hadVideos
        return mix.add(RadioMix.Source(source, kind, page.items))
    }

    /** Ролики плейлиста или «похожего» и песни из них */
    private class Page(val id: String, val hadVideos: Boolean, val items: List<RadioMix.Item>)

    /** Сразу несколько ответов YouTube, и тут же — разбор названий и проверка жанра */
    private suspend fun load(ids: List<String>, isChecked: (String) -> Boolean, request: suspend (String) -> List<Video>?): List<Page> =
        firstAnswers(ids) { id ->
            val found = withDeadline(PATIENCE) { request(id) } ?: return@firstAnswers null
            val isEditorial = isChecked(id)
            val videos = found.filter { RadioSongs.isSong(it) && RadioGuard.fits(it, station, isEditorial) }
            val songs = RadioSongs.curate(videos.map(RadioSongs::song)).filter { RadioGuard.fits(it, station, isChecked = isEditorial) }
            Page(id, videos.isNotEmpty(), songs.map(RadioMix::Item))
        }

    companion object {
        /** Подкладываем порциями, пока впереди не станет `TARGET` песен */
        private const val TARGET = 20
        private const val PORTION = 10
        /** Сколько ждать один ответ YouTube: без срока он мог не прийти никогда */
        private const val PATIENCE = 20_000L
        /** Сколько ждать YouTube, прежде чем начать с запаса. В этой сети он уже промолчал — в следующий раз ждём меньше */
        private var startPatience = 5_000L
        /** YouTube открывает поиск, но не редакторские плейлисты: так может быть в некоторых странах */
        private var isCuratedClosed = false

        /** Первые в списке — самые подходящие; внутри каждой четвёрки порядок случайный, чтобы станция начиналась по-разному */
        private fun popularFirst(ids: List<String>): List<String> = ids.chunked(4).flatMap { it.shuffled() }
    }
}

/**
 * Спросить сразу обо всём и не ждать самых медленных: один ответил — остальных ждём ещё столько же и две секунды.
 * Отказ YouTube идёт до десяти секунд, и музыка ждала бы его. Порядок ответов — как у вопросов
 */
suspend fun <Q, A : Any> firstAnswers(questions: List<Q>, ask: suspend (Q) -> A?): List<A> {
    if (questions.isEmpty()) return emptyList()
    val answers = arrayOfNulls<Any>(questions.size)
    coroutineScope {
        val done = Channel<Int>(Channel.UNLIMITED)
        val jobs = questions.mapIndexed { index, question ->
            launch(kotlinx.coroutines.Dispatchers.Default) { answers[index] = ask(question); done.send(index) }
        }
        val started = Core.now()
        var end = Long.MAX_VALUE
        for (number in questions.indices) {
            val index = withDeadline(end - Core.now()) { done.receive() } ?: break
            if (answers[index] != null && end == Long.MAX_VALUE) end = Core.now() + (Core.now() - started) + 2_000
        }
        jobs.forEach { it.cancel() }
    }
    @Suppress("UNCHECKED_CAST")
    return answers.filterNotNull() as List<A>
}
