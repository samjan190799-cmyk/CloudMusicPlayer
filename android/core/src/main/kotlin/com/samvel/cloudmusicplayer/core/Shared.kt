package com.samvel.cloudmusicplayer.core

import kotlinx.serialization.Serializable

// Общая медиатека — та, что одинакова на всех устройствах человека. Поля называются так же, как на сервере
// (`server/src/library.mts`) и на iPhone. Сами песни не передаются: их узнают по номеру ролика или Apple

@Serializable
data class SharedSong(
    val title: String,
    val artist: String = "",
    val video: String? = null,
    /** Номер в каталоге Apple */
    val apple: String? = null,
    val album: String? = null,
    val seconds: Int? = null,
    val cover: String? = null,
    val explicit: Boolean? = null,
    /** Свой файл с другого устройства: здесь песню найдём по названию */
    val file: Boolean? = null,
    val at: Long? = null,
    val count: Int? = null,
) {
    /** Песня для этого устройства. `id` постоянный: по нему она узнаётся и в плеере, и в списках */
    fun open(): Song {
        val id = apple ?: video?.let { Song.YT + it } ?: (Song.NAMED + SongSet.identity(Song("", title, artist)).orEmpty().ifEmpty { NameMatching.normalized(title) })
        return Song(
            id, title, artist, album, seconds ?: 0, cover ?: video?.let(Covers::ofVideo), explicit,
            // У песни каталога ролик — это пара, а не она сама: не сыграет — `SoundFinder` подберёт другой
            videoId = video.takeIf { apple == null },
        )
    }

    companion object {
        fun of(song: Song, at: Long? = null, count: Int? = null) = SharedSong(
            song.title, song.artist,
            // Ролик, который выбрал сам человек, — это и есть песня, даже если он не сыграл и звук взяли из другого
            if (song.isYouTube) song.id.removePrefix(Song.YT) else SoundFinder.known(song)?.videoId,
            song.id.takeIf { it.isNotEmpty() && it.all(Char::isDigit) },
            song.album, song.seconds.takeIf { it > 0 },
            // Обложка ролика собирается из его номера
            song.cover?.takeIf { !Covers.isYouTube(it) }, song.isExplicit?.takeIf { it }, at = at, count = count,
        )
    }
}

@Serializable
data class SharedPlaylist(
    val id: String,
    val name: String = "",
    val at: Long = 0,
    val songs: List<SharedSong> = emptyList(),
    /** Каким плейлист был до правки: так сервер отличит удалённую песню от той, что появилась на другом устройстве */
    val before: List<SharedSong>? = null,
)

/** Исполнитель, канал, альбом или плейлист, сохранённый в медиатеку */
@Serializable
data class SharedItem(
    val id: String,
    val kind: String,
    val title: String,
    val artist: String? = null,
    val cover: String? = null,
    val year: Int? = null,
    val count: Int? = null,
    /** Песни — только у тех альбомов, которые другое устройство само не откроет */
    val songs: List<SharedSong>? = null,
) {
    fun open(): Item? {
        val kind = kinds.entries.firstOrNull { it.value == kind }?.key ?: return null
        val isPerson = kind == Item.Kind.Artist || kind == Item.Kind.Channel
        // Номера нет — страницу найдём по названию
        val id = id.takeUnless { it.startsWith(Song.NAMED) } ?: ""
        return Item(
            kind, id, title, if (isPerson) "" else artist ?: "", cover, if (isPerson) title else artist ?: "",
            id.takeIf { isPerson && it.isNotEmpty() && it.all(Char::isDigit) }, year, count ?: songs?.size ?: 0,
        )
    }

    companion object {
        private val kinds = mapOf(Item.Kind.Album to "album", Item.Kind.Artist to "artist", Item.Kind.Playlist to "playlist", Item.Kind.Channel to "channel")

        fun of(item: Item): SharedItem {
            val isPerson = item.kind == Item.Kind.Artist || item.kind == Item.Kind.Channel
            return SharedItem(
                item.id.ifEmpty { Song.NAMED + Names.artistKey(item.title) }, kinds.getValue(item.kind), item.title,
                item.artist.takeIf { !isPerson && it.isNotEmpty() }, item.cover, item.year, item.count.takeIf { it > 0 },
            )
        }
    }
}

@Serializable
data class SharedNote(val text: String, val artist: String? = null, val song: String? = null, val opinion: String? = null, val at: Long = 0) {
    fun open() = Note(text, artist, song, Note.Opinion.entries.firstOrNull { it.name.lowercase() == opinion }, at)

    companion object {
        fun of(note: Note) = SharedNote(note.text, note.artist, note.song, note.opinion?.name?.lowercase(), note.at)
    }
}

