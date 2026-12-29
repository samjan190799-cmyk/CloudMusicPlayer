package com.samvel.cloudmusicplayer.core

/** Радиостанция: бесконечный поток песен по жанру или настроению */
data class RadioStation(val id: String, val title: String, val top: Long, val bottom: Long) {
    val context: String get() = "radio:$id"
    /** Жанр, а не настроение */
    val isGenre: Boolean get() = !id.startsWith("m")

    /** Русская станция: что на ней поют */
    val scene: RussianArtists.Scene?
        get() = when (id) {
            "rrupop" -> RussianArtists.Scene.Pop
            "rrurap" -> RussianArtists.Scene.Rap
            "schanson" -> RussianArtists.Scene.Chanson
            else -> null
        }

    /** Запросы для поиска плейлистов YouTube. Кончились плейлисты первого — идём по второму */
    val queries: List<String> get() = RadioStations.queries[id] ?: listOf("$title хиты", "$title песни")
}

object RadioStations {
    /** Первыми — русская музыка */
    val genres = listOf(
        RadioStation("rrupop", "Русский поп", 0xF08AA8, 0xB77BE0),
        RadioStation("rrurap", "Русский рэп", 0x6C7FD8, 0x3E4F9E),
        RadioStation("schanson", "Шансон", 0xD99A6C, 0x8A4A3E),
        RadioStation("g18", "Хип-хоп", 0x8E7CF0, 0x5B8DEF),
        RadioStation("g14", "Поп", 0xF29BB8, 0xE86F8E),
        RadioStation("g21", "Рок", 0xE07A5F, 0xB5523B),
        RadioStation("g7", "Электроника", 0x4FC3D9, 0x3D7FD6),
        RadioStation("g17", "Дэнс", 0xF2B05E, 0xEB7F4F),
        RadioStation("ptechhouse", "Тех-хаус", 0x5EE0C8, 0x3A6FD8),
        RadioStation("ptechno", "Техно", 0x4B4B6B, 0x1F1F33),
        RadioStation("g15", "R&B", 0xC08AE0, 0x8A5CC7),
        RadioStation("g20", "Альтернатива", 0x7FB59C, 0x4E8A75),
        RadioStation("g1153", "Метал", 0x6F7685, 0x3E4350),
        RadioStation("g11", "Джаз", 0xD9A86C, 0xA9743F),
        RadioStation("g5", "Классика", 0xB8A99A, 0x8C7B6B),
        RadioStation("g24", "Регги", 0x8CC66D, 0xE0B94E),
        RadioStation("g12", "Латино", 0xF08A5D, 0xD4507A),
        RadioStation("g51", "K-Pop", 0xF5A3C7, 0x9B8CF2),
        RadioStation("g16", "Саундтреки", 0x7C9CC9, 0x4D6A9C),
    )

    val moods = listOf(
        RadioStation("mchill", "Спокойное", 0x8FC1D4, 0x6A9AC4),
        RadioStation("mworkout", "Бодрое", 0xF0845C, 0xE2525C),
        RadioStation("mgym", "Тренировка", 0x8CD94F, 0x2FA85C),
        RadioStation("mparty", "Вечеринка", 0xC77DF0, 0xF07DB0),
        RadioStation("mfocus", "Для работы", 0x9DB4A0, 0x6C8E7B),
        RadioStation("mdrive", "В дорогу", 0xF2C14E, 0xE88B4D),
        RadioStation("mlove", "Романтика", 0xF2A0A8, 0xD9708A),
        RadioStation("msad", "Грустное", 0x8E9BB8, 0x5F6E8F),
        RadioStation("msleep", "Для сна", 0x7B7FC4, 0x4B4F8F),
    )

    fun visibleGenres(): List<RadioStation> = genres.filter { !ContentFilter.hidesDark || it.id !in ContentFilter.darkStations }
    fun byContext(context: String): RadioStation? = (genres + moods).firstOrNull { it.context == context }

    internal val queries = mapOf(
        "rrupop" to listOf("русская поп музыка хиты", "русские хиты новинки", "русские поп песни клипы"),
        "rrurap" to listOf("русский рэп хиты", "русский рэп новинки", "русский хип хоп лучшее"),
        "schanson" to listOf("шансон песни клипы", "михаил круг песни", "русский шансон лучшие песни клип"),
        "g18" to listOf("hip hop hits", "rap hits", "hip hop classics"),
        "g14" to listOf("pop hits", "top pop songs", "pop classics"),
        "g21" to listOf("rock hits", "classic rock songs", "modern rock songs"),
        "g7" to listOf("electronic music hits", "edm hits", "electronic music songs"),
        "g17" to listOf("dance hits", "dance pop songs", "eurodance hits"),
        "ptechhouse" to listOf("tech house hits", "tech house tracks", "tech house songs"),
        "ptechno" to listOf("peak time techno tracks", "melodic techno tracks", "techno classics detroit berlin"),
        "g15" to listOf("r&b hits", "rnb songs", "90s r&b hits"),
        "g20" to listOf("alternative rock hits", "indie rock songs", "alternative songs"),
        "g1153" to listOf("metal hits", "heavy metal songs", "metal songs"),
        "g11" to listOf("jazz classics", "vocal jazz songs", "smooth jazz songs"),
        "g5" to listOf("classical music best", "famous classical music pieces", "classical piano pieces"),
        "g24" to listOf("reggae hits", "reggae classics songs", "modern reggae songs"),
        "g12" to listOf("latin hits", "reggaeton hits", "latin pop songs"),
        "g51" to listOf("kpop hits", "kpop songs", "kpop mv playlist"),
        "g16" to listOf("movie soundtracks", "best movie songs", "film score themes"),
        "mchill" to listOf("chill music", "chill songs", "indie chill songs"),
        "mworkout" to listOf("energetic songs", "workout songs", "feel good songs"),
        "mgym" to listOf("gym music", "gym songs", "gym motivation songs"),
        "mparty" to listOf("best party songs of all time", "club party hits 2000s 2010s", "summer party hits"),
        "mfocus" to listOf("chill lofi hip hop tracks", "deep focus songs", "instrumental songs for studying"),
        "mdrive" to listOf("road trip songs", "driving songs", "car music songs"),
        "mlove" to listOf("love songs", "romantic songs", "best love songs"),
        "msad" to listOf("sad songs", "heartbreak songs", "emotional songs"),
        "msleep" to listOf("calm songs to fall asleep to", "yiruma einaudi piano songs", "soft acoustic songs calm"),
    )

