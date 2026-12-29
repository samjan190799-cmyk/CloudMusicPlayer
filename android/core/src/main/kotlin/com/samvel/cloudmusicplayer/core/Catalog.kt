package com.samvel.cloudmusicplayer.core

import java.util.LinkedHashMap
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.json.JsonElement

/** Страница исполнителя: его песни, альбомы и похожие */
data class ArtistPage(val item: Item, val songs: List<Song>, val albums: List<Item>, val similar: List<Item>)

/** Последние ответы каталогов: повторный поиск и возврат на страницу — без сети */
internal class Answers(private val limit: Int, private val keepMs: Long) {
    private class Kept(val at: Long, val value: JsonElement)
    private val values = object : LinkedHashMap<String, Kept>(16, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Kept>?) = size > limit
    }

    @Synchronized fun get(key: String): JsonElement? = values[key]?.takeIf { Core.now() - it.at < keepMs }?.value
    @Synchronized fun put(key: String, value: JsonElement) { values[key] = Kept(Core.now(), value) }
}

/**
 * Открытый каталог Apple (iTunes Search): названия, обложки, жанры, пометка «E». Ключа не нужно, но запросов — не больше
 * двадцати в минуту, а на одновременные он отвечает отказом. Поэтому они идут по одному; отказал — молчим и берём Deezer
 */
object Apple {
    private val gate = Mutex()
    private val answers = Answers(120, 3600_000)
    private var nextAt = 0L
    @Volatile private var refusedUntil = 0L
    private var refusals = 0

    /** Страна каталога: «Мой регион» в настройках, иначе — страна телефона */
    var defaultCountry = "am"
    val country: String get() = Core.prefs.get("region") ?: defaultCountry

    val isOpen: Boolean get() = Core.now() >= refusedUntil

    private suspend fun ask(path: String): JsonElement? {
        answers.get(path)?.let { return it }
        if (!isOpen) return null
        return gate.withLock {
            // Пока ждали очереди, тот же вопрос могли уже задать, а каталог — отказать
            answers.get(path)?.let { return@withLock it }
            if (!isOpen) return@withLock null
            delay((nextAt - Core.now()).coerceIn(0, 5_000))
            val answer = Http.get("https://itunes.apple.com/$path", timeoutMs = 10_000)
            nextAt = Core.now() + 900
            if (answer.status == 403 || answer.status == 429) {
                refusals += 1
                val pause = (20_000L shl minOf(refusals - 1, 4))
                refusedUntil = Core.now() + pause
                Core.log("Каталог Apple просит подождать: ${pause / 1000} с")
                return@withLock null
            }
            if (answer.isOk) refusals = 0
            answer.json?.also { if (answer.isOk) answers.put(path, it) }
        }
    }

    private suspend fun search(query: String, entity: String, limit: Int): List<JsonElement>? =
        ask("search?term=${query.urlEncoded()}&media=music&entity=$entity&limit=$limit&country=$country")?.get("results")?.list

    suspend fun songs(query: String, limit: Int = 50): List<Song>? = search(query, "song", limit)?.mapNotNull(::song)?.distinctBy { it.key }
    suspend fun albums(query: String, limit: Int = 30): List<Item>? = search(query, "album", limit)?.mapNotNull(::album)
    suspend fun artists(query: String, limit: Int = 15): List<Item>? = search(query, "musicArtist", limit)?.mapNotNull(::artist)

    /** Песня по номеру: длительность, альбом и жанр */
    suspend fun song(id: String, country: String = this.country): Song? = ask("lookup?id=$id&country=$country")?.get("results")?.list?.firstNotNullOfOrNull(::song)

    suspend fun album(id: String): SongPage? {
        val results = ask("lookup?id=$id&entity=song&limit=200&country=$country")?.get("results")?.list ?: return null
        val item = results.firstNotNullOfOrNull(::album) ?: return null
        val songs = results.mapNotNull(::song).sortedBy { (it.track ?: 0) }
        return SongPage(item.copy(count = songs.size), songs, listOfNotNull(item.year?.toString(), results.firstOrNull()["primaryGenreName"].str).joinToString(" • "))
    }

    suspend fun artistSongs(id: String): Pair<Item, List<Song>>? {
        val results = ask("lookup?id=$id&entity=song&limit=100&country=$country")?.get("results")?.list ?: return null
        val item = results.firstNotNullOfOrNull(::artist) ?: return null
        return item to results.mapNotNull(::song).distinctBy { it.key }
    }

