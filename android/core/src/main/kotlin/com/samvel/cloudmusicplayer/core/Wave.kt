package com.samvel.cloudmusicplayer.core

import kotlin.math.roundToInt
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch

/** Характер «Моей волны»: доли песен своих исполнителей, похожих и из чарта страны */
enum class WaveStyle(val title: String, val caption: String, val own: Double, val similar: Double, val chart: Double) {
    Favorite("Любимое", "Ваши исполнители и похожие на них", 0.65, 0.35, 0.0),
    Discover("Незнакомое", "Новые для вас исполнители в вашем стиле", 0.1, 0.9, 0.0),
    Popular("Популярное", "Хиты, которые подходят под ваш вкус", 0.3, 0.25, 0.45),
}

/** Исполнитель, на котором строится волна, и его «вес» во вкусе */
data class WaveSeed(val key: String, val name: String, val deezerId: String?, val weight: Double)

/** Снимок вкуса: избранное, история, подписки и отметки «не нравится» */
class Taste(
    val seeds: List<WaveSeed>, val known: Set<String>, val out: Set<String>, val cool: Set<String>,
) {
    val isEmpty: Boolean get() = seeds.isEmpty()

    companion object {
        fun now(): Taste {
            val weights = LinkedHashMap<String, Double>()
            val names = HashMap<String, String>()
            val ids = HashMap<String, String>()
            val known = HashSet<String>()
            fun add(artist: String, weight: Double, id: String? = null) {
                val name = Names.primary(artist)
                val key = Names.artistKey(name)
                if (key in Names.placeholders) return
                names.putIfAbsent(key, name)
                weights.merge(key, weight, Double::plus)
                id?.takeIf { it.startsWith(Deezer.PREFIX) }?.let { ids[key] = it }
            }
            for (artist in Library.follows.value) add(artist.title, 6.0, artist.id)
            for (artist in Library.artists(Note.Opinion.Love)) add(artist, 6.0)
            for (song in Library.favorites.value) { add(song.artist, 3.0, song.artistId); known += song.key }
            Library.history.value.take(400).forEachIndexed { index, played ->
                // Недавнее весит больше: вкус меняется
                add(played.song.artist, minOf(played.count, 6) * (if (index < 40) 1.5 else 1.0), played.song.artistId)
                known += played.song.key
            }
            for (playlist in Library.playlists.value) for (song in playlist.songs.take(200)) add(song.artist, 0.5, song.artistId)

            val opinions = Library.opinions()
            val doubted = opinions.dislikes.keys + opinions.banned
            val out = doubted.filter { opinions.isOut(it) }.toSet()
            val seeds = weights.filterKeys { it !in out }.map { (key, weight) ->
                // Исполнитель с 👎 звучит реже — тем реже, чем меньше у него ♥
                val marks = opinions.dislikes[key]
                val adjusted = if (marks == null) weight else weight * (1 - 0.6 * marks / (marks + (opinions.likes[key] ?: 0)))
                WaveSeed(key, names.getValue(key), ids[key], adjusted)
            }.sortedByDescending { it.weight }
            return Taste(seeds, known, out, doubted.filter { opinions.isOut(it, 1) }.toSet())
        }
    }
}

/** Песни от ИИ для волны; null — ключа ИИ нет */
typealias WaveAdvisor = suspend (style: WaveStyle, taste: Taste, exclude: List<String>, count: Int) -> List<Song>

/**
 * «Моя волна»: бесконечный поток под вкус. Песни и похожие исполнители — из каталога, звук — с YouTube;
 * ♥ и 👎 подстраивают следующие песни
 */
class Wave(private val deck: Deck, private val scope: CoroutineScope, private val advisor: () -> WaveAdvisor?) : Endless {
    override val context: String get() = CONTEXT

    /** Песни, которые ещё не попали в очередь */
    private var pool = listOf<Song>()
    /** Ключи песен, которые уже звучали или стоят в очереди, по порядку */
    private val queued = mutableListOf<String>()
    private var isRefilling = false
    private var generation = 0
    private val playedNames = mutableListOf<String>()

