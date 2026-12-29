package com.samvel.cloudmusicplayer.core

import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.random.Random
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer

/** Песни радио из роликов YouTube: разбор названий и отсев лишнего */
object RadioSongs {
    fun song(video: Video): Song {
        val name = name(video)
        return Song.youTube(video.id, name.title, name.artist, video.seconds)
    }

    /** Чего в радио быть не должно: разговоры, анонсы и сборники одним роликом */
    private val otherVideos = rx(
        """\b(интервью|interview|подкаст|podcast|трейлер|trailer|тизер|teaser|влог|vlog|выпуск|серия|новости|behind the scenes|making of|dance practice|""" +
            """full album|полный альбом|megamix|мегамикс|сборник|подборка|non ?-?stop|нон ?-?стоп|compilation|playlist|плейлист|beatport|(?:episode|эпизод) ?#?\d+)\b""",
    )

    /** Ролик — песня: не отрывок и не часовой микс, не концерт, не реакция, не интервью */
    fun isSong(video: Video): Boolean =
        video.seconds in 75..600 && !TrackQuality.introducesJunk(video.title, "") && !otherVideos.containsMatchIn(video.title)

    /** Без ускоренных и замедленных версий, фильтра содержания, 👎, слишком коротких и длинных и повторов одной песни */
    fun curate(songs: List<Song>): List<Song> {
        val seen = HashSet<String>()
        return songs.filter { song ->
            !TrackQuality.isJunkVersion(song.title) && isAllowed(song) && (song.seconds == 0 || song.seconds in 75..600) && seen.add(song.key)
        }
    }

    fun isAllowed(song: Song) = ContentFilter.allows(song) && Library.isWelcome(song)

    /** «Shakira- Antologia»: у тире пробел только с одной стороны */
    private val looseDash = Regex("""^(.{2,}?)(?:\s[-–—]|[-–—]\s)\s*(.{2,})$""")
    /** «ILLIT (아일릿) 'It’s Me' Official MV», «Михаил Шуфутинский «Третье сентября»»: исполнитель, потом название в кавычках */
    private val quoted = Regex("""^([^'‘"“«(\[]{2,}?)\s*(?:[(\[][^)\]]*[)\]]\s*)?\s['‘"“«](.{2,}?)['’"”»](?=\s|$|[(\[])""")
    private val brackets = Regex("""\([^()]*\)|\[[^\[\]]*]""")
    private val dashes = listOf(" - ", " – ", " — ", " -- ")

    /** Исполнитель и название из заголовка ролика. Когда в заголовке их не разделить, исполнитель — канал */
    fun name(video: Video): SongText.Name {
        val title = video.title
        // На автоматическом канале исполнителя («… - Topic») в заголовке только название
        if (video.channel.endsWith(" - Topic")) return video.display
        // Тире внутри скобок — не между исполнителем и песней: «Chief Keef "Faneto" (WSHH Exclusive - Official Music Video)»
        val bare = brackets.replace(title, " ")
        if (dashes.any { it in bare }) {
            // Канал бывает чужой (лейбл, подборка), поэтому исполнителя берём из заголовка
            val shown = SongText.display(title, "YouTube")
            val channel = Names.artistKey(video.channel)
            val isReversed = Names.artistKey(shown.title) == channel && Names.artistKey(shown.artist) != channel
            return if (isReversed) SongText.display(shown.artist, shown.title) else shown
        }
        for (regex in listOf(quoted, looseDash)) {
            val match = regex.find(title) ?: regex.find(bare.trim()) ?: continue
            return SongText.display("${match.groupValues[1]} - ${match.groupValues[2]}", "YouTube")
        }
        return video.display
    }
}