/** Любимая радиостанция. `hls` — эфир не сплошным потоком, а кусками */
@Serializable
data class SharedStation(
    val id: String, val name: String = "", val url: String = "", val logo: String? = null, val country: String? = null, val code: String? = null,
    val codec: String? = null, val bitrate: Int? = null, val hls: Boolean? = null,
) {
    fun open() = LiveStation(id, name, url, logo, country ?: "", code ?: "", codec ?: "", bitrate ?: 0, hls == true)

    companion object {
        private val address = Regex("^https?://[^\\s/]", RegexOption.IGNORE_CASE)

        /** null — сервер такую не примет: адрес не из интернета. Она остаётся только здесь */
        fun of(station: LiveStation): SharedStation? {
            val isFit = address.containsMatchIn(station.url) && station.url.length <= 2000 && station.id.isNotBlank() && station.id.length <= 100 && station.name.isNotBlank()
            return if (!isFit) null else SharedStation(
                station.id, station.name, station.url, station.cover, station.country.ifEmpty { null }, station.countryCode.ifEmpty { null },
                station.codec.ifEmpty { null }, station.bitrate.takeIf { it > 0 }, station.isHls.takeIf { it },
            )
        }
    }
}

@Serializable
data class SharedLibrary(
    val favorites: List<SharedSong> = emptyList(),
    val playlists: List<SharedPlaylist> = emptyList(),
    val dislikes: List<SharedSong> = emptyList(),
    val follows: List<SharedItem> = emptyList(),
    val albums: List<SharedItem> = emptyList(),
    val notes: List<SharedNote> = emptyList(),
    val history: List<SharedSong> = emptyList(),
    /** Скачанное и свои файлы на других устройствах: номер устройства → песни */
    val songs: Map<String, List<SharedSong>> = emptyMap(),
    /** Любимые станции в своём порядке. null — сервер прежний и о них не знает */
    val stations: List<SharedStation>? = null,
    /** «Что играло» в эфире */
    val heard: List<AirSong> = emptyList(),
    /** Настройки: порядок жанров, фильтры песен. Что приложению незнакомо, оно хранит и не трогает */
    val extras: Map<String, String> = emptyMap(),
)

@Serializable
data class SharedDevice(val id: String, val name: String = "", val kind: String = "", val seen: Long = 0, val isThis: Boolean = false)

/**
 * Каким устройство показало себя серверу в прошлый раз. Ключи — местные: сравнив с тем, что есть сейчас,
 * видим, что человек добавил и убрал. Чего устройство не умеет показать, того здесь нет — и на сервере оно не пропадёт
 */
@Serializable
data class Shown(
    val favorites: Map<String, SharedSong> = emptyMap(),
    val dislikes: Map<String, SharedSong> = emptyMap(),
    val songs: Map<String, SharedSong> = emptyMap(),
    val follows: Map<String, SharedItem> = emptyMap(),
    val albums: Map<String, SharedItem> = emptyMap(),
    val notes: Map<String, SharedNote> = emptyMap(),
    val history: Map<String, SharedSong> = emptyMap(),
    val playlists: Map<String, SharedPlaylist> = emptyMap(),
    /** Списком: станции переставляют, а у остального порядок — по времени */
    val stations: List<SharedStation> = emptyList(),
    val heard: Map<String, AirSong> = emptyMap(),
    val extras: Map<String, String> = emptyMap(),
) {
    /** Разделы, где что-то есть */
    internal val filled: Set<Part> get() = mapOf(
        Part.Favorites to favorites.size, Part.Dislikes to dislikes.size, Part.Playlists to playlists.size, Part.Follows to follows.size,
        Part.Albums to albums.size, Part.Notes to notes.size, Part.History to history.size, Part.Stations to stations.size, Part.Heard to heard.size,
    ).filterValues { it > 0 }.keys
}

/** `fill` — песни, о которых узнали больше: добавлять их не нужно, даже если на другом устройстве их уже убрали */
@Serializable
data class Change<T>(val add: List<T> = emptyList(), val remove: List<T> = emptyList(), val fill: List<T> = emptyList())

@Serializable
data class PlaylistChange(val add: List<SharedPlaylist> = emptyList(), val remove: List<SharedPlaylist> = emptyList(), val edit: List<SharedPlaylist> = emptyList())

/** По `was` сервер отличит станцию, которую убрали здесь, от той, что появилась на другом устройстве */
@Serializable
data class StationsChange(val was: List<String> = emptyList(), val now: List<SharedStation> = emptyList())

/** `isFirst` — чужих настроек устройство ещё не видело: свои оно предлагает, а не навязывает */
@Serializable
data class ExtrasChange(val set: Map<String, String> = emptyMap(), val isFirst: Boolean = false)

