package com.samvel.cloudmusicplayer.core

import java.util.Locale
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement

/** Настоящая эфирная радиостанция из открытого каталога Radio Browser (radio-browser.info) */
@Serializable
data class LiveStation(
    val id: String, val name: String, val url: String, val logo: String? = null, val country: String = "", val countryCode: String = "",
    val codec: String = "", val bitrate: Int = 0,
    /** Эфир не сплошным потоком, а кусками по списку (HLS) */
    val isHls: Boolean = false,
) {
    /** «Россия · 128 кбит/с» */
    val subtitle: String
        get() = listOfNotNull(
            (if (countryCode.isEmpty()) country else Locale.Builder().setRegion(countryCode).build().getDisplayCountry(RUSSIAN)).ifEmpty { null },
            bitrate.takeIf { it > 0 }?.let { "$it кбит/с" },
        ).joinToString(" · ")

    val cover: String? get() = logo?.replace("http://", "https://")?.takeIf { it.startsWith("https://") }
    val song: Song get() = Song(LiveRadio.PREFIX + id, name, subtitle.ifEmpty { "Радио" }, cover = cover)
}

/** Песня, которая звучала в эфире («Что играло») */
@Serializable
data class AirSong(val text: String, val station: String, val at: Long)

/** Жанр эфира: тег каталога, страна или название станции */
data class AirGenre(
    val id: String, val title: String, val tags: List<String> = emptyList(), val country: String? = null, val names: List<String> = emptyList(),
    /** Эти станции — первыми */
    val featured: List<String> = emptyList(),
    /** Станции, которых в каталоге нет: поток с официального сайта */
    val builtIn: List<LiveStation> = emptyList(),
)

object LiveRadio {
    const val PREFIX = "radio:"
    private val mirrors = listOf("de1", "de2", "nl1", "fi1", "at1").map { "https://$it.api.radio-browser.info" }
    private val agent = mapOf("User-Agent" to "CloudPlayer/1.0")
    private val answers = java.util.concurrent.ConcurrentHashMap<String, Pair<Long, List<LiveStation>>>()

    private val kavkazHit = LiveStation("builtin-kavkazhit", "Радио Кавказ Хит", "https://kavkazhit.hostingradio.ru:8017/kavkazhit96.mp3", null, "Russia", "RU", "MP3", 96)

    /** Любимые станции (★) и «Что играло» — новые сверху. Читает и записывает их `Library` вместе с остальным своим */
    val favorites = Library.Saved("LiveRadioFavorites.json", LiveStation.serializer())
    val played = Library.Saved("LiveRadioPlayed.json", AirSong.serializer())

    fun genres(country: String): List<AirGenre> = listOf(
        AirGenre("country-$country", "Популярное · " + Locale.Builder().setRegion(country).build().getDisplayCountry(RUSSIAN), country = country.uppercase()),
        AirGenre("ru", "Русское", country = "RU"),
        // Тега «кавказ» в каталоге нет — ищем по названию
        AirGenre("caucasus", "Кавказ", names = listOf("Кавказ", "Kavkaz", "Caucasus"),
            featured = listOf("кавказ хит", "kavkaz hit", "шансон", "chanson", "shanson", "душа кавказа"), builtIn = listOf(kavkazHit)),
        // Тег «chanson» есть и у французских станций — русские первыми
        AirGenre("chanson", "Шансон", listOf("chanson", "шансон", "russian chanson", "shanson"), featured = listOf("радио шансон", "шансон", "shanson")),
        AirGenre("pop", "Поп", listOf("pop")), AirGenre("rock", "Рок", listOf("rock")), AirGenre("hiphop", "Хип-хоп", listOf("hip hop")),
        AirGenre("electronic", "Электроника", listOf("electronic")), AirGenre("house", "Хаус", listOf("house")),
        AirGenre("techhouse", "Тех-хаус", listOf("tech house", "techhouse", "tech-house")), AirGenre("techno", "Техно", listOf("techno", "minimal techno")),
        AirGenre("dance", "Дэнс", listOf("dance")), AirGenre("lofi", "Lo-fi", listOf("lofi")), AirGenre("chillout", "Чилаут", listOf("chillout")),
        AirGenre("jazz", "Джаз", listOf("jazz")), AirGenre("classical", "Классика", listOf("classical")), AirGenre("rnb", "R&B", listOf("rnb")),
        AirGenre("metal", "Метал", listOf("metal")), AirGenre("80s", "80-е", listOf("80s")), AirGenre("90s", "90-е", listOf("90s")),
    ).distinctBy { it.country ?: it.id }