/** Что радио помнит о станции между запусками приложения */
@Serializable
data class RadioMemory(
    /** Звучавшее (id песен и «исполнитель|название»), свежее в конце: не повторяется, пока есть новое */
    val heard: List<String> = emptyList(),
    /** Песни с пометкой Explicit: при включённом фильтре их не нужно проверять каждый раз */
    val explicit: List<String> = emptyList(),
    /** Песни, которым поставили ♥ на этой станции, свежие в конце: она начинает с похожего на них */
    val liked: List<Liked> = emptyList(),
    val dislikes: Int = 0,
    /** ♥ минус 👎 по плейлистам, из которых взяты песни */
    val scores: Map<String, Int> = emptyMap(),
    /** По каким правилам подбирали песни (`RadioGuard.VERSION`) */
    val rules: Int? = null,
    /** Подобрано, но не прозвучало: с этого станция начнёт в следующий раз, если YouTube промолчит */
    val next: List<Song> = emptyList(),
) {
    @Serializable
    data class Liked(val videoId: String, val title: String, val artist: String) {
        val song: Song get() = Song.youTube(videoId, title, artist, 0)
    }
}

object RadioMemoryStore {
    private const val FILE = "RadioMemory.json"
    private val serializer = MapSerializer(String.serializer(), RadioMemory.serializer())
    private val stations: MutableMap<String, RadioMemory> by lazy {
        (Core.files.read(FILE)?.let { runCatching { json.decodeFromString(serializer, it) }.getOrNull() } ?: emptyMap()).toMutableMap()
    }

    @Synchronized operator fun get(station: String): RadioMemory? = stations[station]
    @Synchronized fun all(): Map<String, RadioMemory> = stations.toMap()

    @Synchronized
    fun save(station: String, memory: RadioMemory?) {
        if (memory == null) stations.remove(station) else stations[station] = memory
        Core.files.write(FILE, json.encodeToString(serializer, stations))
    }
}

/**
 * План радио: какая песня следующая. Только расчёт — без сети, файлов и плеера.
 *
 * Песни лежат в источниках: это плейлисты YouTube по запросу станции и «похожее» на песни с ♥. Случайно выбирается
 * источник, а потом песня из его начала, но с весами: ♥ делает источник и исполнителя вероятнее, 👎 — реже, после
 * нескольких 👎 источник уходит. Звучавшее повторяется, только когда новое кончилось
 */
class RadioMix(memory: RadioMemory, hidesExplicit: Boolean, private val random: Random = Random.Default) {
    class Item(val song: Song) {
        /** По чему узнаём исполнителя, чтобы он не звучал слишком часто, и по чему ищем мнение о нём */
        val artist = artistKey(song.artist)
        val opinionKey = Names.artistKey(song.artist)
        /** По чему узнаём песню: её id и «исполнитель|название» — ту же песню выкладывают разными роликами */
        val marks = marks(song)
    }

    enum class Kind {
        /** Плейлист по запросу станции (или запасные чарты) */
        Station,
        /** Похожее на песни станции — когда её плейлисты кончились */
        Similar,
        /** Похожее на песню с ♥ */
        Liked,
    }

    class Source(val id: String, val kind: Kind, val items: List<Item>)

    var memory: RadioMemory = memory.copy(rules = RadioGuard.VERSION)
        private set
    /** Прошлые песни подобраны по старым правилам: среди них могут быть чужие */
    val isOutdated = memory.rules != RadioGuard.VERSION
    private val sources = mutableListOf<Source>()
    /** Стоят в очереди: по чему узнаём песню → её id */
    private val planned = HashMap<String, String>()
    /** Не подошли: фильтр содержания, 👎 */
    private val dropped = HashSet<String>()
    /** Звучавшее → порядковый номер (больше — позже) */
    private val heardAt = HashMap<String, Int>()
    /** Исполнители последних звучавших песен */
    private var lastArtists: List<String> = memory.heard.filter { '|' in it }.takeLast(WINDOW).map { artistKey(it.substringBefore('|')) }
    /** Из какого источника взяли песню: ему и достанутся ♥ или 👎 */
    private val origins = HashMap<String, String>()
    /** Сколько песен источника подошло станции по жанру и сколько оказалось чужими */
    private val fitting = HashMap<String, Int>()
    private val strangers = HashMap<String, Int>()
    /** Ключ песни до подписей каталога: был «hybelabels|illititsme», стал «illit|itsme» */
    private val keyBefore = HashMap<String, String>()

