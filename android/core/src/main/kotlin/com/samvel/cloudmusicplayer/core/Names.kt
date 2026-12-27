package com.samvel.cloudmusicplayer.core

import java.util.concurrent.ConcurrentHashMap

/** По чему узнаём исполнителя и одну и ту же песню в разных местах */
object Names {
    val placeholders = setOf(
        "", "неизвестныйисполнитель", "unknownartist", "unknown", "variousartists", "youtube",
        "youtubemusic", "радио", "медиатека", "загрузки",
    )

    private val separators = listOf(" feat.", " feat ", " ft.", " ft ", ", ", " & ", " x ", " и ", " vs.", " vs ", " with ")
    private val anySeparator = Regex(separators.joinToString("|") { Regex.escape(it) }, RegexOption.IGNORE_CASE)

    /** Все, кто назван исполнителями: «Macan & A.V.G feat. X» → Macan, A.V.G и X */
    fun all(raw: String): List<String> =
        raw.replace(" - Topic", "").split(anySeparator).map { it.trim() }.filter { it.isNotEmpty() }

    /** Основной исполнитель: «Macan & A.V.G feat. X» → «Macan», «Artist - Topic» → «Artist» */
    fun primary(raw: String): String {
        var name = raw.replace(" - Topic", "")
        for (separator in separators) {
            val at = name.indexOf(separator, ignoreCase = true)
            if (at > 0) name = name.substring(0, at)
        }
        return name.trim()
    }

    fun artistKey(artist: String): String = NameMatching.normalized(primary(artist))

    fun songKey(artist: String, title: String): String = artistKey(artist) + "|" + titleKey(title)

    private val guests = rx("""\s(?:feat|ft|featuring|при участии)\b.*$""")

    fun titleKey(title: String): String {
        val bracket = title.indexOfFirst { it == '(' || it == '[' }
        val main = guests.replace(if (bracket > 0) title.substring(0, bracket) else title, "")
        return NameMatching.normalized(main)
    }

    private val keys = ConcurrentHashMap<String, String>()

    /** «исполнитель|название» — та же песня из другого альбома, каталога или другим роликом */
    fun key(song: Song): String {
        val source = song.artist + "\u0001" + song.title
        return keys[source] ?: songKey(song.artist, song.title).also { if (keys.size > 20_000) keys.clear(); keys[source] = it }
    }
}

val Song.key: String get() = Names.key(this)
val Song.artistKey: String get() = key.substringBefore('|')

/**
 * Фильтр содержания для музыки, которую приложение подбирает само (радио, «Моя волна», похожие): без ненормативной
 * лексики и без сатанинского и оккультного. Поиск, чарты и своя медиатека не фильтруются — там человек выбирает сам
 */
object ContentFilter {
    const val EXPLICIT = "filterExplicitSongs"
    const val DARK = "filterDarkSongs"

    val hidesExplicit: Boolean get() = Core.prefs.bool(EXPLICIT, true)
    val hidesDark: Boolean get() = Core.prefs.bool(DARK, true)

    /** Станции, которых нет при включённом фильтре: в метале такой тематики больше всего */
    val darkStations = setOf("g1153")

    fun allows(song: Song): Boolean = !(hidesExplicit && song.isExplicit == true) && !(hidesDark && isDark(song.title, song.artist, song.album))

    private val darkWords = setOf(
        "satan", "satans", "satanic", "satanist", "satanism", "lucifer", "luciferian", "devil", "devils", "demon",
        "demons", "demonic", "antichrist", "hell", "hells", "hellfire", "666", "occult", "baphomet", "beelzebub",
        "witchcraft", "necronomicon", "ад", "ада", "аду", "адом",
    )

    /** Начала слов (кириллица и армянский: окончания меняются) */
    private val darkStems = listOf(
        "сатан", "дьявол", "демон", "люцифер", "антихрист", "бесовск", "оккульт", "вельзевул", "преисподн", "колдовств", "սատան",
    )

    /** Исполнители, у которых сатанинская или оккультная тематика — основная */
    private val darkArtists = listOf(
        "ghost", "behemoth", "deicide", "mayhem", "gorgoroth", "marduk", "watain", "dark funeral", "cradle of filth",
        "venom", "belphegor", "marilyn manson", "burzum", "dimmu borgir", "rotting christ", "king diamond",
        "mercyful fate", "slayer", "morbid angel", "glorior belli", "acherontas", "batushka",
    ).map(NameMatching::normalized).toSet()

    fun isDark(title: String, artist: String, album: String?): Boolean {
        if (Names.artistKey(artist) in darkArtists) return true
        return "$title ${album ?: ""}".replace('ё', 'е').replace('Ё', 'Е').words().any { word -> word in darkWords || darkStems.any(word::startsWith) }
    }
}