    /** null — каталог не ответил ни с одного адреса */
    suspend fun stations(genre: AirGenre): List<LiveStation>? {
        answers[genre.id]?.takeIf { Core.now() - it.first < 3600_000 }?.let { return it.second }
        val common = "order=clickcount&reverse=true&hidebroken=true&limit=80" + (genre.country?.let { "&countrycode=$it" } ?: "")
        val queries = when {
            genre.names.isNotEmpty() -> genre.names.map { "$common&name=${it.urlEncoded()}" }
            genre.tags.isNotEmpty() -> genre.tags.map { "$common&tag=${it.urlEncoded()}" }
            else -> listOf(common)
        }
        val found = queries.map { request("/json/stations/search?$it") }
        if (found.all { it == null }) return answers[genre.id]?.second ?: genre.builtIn.ifEmpty { null }
        val names = genre.builtIn.map { it.name.lower() }.toMutableSet()
        val all = found.filterNotNull().flatten().filter { names.add(it.name.lower()) }
        val (first, others) = all.partition { station -> genre.featured.any { it in station.name.lower() } }
        return (genre.builtIn + first + others).distinctBy { it.id }.take(40).also { if (it.isNotEmpty()) answers[genre.id] = Core.now() to it }
    }

    suspend fun search(text: String): List<LiveStation>? = request("/json/stations/search?order=clickcount&reverse=true&hidebroken=true&limit=40&name=${text.urlEncoded()}")

    /** Каталог считает прослушивания — так он поднимает живые станции */
    suspend fun countClick(station: LiveStation) {
        if (!station.id.startsWith("builtin-")) Http.get(mirrors[0] + "/json/url/" + station.id, agent, 8_000)
    }

    private suspend fun request(path: String): List<LiveStation>? {
        for (mirror in mirrors) {
            val answer = Http.get(mirror + path, agent, 8_000)
            if (answer.isOk) return answer.json.list.mapNotNull(::parse)
        }
        return null
    }

    private fun parse(node: JsonElement): LiveStation? {
        val url = node["url_resolved"].str?.ifEmpty { null } ?: node["url"].str?.ifEmpty { null } ?: return null
        val codec = node["codec"].str?.uppercase() ?: ""
        val name = node["name"].str?.trim()?.ifEmpty { null } ?: return null
        if ("FLV" in codec || "WMA" in codec || !url.startsWith("http", ignoreCase = true)) return null
        val code = node["countrycode"].str?.uppercase()?.takeIf { code -> code.length == 2 && code.all { it in 'A'..'Z' } } ?: ""
        return LiveStation(node["stationuuid"].str ?: return null, name, url, node["favicon"].str?.trim()?.ifEmpty { null }, node["country"].str ?: "", code, codec, node["bitrate"].int ?: 0, node["hls"].int == 1)
    }

    fun isFavorite(id: String) = favorites.value.any { it.id == id }

    fun toggleFavorite(station: LiveStation): Boolean {
        val isSaved = isFavorite(station.id)
        favorites.update { list -> if (isSaved) list.filterNot { it.id == station.id } else listOf(station) + list }
        return !isSaved
    }

    fun note(text: String, station: String) {
        if (played.value.firstOrNull()?.let { it.text == text && it.station == station } == true) return
        played.update { (listOf(AirSong(text, station, Core.now())) + it).take(300) }
    }
}