    init {
        memory.heard.forEachIndexed { index, mark -> heardAt[mark] = index }
        if (hidesExplicit) dropped += memory.explicit
    }

    /** Память стёрли, а станция играет дальше — как в первый раз */
    fun forget() {
        memory = RadioMemory(rules = RadioGuard.VERSION)
        heardAt.clear()
        lastArtists = emptyList()
    }

    // MARK: Источники

    /** Добавить плейлист или «похожее». Возвращает, сколько в нём ещё не звучавших песен */
    fun add(source: Source): Int {
        if (source.items.isEmpty() || sources.any { it.id == source.id }) return 0
        sources += source
        return source.items.count(::isFresh)
    }

    fun removeSource(id: String) { sources.removeAll { it.id == id } }

    /** Сколько песен ещё не звучало и не стоит в очереди. У одного исполнителя считаем до трёх */
    val freshCount: Int
        get() {
            val songs = HashMap<String, MutableSet<String>>()
            for (source in sources) if (weight(source) > 0) for (item in source.items) if (isFresh(item)) songs.getOrPut(item.artist, ::HashSet) += item.marks[0]
            return songs.values.sumOf { min(it.size, 3) }
        }

    /** Ещё не звучавшее, по песне от исполнителя, — в запас на следующий раз */
    fun spare(count: Int): List<Song> {
        val artists = HashSet<String>()
        return sources.filter { weight(it) > 0 }.flatMap { it.items }.shuffled(random)
            .filter { item -> item.marks.none { it in dropped || it in heardAt } && artists.add(item.artist) }.take(count).map { it.song }
    }

    /** Песни из плейлистов станции — вокруг них ищется ещё музыка, когда плейлисты кончились */
    val stationSongs: List<Song> get() = sources.filter { it.kind == Kind.Station && weight(it) > 0 }.flatMap { source -> source.items.map { it.song } }

    // MARK: Что с песней

    /** Стоит в очереди */
    fun reserve(songs: List<Song>) { for (song in songs) for (mark in knownMarks(song)) planned[mark] = song.id }

    /** Убрали из очереди, не дождавшись, — может прийти позже */
    fun release(songs: List<Song>) {
        val ids = songs.map { it.id }.toSet()
        planned.values.removeAll { it in ids }
    }

    fun hear(song: Song) {
        val marks = knownMarks(song)
        release(listOf(song))
        memory = memory.copy(heard = (memory.heard.filterNot { it in marks } + marks).takeLast(HEARD))
        val next = (heardAt.values.maxOrNull() ?: 0) + 1
        for (mark in marks) heardAt[mark] = next
        lastArtists = (lastArtists + artistKey(song.artist)).takeLast(WINDOW)
    }

    /** Больше не предлагать эту песню; `onlyVideo` — только этот ролик, а сама песня уже есть под другим */
    fun drop(song: Song, onlyVideo: Boolean = false) {
        release(listOf(song))
        if (onlyVideo) { dropped += song.id; return }
        dropped += knownMarks(song)
        if (song.isExplicit == true) memory = memory.copy(explicit = (memory.explicit.filterNot { it == song.id } + song.id).takeLast(HEARD))
    }

    /** С подписями каталога видно, что эта песня уже звучала или стоит в очереди, — просто другой ролик */
    fun isTwin(song: Song): Boolean {
        val key = marks(song)[1]
        planned[key]?.let { return it != song.id }
        return key != keyBefore[song.id] && key in heardAt && song.id !in heardAt
    }

    // MARK: Жанр

    /** Песня из жанра станции */
    fun approve(song: Song) { origins[song.id]?.let { fitting.merge(it, 1, Int::plus) } }