    suspend fun artistAlbums(id: String): List<Item>? =
        ask("lookup?id=$id&entity=album&limit=200&country=$country")?.get("results")?.list?.mapNotNull(::album)
            ?.distinctBy { NameMatching.normalized(it.title) }?.sortedByDescending { it.year ?: 0 }

    /** Чарт страны: сто самых популярных песен (длительности в нём нет — её знает YouTube) */
    suspend fun chart(country: String = this.country): List<Song>? {
        val address = "chart/$country"
        val root = answers.get(address) ?: run {
            val answer = Http.get("https://rss.marketingtools.apple.com/api/v2/$country/music/most-played/100/songs.json", timeoutMs = 12_000)
            answer.json?.takeIf { answer.isOk }?.also { answers.put(address, it) } ?: return null
        }
        return root["feed"]["results"].list.mapNotNull { node ->
            Song(
                id = node["id"].str ?: return@mapNotNull null, title = node["name"].str ?: return@mapNotNull null,
                artist = node["artistName"].str ?: return@mapNotNull null, cover = node["artworkUrl100"].str,
                isExplicit = node["contentAdvisoryRating"].str?.let { it.lower().startsWith("expl") },
                genres = node["genres"].list.mapNotNull { it["name"].str }.filter { it != "Music" && it != "Музыка" },
                artistId = node["artistId"].str, year = node["releaseDate"].str?.take(4)?.toIntOrNull(),
            )
        }
    }

    private fun song(node: JsonElement): Song? {
        if (node["wrapperType"].str != "track" || node["kind"].str != "song") return null
        return Song(
            id = node["trackId"].str ?: return null, title = node["trackName"].str ?: return null, artist = node["artistName"].str ?: return null,
            album = node["collectionName"].str?.let(::plainAlbum), seconds = (node["trackTimeMillis"].int ?: 0) / 1000, cover = node["artworkUrl100"].str,
            isExplicit = node["trackExplicitness"].str?.let { it == "explicit" }, genres = listOfNotNull(node["primaryGenreName"].str),
            artistId = node["artistId"].str, albumId = node["collectionId"].str, year = node["releaseDate"].str?.take(4)?.toIntOrNull(),
            track = (node["trackNumber"].int ?: 0) + 1000 * ((node["discNumber"].int ?: 1) - 1),
        )
    }

    private fun album(node: JsonElement): Item? {
        if (node["wrapperType"].str != "collection") return null
        val name = node["artistName"].str ?: ""
        val year = node["releaseDate"].str?.take(4)?.toIntOrNull()
        return Item(
            Item.Kind.Album, node["collectionId"].str ?: return null, plainAlbum(node["collectionName"].str ?: return null),
            listOfNotNull(name.ifEmpty { null }, year?.toString()).joinToString(" • "), node["artworkUrl100"].str, name, node["artistId"].str, year,
            node["trackCount"].int ?: 0,
        )
    }

    private fun artist(node: JsonElement): Item? {
        if (node["wrapperType"].str != "artist") return null
        val name = node["artistName"].str ?: return null
        return Item(Item.Kind.Artist, node["artistId"].str ?: return null, name, node["primaryGenreName"].str ?: "", null, name, node["artistId"].str)
    }

    private fun plainAlbum(name: String) = name.removeSuffix(" - Single").removeSuffix(" - EP")
}

/** Deezer: фото исполнителей, похожие, их популярное; и запасной каталог, когда Apple просит подождать */
object Deezer {
    const val PREFIX = "dz:"
    private val answers = Answers(200, 6 * 3600_000)
    @Volatile private var refusedUntil = 0L

    private suspend fun ask(path: String): JsonElement? {
        answers.get(path)?.let { return it }
        repeat(3) { attempt ->
            delay((refusedUntil - Core.now()).coerceIn(0, 3_000))
            val answer = Http.get("https://api.deezer.com/$path", timeoutMs = 10_000)
            val root = answer.json?.takeIf { answer.isOk } ?: return null
            if (root["error"] == null) { answers.put(path, root); return root }
            // Больше 50 запросов за 5 секунд — подождать и спросить снова
            if (root["error"]["code"].int != 4) return null
            Core.log("Deezer просит подождать (попытка ${attempt + 1})")
            refusedUntil = Core.now() + 1_500
        }
        return null
    }