/** Что изменилось с прошлого раза. Это и уходит на сервер */
@Serializable
data class Changes(
    val favorites: Change<SharedSong>? = null,
    val dislikes: Change<SharedSong>? = null,
    val songs: Change<SharedSong>? = null,
    val follows: Change<SharedItem>? = null,
    val albums: Change<SharedItem>? = null,
    val notes: Change<SharedNote>? = null,
    val history: Change<SharedSong>? = null,
    val clearsHistory: Boolean? = null,
    val playlists: PlaylistChange? = null,
    val stations: StationsChange? = null,
    val heard: Change<AirSong>? = null,
    val extras: ExtrasChange? = null,
) {
    val isEmpty: Boolean get() = this == Changes()

    companion object {
        /** `lost` — разделы, чьи файлы на устройстве пропали: из них ничего не удаляем */
        fun between(was: Shown, now: Shown, lost: Set<Part> = emptySet(), isFirst: Boolean = false): Changes {
            val isCleared = Part.History !in lost && isCleared(was.history, now.history)
            return Changes(
                songs(was.favorites, now.favorites, Part.Favorites in lost),
                songs(was.dislikes, now.dislikes, Part.Dislikes in lost),
                songs(was.songs, now.songs, false),
                change(was.follows, now.follows, Part.Follows in lost),
                change(was.albums, now.albums, Part.Albums in lost),
                change(was.notes, now.notes, Part.Notes in lost),
                history(if (isCleared) emptyMap() else was.history, now.history),
                true.takeIf { isCleared },
                playlists(was.playlists, now.playlists, Part.Playlists in lost),
                (if (Part.Stations in lost) emptyList() else was.stations).let { before ->
                    if (before == now.stations) null else StationsChange(before.map { it.id }, now.stations)
                },
                change(was.heard, now.heard, Part.Heard in lost),
                now.extras.filter { (key, value) -> was.extras[key] != value }.ifEmpty { null }?.let { ExtrasChange(it, isFirst) },
            )
        }

        private fun <T> change(was: Map<String, T>, now: Map<String, T>, isLost: Boolean, isRicher: (T, T) -> Boolean = { _, _ -> false }): Change<T>? {
            val change = Change(
                add = now.filterKeys { it !in was }.values.toList(),
                remove = if (isLost) emptyList() else was.filterKeys { it !in now }.values.toList(),
                fill = now.filter { (key, item) -> was[key]?.let { isRicher(it, item) } == true }.values.toList(),
            )
            return change.takeIf { it != Change<T>() }
        }

        /** Нашёлся ролик, номер Apple или обложка: другим устройствам не придётся искать их самим */
        private fun songs(was: Map<String, SharedSong>, now: Map<String, SharedSong>, isLost: Boolean) = change(was, now, isLost) { old, new ->
            (old.video == null && new.video != null) || (old.apple == null && new.apple != null) || (old.cover == null && new.cover != null)
        }

        /**
         * Прослушивания складываются: отправляем, сколько прибавилось. Ту же песню могли включить из другого источника:
         * строка в истории остаётся одна, а номер у неё уже новый — прежние прослушивания серверу известны
         */
        private fun history(was: Map<String, SharedSong>, now: Map<String, SharedSong>): Change<SharedSong>? {
            val renamed = was.filterKeys { it !in now }.values.groupBy { SongSet.identity(it.open()) }
            return now.mapNotNull { (key, song) ->
                val before = listOfNotNull(was[key]) + SongSet.identity(song.open())?.let(renamed::get).orEmpty()
                val more = (song.count ?: 1) - before.sumOf { it.count ?: 1 }
                song.copy(count = more).takeIf { more > 0 && before.none { it.at == song.at } }
            }.takeIf { it.isNotEmpty() }?.let { Change(it) }
        }

        /**
         * Историю очистили — и, может быть, уже успели что-то включить. Поодиночке записи не исчезают, а тут из прежних
         * не осталось ни одной нетронутой, и не потому, что все эти песни включили ещё раз
         */
        private fun isCleared(was: Map<String, SharedSong>, now: Map<String, SharedSong>): Boolean {
            if (was.isEmpty()) return false
            val named = now.values.mapNotNull { song -> SongSet.identity(song.open())?.let { it to song } }.toMap()
            val pairs = was.map { (key, song) -> song to (now[key] ?: SongSet.identity(song.open())?.let(named::get)) }
            return pairs.none { (old, new) -> new != null && new.at == old.at } && pairs.any { (old, new) -> (new?.count ?: 0) <= (old.count ?: 1) }
        }

        private fun playlists(was: Map<String, SharedPlaylist>, now: Map<String, SharedPlaylist>, isLost: Boolean): PlaylistChange? {
            val edit = now.mapNotNull { (id, playlist) ->
                val before = was[id]?.takeIf { it != playlist } ?: return@mapNotNull null
                // Имя не меняли — не отправляем: вдруг его поменяли на другом устройстве
                playlist.copy(name = if (playlist.name == before.name) "" else playlist.name, before = before.songs)
            }
            val add = now.filterKeys { it !in was }.values.toList()
            val remove = if (isLost) emptyList() else was.filterKeys { it !in now }.values.map { SharedPlaylist(it.id) }
            return PlaylistChange(add, remove, edit).takeIf { add.isNotEmpty() || remove.isNotEmpty() || edit.isNotEmpty() }
        }
    }
}

enum class Part { Favorites, Dislikes, Playlists, Follows, Albums, Notes, History, Stations, Heard }