    private val isActive: Boolean get() = deck.context == CONTEXT

    var style: WaveStyle
        get() = Core.prefs.get("myWaveStyle")?.let { name -> WaveStyle.entries.firstOrNull { it.name == name } } ?: WaveStyle.Favorite
        set(value) = Core.prefs.put("myWaveStyle", value.name)

    // MARK: Начало

    /** Первые песни волны. Остальное подбирается, когда музыка уже играет */
    suspend fun begin(): List<Song> {
        generation += 1
        isRefilling = false
        val taste = Taste.now()
        val style = if (taste.isEmpty) WaveStyle.Popular else style
        val seeds = pickSeeds(taste.seeds)
        // Немного исполнителей — чтобы музыка началась быстро
        val search = scope.async { withDeadline(40_000) { batch(style, seeds.take(5), taste, 24) }.orEmpty() }
        var songs = withDeadline(startPatience) { search.await() }.orEmpty()
        // Каталоги молчат или отвечают слишком долго: начинаем с того, что под рукой, а найденное встанет следом
        val isStock = songs.size < 8
        startPatience = if (isStock) 3_000 else 7_000
        if (isStock) songs = (songs + stock(style, taste, 24)).distinctBy { it.key }
        pool = songs.drop(12)
        queued.clear()
        playedNames.clear()
        val first = songs.take(12)
        note(first)
        val current = generation
        if (songs.isNotEmpty()) scope.launch {
            val late = if (isStock) search.await() else emptyList()
            val more = if (seeds.size > 5) withDeadline(40_000) { batch(style, seeds.drop(5), taste, 30) }.orEmpty() else emptyList()
            val found = (late + more).filter { it.key !in queued }
            if (generation == current) pool = arrange(((if (isStock && found.size >= 8) emptyList() else pool) + found).distinctBy { it.key }.shuffled())
        }
        // Музыка ИИ не ждёт: он думает 5–10 с, и его песни встанут следующими
        val ask = advisor().takeIf { !taste.isEmpty }
        if (ask != null && songs.isNotEmpty()) scope.launch {
            val suggested = withDeadline(40_000) { ask(style, taste, emptyList(), 25) }.orEmpty()
            if (generation == current && isActive) putNext(suggested)
        }
        return first
    }

    /** ИИ ответил, когда музыка уже играет: его песни встают сразу за следующей — её звук уже готов */
    private fun putNext(suggested: List<Song>) {
        val waiting = deck.upcoming
        val staying = (listOfNotNull(deck.current) + waiting.take(1)).map { it.key }
        val new = suggested.filter { it.key !in queued && it.key !in staying && RadioSongs.isAllowed(it) }
        if (new.isEmpty()) return
        val songs = arrange((waiting.take(1) + blend(new, waiting.drop(1) + pool)).distinctBy { it.key })
        val next = songs.take(maxOf(waiting.size, 10))
        pool = songs.drop(next.size)
        note(next)
        deck.replaceUpcoming(next, CONTEXT)
    }

    /** Две песни от ИИ, одна по каталогу */
    private fun blend(ai: List<Song>, catalog: List<Song>): List<Song> {
        val result = mutableListOf<Song>()
        val first = ArrayDeque(ai)
        val second = ArrayDeque(catalog)
        while (first.isNotEmpty() || second.isNotEmpty()) {
            repeat(2) { first.removeFirstOrNull()?.let { result += it } }
            second.removeFirstOrNull()?.let { result += it }
        }
        return result
    }

    // MARK: Пока играет

    override fun work() {
        if (isRefilling || deck.upcoming.size >= 12) return
        if (pool.size >= 8) { push(); return }
        isRefilling = true
        val current = generation
        scope.launch {
            // Сорвись подбор на полпути — следующий вызов начнёт его заново
            try { refill(current) } finally { if (generation == current) isRefilling = false }
            if (generation == current && isActive) push()
        }
    }