    suspend fun songs(query: String, limit: Int = 40): List<Song>? =
        ask("search?q=${query.urlEncoded()}&limit=$limit")?.get("data")?.list?.mapNotNull(::song)?.distinctBy { it.key }

    suspend fun albums(query: String, limit: Int = 25): List<Item>? = ask("search/album?q=${query.urlEncoded()}&limit=$limit")?.get("data")?.list?.mapNotNull { album(it, null) }

    suspend fun artists(query: String, limit: Int = 10): List<Item>? = ask("search/artist?q=${query.urlEncoded()}&limit=$limit")?.get("data")?.list?.mapNotNull(::artist)

    suspend fun album(id: String): SongPage? {
        val root = ask("album/${id.removePrefix(PREFIX)}") ?: return null
        val item = album(root, null) ?: return null
        val songs = root["tracks"]["data"].list.mapNotNull(::song).mapIndexed { index, song -> song.copy(track = index + 1, album = item.title, cover = item.cover ?: song.cover) }
        return SongPage(item.copy(count = songs.size), songs, listOfNotNull(item.year?.toString(), root["genres"]["data"][0]["name"].str).joinToString(" • "))
    }

    suspend fun song(id: String): Song? = ask("track/${id.removePrefix(PREFIX)}")?.let(::song)
    suspend fun artist(id: String): Item? = ask("artist/${id.removePrefix(PREFIX)}")?.let(::artist)
    suspend fun top(artistId: String, limit: Int = 50): List<Song>? = ask("artist/${artistId.removePrefix(PREFIX)}/top?limit=$limit")?.get("data")?.list?.mapNotNull(::song)?.distinctBy { it.key }
    suspend fun related(artistId: String, limit: Int = 20): List<Item>? = ask("artist/${artistId.removePrefix(PREFIX)}/related?limit=$limit")?.get("data")?.list?.mapNotNull(::artist)

    suspend fun albumsOf(artistId: String): List<Item>? {
        val id = artistId.removePrefix(PREFIX)
        val name = ask("artist/$id")?.get("name")?.str
        return ask("artist/$id/albums?limit=100")?.get("data")?.list?.filter { it["record_type"].str != "compile" }?.mapNotNull { album(it, name) }?.distinctBy { NameMatching.normalized(it.title) }?.sortedByDescending { it.year ?: 0 }
    }

    private val known = java.util.concurrent.ConcurrentHashMap<String, Item>()

    /** Исполнитель по имени: у каждого каталога свои номера. Имя пишут и кириллицей, и латиницей */
    suspend fun find(name: String): Item? {
        val key = Names.artistKey(name)
        if (key.isEmpty()) return null
        known[key]?.let { return it }
        val found = artists(name, 8) ?: return null
        val match = found.firstOrNull { NameMatching.normalized(it.title) == key }
            ?: found.firstOrNull { RussianArtists.key(it.title) == RussianArtists.key(Names.primary(name)) }
        return match?.also { known[key] = it }
    }

    private fun song(node: JsonElement): Song? {
        if (node["type"].str?.let { it != "track" } == true) return null
        val artist = node["artist"]
        val names = node["contributors"].list.mapNotNull { it["name"].str }
        return Song(
            id = PREFIX + (node["id"].str ?: return null), title = node["title"].str ?: return null,
            artist = names.takeIf { it.size > 1 }?.joinToString(", ") ?: artist["name"].str ?: return null, album = node["album"]["title"].str,
            seconds = node["duration"].int ?: 0, cover = node["album"]["cover_xl"].str ?: node["album"]["cover_big"].str ?: node["album"]["cover_medium"].str,
            isExplicit = node["explicit_lyrics"].bool, artistId = artist["id"].str?.let { PREFIX + it }, albumId = node["album"]["id"].str?.let { PREFIX + it },
        )
    }

    private fun album(node: JsonElement, artistName: String?): Item? {
        val name = node["artist"]["name"].str ?: artistName ?: ""
        val year = node["release_date"].str?.take(4)?.toIntOrNull()
        return Item(
            Item.Kind.Album, PREFIX + (node["id"].str ?: return null), node["title"].str ?: return null,
            listOfNotNull(name.ifEmpty { null }, year?.toString()).joinToString(" • "), node["cover_xl"].str ?: node["cover_big"].str ?: node["cover_medium"].str,
            name, node["artist"]["id"].str?.let { PREFIX + it }, year, node["nb_tracks"].int ?: 0,
        )
    }