    /**
     * Песня из другого жанра. Когда таких в источнике большинство, уходит и он сам. Если это «похожее» на песню с ♥ —
     * станция забывает и ♥: вокруг него другая музыка
     */
    fun refuse(song: Song) {
        drop(song)
        val id = origins[song.id] ?: return
        val source = sources.firstOrNull { it.id == id } ?: return
        val count = strangers.merge(id, 1, Int::plus) ?: 1
        if (count < 4 || count <= (fitting[id] ?: 0)) return
        if (source.kind == Kind.Liked) {
            removeSource(id)
            memory = memory.copy(liked = memory.liked.filterNot { id.endsWith(it.videoId) })
        } else {
            memory = memory.copy(scores = memory.scores + (id to -3))
        }
    }

    /** Забыть ♥ на песнях, которым на станции не место */
    fun forgetLikes(isStranger: (RadioMemory.Liked) -> Boolean) { memory = memory.copy(liked = memory.liked.filterNot(isStranger)) }

    // MARK: ♥ и 👎

    fun like(song: Song, videoId: String) {
        rate(song, 1)
        memory = memory.copy(liked = (memory.liked.filterNot { it.videoId == videoId } + RadioMemory.Liked(videoId, song.title, song.artist)).takeLast(12))
    }

    /** false — на этой станции ♥ не было */
    fun unlike(videoId: String, song: Song): Boolean {
        if (memory.liked.none { it.videoId == videoId }) return false
        rate(song, -1)
        memory = memory.copy(liked = memory.liked.filterNot { it.videoId == videoId })
        return true
    }

    fun dislike(song: Song) {
        rate(song, -1)
        memory = memory.copy(dislikes = memory.dislikes + 1)
        drop(song)
    }

    fun undoDislike(song: Song) {
        rate(song, 1)
        memory = memory.copy(dislikes = max(memory.dislikes - 1, 0))
        dropped -= knownMarks(song).toSet()
    }

    private fun rate(song: Song, points: Int) {
        val source = origins[song.id] ?: sources.firstOrNull { source -> source.items.any { it.song.id == song.id } }?.id ?: return
        val score = (memory.scores[source] ?: 0) + points
        memory = memory.copy(scores = if (score == 0) memory.scores - source else memory.scores + (source to score))
    }

    // MARK: Следующие песни

    /**
     * Выбрать `count` песен. `recent` — исполнители, которые звучат перед ними (один и тот же не идёт часто),
     * `first` — источник первой песни (сразу после ♥ — похожее на неё), `liking` — отношение к исполнителю
     */
    fun take(count: Int, recent: List<String>, first: String? = null, liking: (String) -> Double): List<Song> {
        // Исполнитель текущей песни есть в обоих списках
        val artists = lastArtists.toMutableList()
        if (recent.isNotEmpty() && artists.lastOrNull() == recent[0]) artists.removeAt(artists.lastIndex)
        artists += recent
        val result = mutableListOf<Song>()
        while (result.size < count) {
            val (item, source) = (if (result.isEmpty() && first != null) next(artists, first, liking) else null)
                ?: next(artists, null, liking) ?: oldest(artists, liking) ?: break
            for (mark in item.marks) planned[mark] = item.song.id
            origins[item.song.id] = source
            keyBefore[item.song.id] = item.marks[1]
            artists += item.artist
            result += item.song
        }
        return result
    }

    private class Option<T>(val value: T, val weight: Double)