    private suspend fun refill(current: Int) {
        val taste = Taste.now()
        val style = if (taste.isEmpty) WaveStyle.Popular else style
        // Без срока один зависший запрос остановил бы волну навсегда
        val search = scope.async {
            withDeadline(40_000) {
                coroutineScope {
                    val suggested = async { advisor().takeIf { !taste.isEmpty }?.invoke(style, taste, playedNames.takeLast(60), 20).orEmpty() }
                    val catalog = batch(style, pickSeeds(taste.seeds), taste, 30)
                    blend(suggested.await(), catalog)
                }
            }.orEmpty()
        }
        // Каталоги думают, а музыка вот-вот замолчит — продолжаем запасом, найденное встанет следом
        while (withDeadline(5_000) { search.join() } == null) if (generation == current && isActive && deck.upcoming.size < 3) {
            if (pool.isEmpty()) pool = fresh(stock(style, taste, 20))
            push()
        }
        if (generation != current) return
        pool = (pool + fresh(search.await().distinctBy { it.key })).distinctBy { it.key }
        // Каталог молчит — продолжаем тем, что включил бы после этой песни сам YouTube, а если молчит и он — запасом
        if (pool.isEmpty()) pool = around(listOfNotNull(deck.current))
        if (pool.isEmpty()) pool = fresh(stock(style, taste, 60))
    }

    /** Что ещё не звучало. Всё уже звучало (вкус пока маленький) — то, что звучало давно: волна не кончается */
    private fun fresh(songs: List<Song>): List<Song> {
        val new = songs.filter { it.key !in queued }
        if (new.isNotEmpty()) return new
        val recent = queued.takeLast(15).toSet()
        return songs.filter { it.key !in recent }.sortedBy { queued.lastIndexOf(it.key) }
    }

    private fun push() {
        val batch = arrange(pool.take(10))
        if (batch.isEmpty()) return
        pool = pool.drop(batch.size)
        note(batch)
        deck.append(batch, CONTEXT)
    }

    private fun note(songs: List<Song>) {
        for (song in songs) { queued.remove(song.key); queued += song.key; playedNames += "${song.artist} — ${song.title}" }
        // Чтобы следующие волны были свежими
        Core.prefs.put(RECENT, (recent() + songs.map { it.key }).takeLast(300).joinToString("\n"))
    }

    override fun songStarted(song: Song) = Unit

    /** ♥ слышно сразу: следующими встают песни этого исполнителя и похожих на него */
    override fun favoriteChanged(song: Song, videoId: String?, isFavorite: Boolean) {
        if (!isFavorite) return
        val current = generation
        val taste = Taste.now()
        val seed = taste.seeds.firstOrNull { it.key == song.artistKey } ?: return
        scope.launch {
            val new = withDeadline(20_000) { batch(WaveStyle.Favorite, listOf(seed), taste, 8) }.orEmpty().filter { it.key !in queued }.take(6)
            if (generation != current || !isActive || new.isEmpty()) return@launch
            val waiting = deck.upcoming
            note(new)
            // Через одну с тем, что уже ждало: один исполнитель не должен звучать подряд
            val songs = (0 until maxOf(new.size, waiting.size)).flatMap { listOfNotNull(new.getOrNull(it), waiting.getOrNull(it)) }
            deck.replaceUpcoming(arrange(songs), CONTEXT)
        }
    }

    override fun disliked(song: Song, videoId: String?): () -> Unit {
        val opinions = Library.opinions()
        val artist = song.artistKey
        val isOut = artist.isNotEmpty() && opinions.isOut(artist)
        pool = pool.filterNot { Library.isDisliked(it) || (isOut && it.artistKey == artist) }
        return {}
    }

    override fun tasteChanged() { pool = pool.filter(Library::isWelcome) }

    override fun resume(upcoming: List<Song>) {
        generation += 1
        isRefilling = false
        pool = emptyList()
        queued.clear()
        note(upcoming)
    }