    private fun artist(node: JsonElement): Item? {
        val name = node["name"].str ?: return null
        val id = PREFIX + (node["id"].str ?: return null)
        // У исполнителя без фото Deezer отдаёт серый кружок — его не показываем
        val picture = (node["picture_xl"].str ?: node["picture_big"].str)?.takeIf { "/artist//" !in it }
        return Item(Item.Kind.Artist, id, name, node["nb_fan"].int?.takeIf { it > 0 }?.let { "слушателей: ${"%,d".format(java.util.Locale.US, it).replace(',', '\u00A0')}" } ?: "", picture, name, id)
    }
}

/** Каталог для экранов: сначала Apple, а если он просит подождать — Deezer */
object Catalog {
    suspend fun songs(query: String): List<Song>? = Apple.songs(query)?.takeIf { it.isNotEmpty() } ?: Deezer.songs(query)
    suspend fun albums(query: String): List<Item>? = Apple.albums(query)?.takeIf { it.isNotEmpty() } ?: Deezer.albums(query)

    /** Исполнители — из Deezer: у него есть их фото, а у Apple в открытом каталоге фото нет */
    suspend fun artists(query: String): List<Item>? = Deezer.artists(query)?.takeIf { it.isNotEmpty() } ?: Apple.artists(query)

    suspend fun album(id: String): SongPage? = if (id.startsWith(Deezer.PREFIX)) Deezer.album(id) else Apple.album(id)

    /** Песня по номеру из ссылки. В магазине своей страны её может не быть — тогда спрашиваем американский */
    suspend fun song(id: String): Song? = if (id.startsWith(Deezer.PREFIX)) Deezer.song(id) else Apple.song(id) ?: if (Apple.isOpen && Apple.country != "us") Apple.song(id, "us") else null

    /** Имя и фото исполнителя по номеру из ссылки */
    suspend fun artist(id: String): Item? = if (id.startsWith(Deezer.PREFIX)) Deezer.artist(id) else Apple.artistSongs(id)?.first

    /** Страница исполнителя. Песни, альбомы и похожие приходят вместе; чего нет в одном каталоге, берём в другом */
    suspend fun artist(item: Item): ArtistPage? = coroutineScope {
        val deezer = if (item.id.startsWith(Deezer.PREFIX)) item else Deezer.find(item.title)
        val apple = item.id.takeIf { it.isNotEmpty() && it.all(Char::isDigit) }
        val top = async { deezer?.let { Deezer.top(it.id) } }
        val related = async { deezer?.let { Deezer.related(it.id) } }
        val albums = async { apple?.let { Apple.artistAlbums(it) } ?: deezer?.let { Deezer.albumsOf(it.id) } }
        val own = apple?.let { Apple.artistSongs(it) }
        val songs = (top.await().orEmpty() + own?.second.orEmpty()).distinctBy { it.key }
        val found = albums.await().orEmpty()
        if (songs.isEmpty() && found.isEmpty()) return@coroutineScope null
        ArtistPage(
            item.copy(cover = item.cover ?: deezer?.cover, subtitle = item.subtitle.ifEmpty { own?.first?.subtitle ?: deezer?.subtitle ?: "" }),
            songs, found, related.await().orEmpty(),
        )
    }

    suspend fun chart(country: String = Apple.country): List<Song>? = Apple.chart(country)

    /** Популярное: чарт своей страны, а если Apple его не ведёт — российский или американский */
    suspend fun popular(): List<Song> = listOf(Apple.country, "ru", "us").distinct().firstNotNullOfOrNull { Apple.chart(it)?.ifEmpty { null } }.orEmpty()

