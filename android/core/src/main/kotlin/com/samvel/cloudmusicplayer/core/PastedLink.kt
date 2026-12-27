package com.samvel.cloudmusicplayer.core

import kotlinx.serialization.json.JsonElement
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** Ссылка, скопированная в приложении YouTube или YouTube Music. Здесь только разбор адреса */
sealed interface PastedLink {
    /** Видео, Shorts или запись эфира. `playlist` — страница «VL…», если ссылку скопировали внутри плейлиста */
    data class Watch(val id: String, val playlist: String?) : PastedLink
    /** Плейлист; альбомами YouTube Music тоже делятся как плейлистом. Номер страницы — «VL…» */
    data class Playlist(val id: String) : PastedLink
    /** Страница альбома YouTube Music «MPREb_…» */
    data class Album(val id: String) : PastedLink
    /** Канал YouTube или исполнитель YouTube Music: номер «UC…» у них общий */
    data class Channel(val id: String) : PastedLink
    /** «@имя», «/c/…», «/user/…», клип: куда ведёт такой адрес, знает только сам YouTube (`YouTube.resolve`) */
    data class Page(val url: String) : PastedLink
    /** «Понравившиеся», «Смотреть позже», история: их YouTube показывает только владельцу */
    data object Personal : PastedLink

    companion object {
        /** Первая ссылка YouTube в тексте. В буфере обмена бывает и голый адрес, и фраза с ним */
        fun find(text: String): PastedLink? = addresses(text).firstNotNullOfOrNull(::parse)

        /** В тексте есть адрес YouTube — даже если открывать по нему нечего (главная, лента, запись в сообществе) */
        fun mentionsYouTube(text: String): Boolean = addresses(text).isNotEmpty()

        /** Адрес для поля: без «https://» и меток YouTube (кто поделился, откуда перешли) */
        fun caption(text: String): String? {
            val found = addresses(text)
            val address = found.firstOrNull { parse(it) != null } ?: found.firstOrNull() ?: return null
            val query = listOf("v", "list").mapNotNull { name -> address.queryParameter(name)?.let { "$name=$it" } }.joinToString("&")
            val path = address.pathSegments.joinToString("/", prefix = "/").takeIf { it != "/" } ?: ""
            return address.host.removePrefix("www.") + path + if (query.isEmpty()) "" else "?$query"
        }

        /** Адрес на YouTube: со схемой или без неё, но не часть чужого имени («notyoutube.com», «youtube.com.ru») */
        private val address = Regex(
            """(?<![\w.@-])(?:https?://)?(?:[a-z0-9-]+\.)*(?:youtube(?:-nocookie)?\.com|youtu\.be)(?=[/?#\s]|$)[^\s<>"«»]*""",
            RegexOption.IGNORE_CASE,
        )

        private fun addresses(text: String): List<HttpUrl> = address.findAll(text).mapNotNull { match ->
            var found = match.value.trim('.', ',', ';', ':', '!', ')', ']', '}', '\'').replace("&amp;", "&")
            if (!found.lower().startsWith("http")) found = "https://$found"
            found.toHttpUrlOrNull()
        }.toList()

        private val notMusic = setOf("feed", "results", "hashtag", "post", "gaming", "premium", "account", "redirect", "about", "t")

        private fun parse(address: HttpUrl): PastedLink? {
            val path = address.pathSegments.filter { it.isNotEmpty() }
            val list = identifier(address.queryParameter("list"))
            if (address.host.endsWith("youtu.be")) return videoId(path.firstOrNull())?.let { Watch(it, playlistPage(list)) }

            val second = path.getOrNull(1)
            return when (path.firstOrNull()?.lower()) {
                null, "watch", "playlist" ->
                    videoId(address.queryParameter("v") ?: second)?.let { Watch(it, playlistPage(list)) } ?: toPlaylist(list)
                "shorts", "live", "embed", "v", "e", "source", "podcast" ->
                    videoId(second)?.let { Watch(it, playlistPage(list)) } ?: toPlaylist(list)
                "browse", "channel" -> second?.let(::toPage)
                "attribution_link" -> address.queryParameter("u")?.let { find("https://www.youtube.com$it") }
                in notMusic -> null
                // Метку «кто поделился» и прочие параметры YouTube не отправляем — хватает пути
                else -> Page("https://www.youtube.com" + address.encodedPath)
            }
        }

        /** Куда ведёт адрес с именем — по `endpoint` из ответа YouTube */
        fun destination(endpoint: JsonElement): PastedLink? {
            videoId(endpoint["watchEndpoint"]["videoId"].str)?.let { return Watch(it, null) }
            endpoint["browseEndpoint"]["browseId"].str?.let { return toPage(it) }
            val url = endpoint["urlEndpoint"]["url"].str ?: return null
            return find(if (url.startsWith("/")) "https://www.youtube.com$url" else url)?.takeIf { it !is Page }
        }

        private fun toPage(browseId: String): PastedLink? {
            val id = identifier(browseId) ?: return null
            return when {
                id.startsWith("MPREb_") -> Album(id)
                id.startsWith("UC") -> Channel(id)
                id.startsWith("VL") -> toPlaylist(id.drop(2))
                // Подкаст YouTube Music — плейлист с приставкой
                id.startsWith("MPSP") -> toPlaylist(id.drop(4))
                else -> null
            }
        }

        private fun toPlaylist(list: String?): PastedLink? {
            if (list.isNullOrEmpty()) return null
            if (list in ownerOnly) return Personal
            playlistPage(list)?.let { return Playlist(it) }
            // «Микс» начинается с песни, чей номер стоит в конце, — её и открываем
            return videoId(list.takeLast(11))?.let { Watch(it, null) }
        }

        /** «Миксы» (RD…) YouTube собирает на ходу, а личные списки видит только владелец — страницы у них нет */
        private fun playlistPage(list: String?): String? {
            if (list.isNullOrEmpty() || list in ownerOnly) return null
            if (list.startsWith("RD") && !list.startsWith("RDCLAK")) return null
            return "VL$list"
        }

        private val ownerOnly = setOf("LL", "LM", "WL", "HL")

        /** Номер видео — ровно 11 знаков */
        private fun videoId(value: String?): String? = identifier(value)?.takeIf { it.length == 11 }

        /** Номера YouTube — латиница, цифры, «-» и «_»; то, что приклеилось следом («…&t=10»), отбрасываем */
        private fun identifier(value: String?): String? =
            value?.takeWhile { it.code < 128 && (it.isLetterOrDigit() || it == '-' || it == '_') }?.takeIf { it.isNotEmpty() }
    }
}