    /** Проверенные источники: редакторские плейлисты YouTube Music и песни, «похожее» на которые остаётся в жанре */
    private val sources: Map<String, List<String>> by lazy {
        lines("stations.txt").associate { line ->
            val parts = line.split(' ')
            "${parts[0]} ${parts[1]}" to parts.drop(2)
        }
    }

    fun curated(station: String): List<String> = sources["list $station"].orEmpty().map { "VLRDCLAK5uy_$it" }
    fun seeds(station: String): List<String> = sources["seed $station"].orEmpty()

    /** «номер ролика|секунды|исполнитель|название», «|e» — с пометкой «E» */
    private val starters: Map<String, List<Song>> by lazy {
        val result = LinkedHashMap<String, MutableList<Song>>()
        var station = ""
        for (line in lines("starters.txt")) {
            if (line.startsWith("# ")) { station = line.drop(2); continue }
            val parts = line.split('|')
            result.getOrPut(station, ::mutableListOf) += Song.youTube(parts[0], parts[3], parts[2], parts[1].toInt()).copy(isExplicit = if (parts.size > 4) true else null)
        }
        result
    }

    /**
     * Песни, с которыми станция приходит на телефон. YouTube открывает «миксы», плейлисты и поиск не каждой сети и не каждой
     * стране, а сами песни — почти всем: молчит он — музыка начинается с них
     */
    fun starters(station: String): List<Song> = starters[station].orEmpty()

    /** Станции, на которых поют эти исполнители, ближайшие — первыми. О вкусе ничего не известно — популярная музыка */
    fun near(seeds: List<WaveSeed>): List<String> {
        val points = HashMap<String, Double>()
        val scenes = mapOf(RussianArtists.Scene.Pop to "rrupop", RussianArtists.Scene.Rap to "rrurap", RussianArtists.Scene.Chanson to "schanson")
        for (seed in seeds.take(60)) {
            val own = RussianArtists.scene(seed.name)?.mapNotNull(scenes::get) ?: genres.map { it.id }.filter { seed.key in artists.getValue(it) }
            for (station in own) points.merge(station, seed.weight, Double::plus)
        }
        return points.entries.sortedByDescending { it.value }.take(3).map { it.key }.ifEmpty { listOf("rrupop", "g14") }
    }

    private val artists: Map<String, Set<String>> by lazy { genres.associate { station -> station.id to starters(station.id).map { Names.artistKey(it.artist) }.toSet() } }

    internal fun lines(name: String): List<String> =
        RadioStations::class.java.getResourceAsStream("/radio/$name")?.use { stream -> stream.readBytes().decodeToString().lines().filter { it.isNotBlank() } }.orEmpty()
}

/**
 * Кто из русскоязычных исполнителей что поёт. По языку песни жанр не узнать: Гуф и Zivert поют по-русски, но на
 * «Русском попе» нужна только Zivert. А по-английски подписаны и 50 Cent, и Big Baby Tape — и второй на «Русском рэпе» нужен
 */
object RussianArtists {
    /** Своей станции у русского рока нет, но на поп и рэп он попадать не должен */
    enum class Scene { Pop, Rap, Chanson, Rock }

    private val scenes: Map<String, Set<Scene>> by lazy {
        val result = HashMap<String, Set<Scene>>()
        for (line in RadioStations.lines("russian.txt")) {
            val (names, artists) = line.split(": ", limit = 2)
            val scene = names.split(' ').map { name -> Scene.entries.first { it.name.lower() == name } }.toSet()
            for (artist in artists.split(", ")) key(artist).takeIf { it.isNotEmpty() }?.let { result[it] = scene }
        }
        result
    }

    /** Что поёт исполнитель; null — его нет в списках */
    fun scene(artist: String): Set<Scene>? = key(artist).takeIf { it.isNotEmpty() }?.let { scenes[it] }

    private val groupWord = rx("""\b(группа|гр)\b\.?""")

    /**
     * Одно имя пишут и кириллицей, и латиницей: «Моргенштерн» и «MORGENSHTERN». Сравниваем все буквы: по одним
     * согласным Snoop Dogg — «Синяя птица», а Korn — «Корни»
     */
    fun key(artist: String): String =
        NameMatching.spelling(groupWord.replace(artist.lower().replace('ё', 'е'), " ")).replace("kh", "h")
}