    /**
     * Обложка, альбом и правильная подпись для ролика YouTube: та же песня в каталоге.
     * `isQuick` — второй каталог не спрашиваем: он отвечает дольше и часто просит подождать
     */
    suspend fun caption(song: Song, isQuick: Boolean = false): Song? {
        val query = "${SongText.primaryArtist(song.artist)} ${SongText.cleanTitle(song.title)}"
        val key = song.key
        // Русских новинок в Deezer может не быть — тогда спрашиваем Apple: он отвечает реже, зато знает и жанр
        val match = Deezer.songs(query, 8)?.firstOrNull { isSame(song, it, key) }
            ?: (if (!isQuick && Apple.isOpen) Apple.songs(query, 8)?.firstOrNull { isSame(song, it, key) } else null) ?: return null
        // В Deezer русские песни бывают записаны латиницей («Nebesnye rozy») — тогда оставляем подпись ролика
        return song.copy(
            title = if (isCyrillic(song.title) && !isCyrillic(match.title)) SongText.cleanTitle(song.title) else match.title,
            artist = if (isCyrillic(song.artist) && song.artist.none { it in 'a'..'z' || it in 'A'..'Z' } && !isCyrillic(match.artist)) song.artist else match.artist,
            album = match.album, cover = match.cover ?: song.cover,
            isExplicit = match.isExplicit ?: song.isExplicit, genres = match.genres, artistId = match.artistId, albumId = match.albumId,
        )
    }

    sealed interface Outcome {
        data class Found(val song: Song) : Outcome
        data object Missing : Outcome
        /** Ни один каталог не ответил */
        data object Silent : Outcome
    }

    /** Песня по названию и исполнителю: в каталогах, а если там её нет — сам ролик YouTube */
    suspend fun find(title: String, artist: String): Outcome {
        val wanted = Song("ask", title, artist)
        val query = "${SongText.primaryArtist(artist)} ${SongText.cleanTitle(title)}".trim()
        val marks = TrackQuality.recordingMarks(title)
        fun best(songs: List<Song>) = songs.filter { isSame(wanted, it, wanted.key) }.minByOrNull { TrackQuality.recordingMarks(it.title) != marks }
        var isAnswered = false
        Deezer.songs(query, 15)?.let { found -> isAnswered = true; best(found)?.let { return Outcome.Found(it) } }
        if (Apple.isOpen) Apple.songs(query, 15)?.let { found -> isAnswered = true; best(found)?.let { return Outcome.Found(it) } }
        val videos = YouTube.searchVideos(query)?.videos
        if (videos != null) {
            isAnswered = true
            SoundFinder.strictMatch(videos, wanted)?.let { video -> return Outcome.Found(video.song().copy(title = title, artist = artist.ifEmpty { video.display.artist })) }
        }
        return if (isAnswered) Outcome.Missing else Outcome.Silent
    }

    /** Все песни исполнителя, известные каталогам; null — каталоги не ответили */
    suspend fun everything(artist: String): List<Song>? = coroutineScope {
        val found = Deezer.find(artist)
        val top = async { found?.let { Deezer.top(it.id, 100) } }
        val own = async { Apple.artists(artist)?.firstOrNull { NameMatching.nameKey(it.title) == NameMatching.nameKey(artist) }?.let { Apple.artistSongs(it.id)?.second } }
        val lists = listOfNotNull(top.await(), own.await())
        if (lists.isEmpty()) null else lists.flatten().filterNot { TrackQuality.isJunkVersion(it.title) }.distinctBy { it.key }
    }

    /** Альбом целиком по названию */
    suspend fun album(title: String, artist: String): List<Song>? {
        val found = Deezer.albums("$artist $title".trim(), 10) ?: return null
        val match = found.firstOrNull { NameMatching.titlesAlike(it.title, title) && (artist.isEmpty() || NameMatching.mentions(it.artist, artist)) } ?: return emptyList()
        return Deezer.album(match.id)?.songs
    }

    private fun isSame(video: Song, found: Song, key: String): Boolean {
        if (TrackQuality.introducesJunk(found.title, video.title)) return false
        if (video.seconds > 0 && found.seconds > 0 && kotlin.math.abs(video.seconds - found.seconds) > TrackQuality.allowedGap(video.seconds)) return false
        if (found.key == key) return true
        if (video.artist.isEmpty()) return NameMatching.titlesAlike(found.title, video.title)
        return NameMatching.titlesAlike(found.title, video.title) &&
            (NameMatching.mentions(video.artist, SongText.primaryArtist(found.artist)) || NameMatching.mentions(found.artist, SongText.primaryArtist(video.artist)))
    }

    private fun isCyrillic(text: String) = text.any { it in 'а'..'я' || it in 'А'..'Я' || it == 'ё' || it == 'Ё' }
}
