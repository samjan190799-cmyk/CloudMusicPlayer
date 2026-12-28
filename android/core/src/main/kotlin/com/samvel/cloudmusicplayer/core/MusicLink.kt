package com.samvel.cloudmusicplayer.core

import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/**
 * «Поделиться» из других музыкальных приложений. Shazam, Apple Music и Deezer дают ссылку с номером — по нему песню
 * называет каталог. Остальные — только слова или адрес, который открывает лишь их приложение
 */
object MusicLink {
    sealed interface Target {
        data class Song(val id: String) : Target
        data class Album(val id: String) : Target
        data class Artist(val id: String) : Target
        /** Номера нет, но понятно, что искать */
        data class Words(val text: String) : Target
        /** Адрес чужого приложения, и больше ничего */
        data class Unknown(val app: String) : Target
    }

    private val address = Regex("""https?://[^\s<>"«»]+""", RegexOption.IGNORE_CASE)

    private fun addresses(text: String): List<HttpUrl> = address.findAll(text).mapNotNull { it.value.trim('.', ',', ';', ':', '!', ')', ']', '\'').toHttpUrlOrNull() }.toList()

    /** В тексте есть ссылка, и она не из YouTube */
    fun isIn(text: String): Boolean = !PastedLink.mentionsYouTube(text) && addresses(text).isNotEmpty()

    fun find(text: String): Target? {
        if (PastedLink.mentionsYouTube(text)) return null
        val link = addresses(text).firstOrNull() ?: return null
        val path = link.pathSegments.filter { it.isNotEmpty() }
        val host = link.host.removePrefix("www.").removePrefix("m.")
        /** Номер после слова: «song/<номер>/имя» у Shazam, «song/имя/<номер>» у Apple Music */
        fun number(after: String): String? = path.indexOf(after).takeIf { it >= 0 }?.let { place -> path.drop(place + 1).firstOrNull { part -> part.removePrefix("id").let { it.length >= 3 && it.all(Char::isDigit) } }?.removePrefix("id") }
        when {
            host == "music.apple.com" || host == "itunes.apple.com" || host == "geo.music.apple.com" -> {
                (link.queryParameter("i")?.takeIf { id -> id.isNotEmpty() && id.all(Char::isDigit) } ?: number("song"))?.let { return Target.Song(it) }
                number("album")?.let { return Target.Album(it) }
                number("artist")?.let { return Target.Artist(it) }
            }
            // «song» — номер Apple Music, «track» — собственный номер Shazam: по нему песню не найти, но её название есть в адресе
            host == "shazam.com" -> number("song")?.let { return Target.Song(it) } ?: path.lastOrNull()?.takeIf { part -> part.any(Char::isLetter) && part != "track" }
                ?.let { name -> return Target.Words(words(text).ifEmpty { name.replace('-', ' ') }) }
            host == "deezer.com" -> {
                number("track")?.let { return Target.Song(Deezer.PREFIX + it) }
                number("album")?.let { return Target.Album(Deezer.PREFIX + it) }
                number("artist")?.let { return Target.Artist(Deezer.PREFIX + it) }
            }
        }
        return words(text).takeIf { it.length >= 3 }?.let { Target.Words(it) } ?: Target.Unknown(names.entries.firstOrNull { host.endsWith(it.key) }?.value ?: host)
    }

    /** Адрес для поля: без «https://» и меток */
    fun caption(text: String): String? = addresses(text).firstOrNull()?.let { it.host.removePrefix("www.") + it.encodedPath.trimEnd('/') }

    private val names = mapOf("spotify.com" to "Spotify", "spotify.link" to "Spotify", "music.yandex.ru" to "Яндекс Музыки", "music.yandex.com" to "Яндекс Музыки", "vk.com" to "VK Музыки", "vk.ru" to "VK Музыки", "soundcloud.com" to "SoundCloud")

    /** Слова вокруг ссылки, которые к песне не относятся */
    private val filler = Regex(
        """(?iu)(?<![\p{L}\d])(я|я?\s*наш[её]ла?|узнала?|обнаружила?|с помощью|в приложении|послушайте?|слушайте?|слушаю|песн[юяи]|трек|композици[юя]|исполнител[ья]|исполняет|на|от|в|shazam|spotify|deezer|apple music|soundcloud|яндекс\.?\s?музык[аеиу]|vk\s?музык[аеиу]|i used|i just used|used|to discover|discovered|check out|listen to|on|by|song|track)(?![\p{L}\d])""",
    )

    /** «Я нашёл «ЯТЛ» (Zivert) с помощью Shazam. https://…» → «ЯТЛ Zivert» */
    fun words(text: String): String {
        val plain = address.replace(text, " ")
        val title = Regex("""[«“"]([^»”"]{1,80})[»”"]""").find(plain)
        val rest = filler.replace(if (title != null) plain.removeRange(title.range) else plain, " ")
        return ((title?.groupValues?.get(1) ?: "") + " " + rest.replace(Regex("""[^\p{L}\d&'’.\- ]"""), " ")).replace(Regex("""(?<![\p{L}\d])[.\-&'’]+(?![\p{L}\d])"""), " ").replace(Regex("""\s+"""), " ").trim().trim('.', ' ')
    }
}