    companion object {
        const val CONTEXT = "wave"
        /** Сколько ждать каталоги, прежде чем начать с запаса. Промолчали — в следующий раз ждём меньше */
        private var startPatience = 7_000L
        private const val RECENT = "myWaveRecent"

        private fun recent(): List<String> = Core.prefs.get(RECENT)?.lines()?.filter { it.isNotEmpty() }.orEmpty()

        /** Главные исполнители + случайные из остальных, чтобы волна не повторялась */
        private fun pickSeeds(seeds: List<WaveSeed>): List<WaveSeed> = seeds.take(6).shuffled() + seeds.drop(6).take(40).shuffled().take(8)

        /** Что YouTube включил бы после этих песен. Нужны их ролики: берём те песни, что здесь уже звучали */
        private suspend fun around(songs: List<Song>): List<Song> {
            val videos = songs.mapNotNull { SoundFinder.known(it)?.videoId }.take(3)
            val found = withDeadline(15_000) { firstAnswers(videos) { YouTube.mix(it) } }.orEmpty().flatten()
            return RadioSongs.curate(found.filter { it.id !in videos && RadioSongs.isSong(it) }.map(RadioSongs::song))
        }

        /** Песни, которым не нужны ни каталоги, ни подсказки YouTube: свои и те, с которыми на телефон приходят станции, ближайшие ко вкусу */
        private fun stock(style: WaveStyle, taste: Taste, count: Int): List<Song> {
            fun fit(songs: List<Song>) = RadioSongs.curate(songs.shuffled()).filter { it.artistKey !in taste.out }
            val own = if (style == WaveStyle.Discover) emptyList() else fit(Library.favorites.value + Library.history.value.take(100).map { it.song }).take(count / 2)
            val near = RadioStations.near(taste.seeds).flatMapIndexed { place, station -> fit(RadioStations.starters(station)).take(count / (place + 1)) }
            val others = near.filter { style != WaveStyle.Discover || it.key !in taste.known }.shuffled().take(count - own.size)
            Core.log("Волна: каталоги молчат, из запаса — своих ${own.size}, популярных ${others.size}")
            return arrange((own + others).distinctBy { it.key }.shuffled())
        }

        /** Собрать порцию песен под характер волны. У каждой части два источника: каталоги и YouTube открываются не каждой сети и не в каждой стране */
        suspend fun batch(style: WaveStyle, seeds: List<WaveSeed>, taste: Taste, size: Int): List<Song> = coroutineScope {
            val hits = async { if (style.chart > 0) withDeadline(8_000) { Catalog.popular() }.orEmpty() else emptyList() }

            // 1. Свои исполнители: их популярные песни и похожие исполнители
            val found = firstAnswers(seeds.take(10)) { seed ->
                val id = seed.deezerId ?: Deezer.find(seed.name)?.id ?: return@firstAnswers null
                val top = Deezer.top(id).orEmpty()
                val related = if (style.similar > 0) Deezer.related(id).orEmpty() else emptyList()
                (top to related).takeIf { top.isNotEmpty() || related.isNotEmpty() }
            }
            var own = found.flatMap { it.first }
            // Deezer молчит или в этой стране пуст — эти песни есть и в каталоге Apple, но он отвечает по одному
            if (own.isEmpty()) own = seeds.take(3).flatMap { seed -> withDeadline(4_000) { Apple.songs(seed.name, 30) }.orEmpty().filter { it.artistKey == seed.key } }
            val ownKeys = taste.seeds.map { it.key }.toSet()

            // 2. Похожие исполнители, которых нет среди своих (для «Незнакомого» — особенно)
            val related = found.flatMap { it.second.take(8) }.filter { val key = Names.artistKey(it.title); key !in ownKeys && key !in taste.out }
                .distinctBy { it.id }.shuffled().take(if (style == WaveStyle.Discover) 10 else 6)
            var similar = firstAnswers(related) { Deezer.top(it.id, 25) }.flatten()
            if (similar.isEmpty() && style.similar > 0) similar = around((Library.favorites.value.take(60) + Library.history.value.take(60).map { it.song }).shuffled())

            // 3. Чарт страны (для «Популярного» и если больше ничего не нашлось)
            var chart = hits.await()
            if (chart.isEmpty() && own.isEmpty() && similar.isEmpty() && style.chart == 0.0) chart = withDeadline(8_000) { Catalog.popular() }.orEmpty()
            // Хиты своих и похожих исполнителей — вперёд
            if (own.isNotEmpty()) {
                val close = ownKeys + found.flatMap { it.second }.map { Names.artistKey(it.title) }
                chart = chart.sortedByDescending { it.artistKey in close }.take(50)
            }

            // Фильтры: «не нравится», уже звучало недавно, для «Незнакомого» — знакомые песни
            val recent = recent().toSet()
            fun clean(list: List<Song>, dropsKnown: Boolean): List<Song> {
                val base = RadioSongs.curate(list).filter { it.artistKey !in taste.out && !(dropsKnown && it.key in taste.known) }
                val fresh = base.filter { it.key !in recent }
                // Если свежего мало (небольшой вкус) — разрешаем повторы
                return if (fresh.size >= 8) fresh else base
            }
            val dropsKnown = style == WaveStyle.Discover
            val ownPart = clean(own, dropsKnown).shuffled()
            val similarPart = clean(similar, dropsKnown).shuffled()
            val chartPart = clean(chart, false)

            val picked = mutableListOf<Song>()
            val perArtist = HashMap<String, Int>()
            val taken = HashSet<String>()
            fun take(list: List<Song>, count: Int) {
                var added = 0
                for (song in list) {
                    if (added >= count) break
                    if ((perArtist[song.artistKey] ?: 0) >= 3 || !taken.add(song.key)) continue
                    perArtist.merge(song.artistKey, 1, Int::plus)
                    picked += song
                    added += 1
                }
            }
            take(ownPart, (size * style.own).roundToInt())
            take(similarPart, (size * style.similar).roundToInt())
            take(chartPart, (size * style.chart).roundToInt())
            // Где-то не хватило — добираем из остального
            if (picked.size < size) take(similarPart + ownPart + chartPart, size - picked.size)
            Core.log("Волна: ${style.title} — исполнителей ${seeds.size}, их песен ${ownPart.size}, похожих ${similarPart.size}, из чарта ${chartPart.size} → ${picked.size}")
            arrange(picked.shuffled())
        }

        /** Не перемешивая, развести подряд идущие песни одного исполнителя */
        fun arrange(songs: List<Song>): List<Song> {
            val rest = songs.toMutableList()
            val result = mutableListOf<Song>()
            while (rest.isNotEmpty()) {
                val last = result.takeLast(2).map { it.artistKey }
                result += rest.removeAt(rest.indexOfFirst { it.artistKey !in last }.coerceAtLeast(0))
            }
            return result
        }
    }
}

/** «Искать похожую»: песни того же исполнителя и похожих на него, а если каталог его не знает — «микс» YouTube */
object Similar {
    suspend fun find(song: Song): List<Song> {
        val artist = Deezer.find(song.artist)
        val columns = mutableListOf<List<Song>>()
        if (artist != null) {
            val related = Deezer.related(artist.id).orEmpty().take(12)
            columns += Deezer.top(artist.id).orEmpty()
            columns += firstAnswers(related) { Deezer.top(it.id, 10) }
        }
        if (columns.sumOf { it.size } < 10) {
            val video = (SoundFinder.find(song) as? SoundFinder.Result.Found)?.pair?.videoId
            columns += video?.let { YouTube.mix(it) }.orEmpty().filter { RadioSongs.isSong(it) }.map(RadioSongs::song)
        }
        // По кругу: песня самого исполнителя, затем по одной у каждого похожего; потом вторые песни, третьи…
        val taken = hashSetOf(song.key)
        val result = mutableListOf<Song>()
        val rounds = if (columns.size > 2) 4 else 30
        for (round in 0 until rounds) for (column in columns) column.getOrNull(round)?.let { if (RadioSongs.isAllowed(it) && taken.add(it.key)) result += it }
        return result
    }
}
