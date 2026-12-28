package com.samvel.cloudmusicplayer.core

import kotlinx.serialization.Serializable

/**
 * Песня, откуда бы она ни пришла. Названия и обложки — из каталога Apple, звук — с YouTube.
 * id: номер песни в каталоге Apple («1440857781») или «yt:<номер ролика>»
 */
@Serializable
data class Song(
    val id: String,
    val title: String,
    val artist: String,
    val album: String? = null,
    val seconds: Int = 0,
    val cover: String? = null,
    val isExplicit: Boolean? = null,
    val genres: List<String> = emptyList(),
    val artistId: String? = null,
    val albumId: String? = null,
    val year: Int? = null,
    val track: Int? = null,
    /** Номер ролика со звуком, если он уже известен */
    val videoId: String? = null,
) {
    val isYouTube: Boolean get() = id.startsWith(YT)

    companion object {
        const val YT = "yt:"
        /** Песня с другого устройства, у которой нет ни ролика, ни номера Apple: известны только название и исполнитель */
        const val NAMED = "name:"

        fun youTube(videoId: String, title: String, channel: String, seconds: Int) = Song(
            id = YT + videoId, title = title, artist = channel, seconds = seconds, cover = Covers.ofVideo(videoId), videoId = videoId,
        )
    }
}

/** Обложка нужного размера: у Apple и Deezer размер стоит прямо в адресе */
object Covers {
    fun ofVideo(videoId: String) = "https://i.ytimg.com/vi/$videoId/hqdefault.jpg"

    private val appleSize = Regex("""/\d+x\d+(?:bb|cc|sr)?(?:-\d+)?\.(jpg|png|webp)$""")
    private val deezerSize = Regex("""/\d+x\d+-""")
    private val videoId = Regex("""/vi/([\w-]{11})/""")

    fun sized(url: String?, pixels: Int): String? {
        if (url == null) return null
        return when {
            "mzstatic.com" in url -> url.replace(appleSize, "/${step(pixels)}x${step(pixels)}bb.jpg")
            "dzcdn.net" in url -> url.replace(deezerSize, "/${step(pixels)}x${step(pixels)}-")
            else -> url
        }
    }

    /** Немного разных размеров — чаще совпадение с уже скачанной картинкой */
    private fun step(pixels: Int) = when {
        pixels <= 200 -> 200
        pixels <= 400 -> 400
        pixels <= 600 -> 600
        else -> 1000
    }

    /** Обложки YouTube: большие есть не у всех, `mqdefault` — без чёрных полос, но маленькая */
    fun youTubeChain(url: String, pixels: Int): List<String> {
        val id = videoId.find(url)?.groupValues?.get(1) ?: return listOf(url)
        val base = "https://i.ytimg.com/vi/$id/"
        return if (pixels <= 220) listOf(base + "mqdefault.jpg", base + "hqdefault.jpg")
        else listOf(base + "maxresdefault.jpg", base + "hq720.jpg", base + "mqdefault.jpg", base + "hqdefault.jpg")
    }

    fun isYouTube(url: String) = "ytimg.com" in url || "img.youtube.com" in url
}

/** Альбом, исполнитель, плейлист или канал в выдаче */
@Serializable
data class Item(
    val kind: Kind,
    val id: String,
    val title: String,
    val subtitle: String = "",
    val cover: String? = null,
    val artist: String = "",
    val artistId: String? = null,
    val year: Int? = null,
    val count: Int = 0,
) {
    @Serializable
    enum class Kind { Album, Artist, Playlist, Channel }
}

/** Открытый альбом или плейлист */
@Serializable
data class SongPage(
    val item: Item,
    val songs: List<Song>,
    val note: String = "",
)
