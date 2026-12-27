package com.samvel.cloudmusicplayer.core

import java.util.concurrent.ConcurrentHashMap

/** Приводит «грязные» названия роликов к виду «Название — Исполнитель» */
object SongText {
    data class Name(val title: String, val artist: String)

    const val UNKNOWN_ARTIST = "Неизвестный исполнитель"

    /** Имена-заглушки, которые сервисы подставляют вместо исполнителя */
    private val placeholders = setOf(
        "", "устройство / файлы", "импорт", "youtube", "youtube music", "медиатека", "загрузки",
        "скачанный файл", "неизвестный исполнитель", "apple music", "<unknown>",
    )

    private val separators = listOf(" — ", " – ", " - ", " -- ")

    /** Мусор в скобках: (Official Video), [Lyrics], (Премьера клипа, 2024) и т.п. */
    private val noise = Regex(
        """\s*[(\[【][^)\]】]*(official|video|audio|lyric|visuali[sz]er|клип|премьера|видео|текст|hd|4k|mv|m/v|hq)[^)\]】]*[)\]】]""",
        setOf(RegexOption.IGNORE_CASE),
    )

    private val extensions = listOf(".mp3", ".m4a", ".flac", ".wav", ".aac", ".ogg", ".opus", ".wma", ".mp4", ".webm")
    private val cache = ConcurrentHashMap<String, Name>()

    fun isPlaceholder(artist: String) = artist.trim().lower() in placeholders

    fun display(title: String, artist: String?): Name {
        val key = title + "\u0001" + (artist ?: "")
        cache[key]?.let { return it }
        val result = compute(title, artist)
        if (cache.size > 3000) cache.clear()
        cache[key] = result
        return result
    }

    /** «Имя - Песня | Премьера клипа 2022», «Имя - Песня // Лейбл»: после черты — уже не название */
    private val tail = Regex("""\s+(?:\||//|•)\s+.*$""")
    private val noiseWord = rx("""\b(official|video|audio|lyric|visuali[sz]er|клип|премьера|видео|текст|mood|hd|4k|mv|hq|new|новинка|20[12]\d)""")

    private fun withoutTail(title: String): String {
        val found = tail.find(title)?.takeIf { it.range.first >= 2 } ?: return title
        val left = title.substring(0, found.range.first)
        return if (separators.any { it in left } || noiseWord.containsMatchIn(found.value)) left else title
    }

    private fun compute(rawTitle: String, rawArtist: String?): Name {
        var title = withoutTail(stripExtension(rawTitle).trim())
        var artist = cleanArtist(rawArtist ?: "")
        val isPlaceholder = artist.lower() in placeholders

        // «Исполнитель - Название»
        for (separator in separators) {
            val at = title.indexOf(separator)
            if (at < 0) continue
            val left = title.substring(0, at).trim()
            val right = title.substring(at + separator.length).trim()
            if (left.isEmpty() || right.isEmpty()) continue
            val leftLower = left.lower()
            val artistLower = artist.lower()
            if (isPlaceholder || (artistLower.isNotEmpty() && (artistLower in leftLower || leftLower in artistLower))) {
                artist = left
                title = right
            }
            break
        }

        title = noise.replace(title, "").replace("  ", " ").trim()
        if (title.isEmpty()) title = stripExtension(rawTitle)
        if (artist.lower() in placeholders) artist = rawArtist?.takeIf { it.isNotEmpty() } ?: UNKNOWN_ARTIST
        return Name(title, artist)
    }

    private fun stripExtension(value: String): String {
        val lower = value.lower()
        val found = extensions.firstOrNull { lower.endsWith(it) } ?: return value
        return value.dropLast(found.length)
    }

    private fun cleanArtist(value: String): String {
        var artist = value.trim().removeSuffix(" - Topic")
        if (artist.endsWith("VEVO") && artist.length > 4) artist = artist.dropLast(4)
        return artist.trim()
    }

    /** Без «(feat. …)», «[Remastered]» и т.п. */
    fun cleanTitle(title: String): String {
        var result = title
        for (opener in listOf("(", "[")) {
            val at = result.indexOf(opener)
            if (at > 0) result = result.substring(0, at)
        }
        val feat = result.indexOf(" feat.", ignoreCase = true).takeIf { it >= 0 } ?: result.indexOf(" ft.", ignoreCase = true)
        if (feat >= 0) result = result.substring(0, feat)
        return result.trim()
    }

    /** Первый из исполнителей: «Miyagi & Andy Panda» → «Miyagi» */
    fun primaryArtist(artist: String): String {
        val first = artist.split(',', '&').first().trim()
        return first.ifEmpty { artist }
    }

    /** «Rammstein - Sonne (Official Video)» + «Rammstein Official» → «Rammstein - Sonne» */
    fun searchQuery(title: String, artist: String): String {
        val cleanTitle = title.replace(Regex("""\s*[(\[【][^)\]】]*[)\]】]"""), "").trim()
        var cleanArtist = artist
        for (suffix in listOf(" - Topic", "VEVO", " Official", " official")) cleanArtist = cleanArtist.removeSuffix(suffix)
        cleanArtist = cleanArtist.trim()
        return if (cleanArtist.isEmpty() || cleanArtist.lower() in cleanTitle.lower()) cleanTitle else "$cleanArtist $cleanTitle"
    }
}