    private fun next(artists: List<String>, only: String?, liking: (String) -> Double): Pair<Item, String>? {
        val last = artists.takeLast(3)
        fun isRare(artist: String, among: Int) = artist !in last && artists.takeLast(among).count { it == artist } < 2
        // Сначала — чтобы исполнитель не повторялся часто (любимый может чаще), потом — хотя бы не подряд, потом — любой
        val rules = listOf<(String, Double) -> Boolean>(
            { artist, love -> isRare(artist, if (love > 1) 12 else WINDOW) },
            { artist, _ -> isRare(artist, 12) },
            { artist, _ -> artists.lastOrNull() != artist },
            { _, _ -> true },
        )
        val opinions = HashMap<String, Double>()
        for (rule in rules) {
            val options = mutableListOf<Triple<Source, List<Option<Item>>, Double>>()
            for (source in sources) {
                if (only != null && source.id != only) continue
                val sourceWeight = weight(source)
                if (sourceWeight <= 0) continue
                val items = mutableListOf<Option<Item>>()
                val fromDepth = HashSet<String>()
                for (item in source.items) {
                    val love = opinions.getOrPut(item.opinionKey) { liking(item.opinionKey) }
                    // Выбираем из начала плейлиста — там самое популярное; у любимых исполнителей — и по песне из глубины
                    val isAhead = items.size < 12
                    if (if (isAhead) love <= 0 else love <= 1 || item.artist in fromDepth) continue
                    if (!rule(item.artist, love) || !isFresh(item)) continue
                    if (!isAhead) fromDepth += item.artist
                    items += Option(item, love / (1 + min(items.size, 11) / 6.0))
                }
                if (items.isNotEmpty()) options += Triple(source, items, sourceWeight)
            }
            // «Похожего» — не больше 60%: станция остаётся собой
            val liked = options.filter { it.first.kind == Kind.Liked }.sumOf { it.third }
            val others = options.filter { it.first.kind != Kind.Liked }.sumOf { it.third }
            val scale = if (others > 0 && liked > others * 1.5) others * 1.5 / liked else 1.0
            val source = pick(options.map { Option(it, if (it.first.kind == Kind.Liked) it.third * scale else it.third) }) ?: continue
            pick(source.second)?.let { return it to source.first.id }
        }
        return null
    }

    /** Новое кончилось — та, что звучала раньше всех. Из источников, которые ушли после 👎, — только если больше неоткуда */
    private fun oldest(artists: List<String>, liking: (String) -> Double): Pair<Item, String>? {
        var best: Pair<Item, String>? = null
        var bestOrder = Int.MAX_VALUE
        for (source in sources) {
            val base = if (weight(source) > 0) 0 else 2_000_000
            for (item in source.items) {
                if (!isAllowed(item) || liking(item.opinionKey) <= 0) continue
                val order = base + (item.marks.mapNotNull { heardAt[it] }.maxOrNull() ?: 0) + if (artists.lastOrNull() == item.artist) 1_000_000 else 0
                if (order < bestOrder) { best = item to source.id; bestOrder = order }
            }
        }
        return best
    }

    private fun weight(source: Source): Double {
        val score = memory.scores[source.id] ?: 0
        if (score <= -3) return 0.0
        return (if (source.kind == Kind.Liked) 3.0 else 1.0) * (if (score > 0) 1.4 else 2.0).pow(min(score, 4))
    }

    private fun <T> pick(options: List<Option<T>>): T? {
        var rest = random.nextDouble() * options.sumOf { it.weight }
        for (option in options) {
            rest -= option.weight
            if (rest < 0) return option.value
        }
        return options.lastOrNull()?.value
    }

    private fun isAllowed(item: Item) = item.marks.none { it in planned || it in dropped }
    private fun isFresh(item: Item) = isAllowed(item) && item.marks.none { it in heardAt }
    private fun knownMarks(song: Song): List<String> = (marks(song) + listOfNotNull(keyBefore[song.id])).distinct()

    companion object {
        private const val HEARD = 600
        /** На сколько песен вперёд помним, кто звучал */
        private const val WINDOW = 24

        private val channelEnding = rx("""(\s*(official|music|vevo|tv))+$""")

        /**
         * Подписью часто служит канал: «EminemMusic», «oxxxymironofficial» — это те же Eminem и Oxxxymiron.
         * «Баста / Гуф» и «Basta» — Баста, «группа Бутырка» — просто «Бутырка»
         */
        fun artistKey(artist: String): String {
            var name = Names.primary(artist.substringBefore(" / "))
            channelEnding.find(name)?.takeIf { it.range.first >= 3 }?.let { name = name.substring(0, it.range.first) }
            return RussianArtists.key(name)
        }

        private fun marks(song: Song): List<String> = listOf(song.id, song.key)
    }
}
