package com.samvel.cloudmusicplayer.core

import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer

@Serializable
data class Playlist(val id: String, val name: String, val songs: List<Song> = emptyList(), val createdAt: Long = 0)

@Serializable
data class Played(val song: Song, val count: Int = 1, val at: Long = 0)

/** 👎: песня сама больше не включается */
@Serializable
data class Mark(val song: Song, val at: Long = 0, val wasFavorite: Boolean = false)

/** Что человек рассказал ассистенту о своём вкусе */
@Serializable
data class Note(
    val text: String,
    /** О ком запись — её слушаются радио, волна и подборки */
    val artist: String? = null,
    /** Название, если речь об одной песне, а не обо всём исполнителе */
    val song: String? = null,
    val opinion: Opinion? = null,
    val at: Long = 0,
) {
    @Serializable
    enum class Opinion { Love, Ban }
}

/** Узнаёт песню: номера у YouTube, Apple и Deezer свои, а название и исполнитель общие */
class SongSet(songs: Collection<Song>) {
    private val ids = HashSet<String>(songs.size * 2)
    private val keys = HashSet<String>(songs.size * 2)

    init {
        for (song in songs) {
            ids += song.id
            song.videoId?.let { ids += Song.YT + it }
            identity(song)?.let { keys += it }
        }
    }

    operator fun contains(song: Song): Boolean =
        song.id in ids || (song.videoId != null && Song.YT + song.videoId in ids) || (keys.isNotEmpty() && identity(song)?.let { it in keys } == true)

    companion object {
        /** «На дне (feat. Егор Крид)» и «На дне» — одна песня, а «(Remix)» и «(Live)» — уже другие записи */
        private val guests = rx("""\s*[(\[]\s*(feat|ft|featuring|with|при уч)\b[^)\]]*[)\]]|\s+(feat|ft|featuring)\b.*$""")
        private val known = ConcurrentHashMap<String, String>()

        /** Без исполнителя песню по названию не узнать: «Track 01» бывает в каждом альбоме */
        fun identity(song: Song): String? {
            val source = song.artist + "\u0001" + song.title
            val value = known[source] ?: run {
                val artist = Names.artistKey(song.artist).takeIf { it !in Names.placeholders && !SongText.isPlaceholder(song.artist) } ?: ""
                val title = NameMatching.normalized(guests.replace(song.title, ""))
                (if (artist.isEmpty() || title.isEmpty()) "" else "$artist|$title").also { if (known.size > 20_000) known.clear(); known[source] = it }
            }
            return value.ifEmpty { null }
        }

        fun same(first: Song, second: Song) = first.id == second.id || identity(first)?.let { it == identity(second) } == true
    }
}

/** Всё своё: ♥, плейлисты, история, 👎, подписки, станции и память ассистента. Лежит на телефоне, а с аккаунтом — на всех устройствах */
object Library {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default + Core.safety)

    /** Список, который сам сохраняется в файл. Пишем не чаще раза в полсекунды */
    class Saved<T>(private val file: String, private val serializer: KSerializer<T>) {
        private val values = MutableStateFlow<List<T>>(emptyList())
        val flow: StateFlow<List<T>> = values.asStateFlow()
        val value: List<T> get() = values.value
        @Volatile private var isWriting = false
        /** Прочитался ли файл. Нет — список пуст не потому, что его очистили */
        @Volatile var isRead = false
            private set

        fun load() {
            val text = Core.files.read(file)
            isRead = false
            if (text == null) return
            runCatching { json.decodeFromString(ListSerializer(serializer), text) }
                .onSuccess { values.value = it; isRead = true }
                .onFailure {
                    // Файл испорчен — откладываем его в сторону, а не затираем новым
                    Core.files.write("$file.bad", text)
                    Core.log("$file не прочитался: ${it.message}")
                }
        }

        fun update(change: (List<T>) -> List<T>) {
            values.update(change)
            writeSoon()
        }

        /** Заменить, только если с тех пор, как прочитали `old`, человек ничего не поменял. false — поменял */
        fun replace(old: List<T>, new: List<T>): Boolean {
            if (!values.compareAndSet(old, new)) return false
            if (old != new) writeSoon()
            return true
        }

        private fun writeSoon() {
            if (isWriting) return
            isWriting = true
            scope.launch {
                delay(500)
                isWriting = false
                write()
            }
        }

        fun write() = Core.files.write(file, json.encodeToString(ListSerializer(serializer), values.value))
        internal fun flush() { if (isWriting) write() }
    }

    /** Свежие — первыми */
    val favorites = Saved("Favorites.json", Song.serializer())
    val playlists = Saved("Playlists.json", Playlist.serializer())
    val history = Saved("History.json", Played.serializer())
    val follows = Saved("Follows.json", Item.serializer())
    val albums = Saved("Albums.json", Item.serializer())
    val dislikes = Saved("Dislikes.json", Mark.serializer())
    val notes = Saved("MusicMemory.json", Note.serializer())
    /** Когда поставили ♥: у самой песни этого нет, а порядок списка — ещё не время */
    internal val likes = Saved("Likes.json", Like.serializer())

    @Serializable
    internal data class Like(val id: String, val at: Long)

    /**
     * По этому времени песни встают на других устройствах, а из ♥ и 👎 остаётся то, что позже: в машине без интернета
     * до сверки проходят часы. Времени до выхода приложения не верим — у магнитол сбиваются часы
     */
    val likedAt: Map<String, Long> get() = likes.value.filter { it.at > Core.released }.associate { it.id to it.at }

    @Volatile private var liked = SongSet(emptyList())
    @Volatile private var disliked = SongSet(emptyList())
    @Volatile private var bans: Set<String> = emptySet()

    /** Вкус изменился — радио и волна подстраиваются */
    var onTasteChanged: () -> Unit = {}

    private val all get() = listOf(favorites, playlists, history, follows, albums, dislikes, notes, likes, LiveRadio.favorites, LiveRadio.played)

    fun load() {
        all.forEach { it.load() }
        rebuild()
    }

    /** Записать то, что ещё ждёт своей очереди: программа закрывается */
    fun flush() = all.forEach { it.flush() }

    fun writeAll() = all.forEach { it.write() }

    /** Всё сразу: то, что сравнивает и меняет синхронизация */
    data class Contents(
        val favorites: List<Song> = emptyList(),
        val dislikes: List<Mark> = emptyList(),
        val playlists: List<Playlist> = emptyList(),
        val follows: List<Item> = emptyList(),
        val albums: List<Item> = emptyList(),
        val notes: List<Note> = emptyList(),
        val history: List<Played> = emptyList(),
        val stations: List<LiveStation> = emptyList(),
        val heard: List<AirSong> = emptyList(),
    )

    val contents get() = Contents(
        favorites.value, dislikes.value, playlists.value, follows.value, albums.value, notes.value, history.value, LiveRadio.favorites.value, LiveRadio.played.value,
    )

    /** Разделы, где `old` уже изменил человек, не трогаем — и возвращаем их */
    fun replace(old: Contents, new: Contents): Set<Part> {
        val busy = buildSet {
            if (!favorites.replace(old.favorites, new.favorites)) add(Part.Favorites)
            if (!dislikes.replace(old.dislikes, new.dislikes)) add(Part.Dislikes)
            if (!playlists.replace(old.playlists, new.playlists)) add(Part.Playlists)
            if (!follows.replace(old.follows, new.follows)) add(Part.Follows)
            if (!albums.replace(old.albums, new.albums)) add(Part.Albums)
            if (!notes.replace(old.notes, new.notes)) add(Part.Notes)
            if (!history.replace(old.history, new.history)) add(Part.History)
            if (!LiveRadio.favorites.replace(old.stations, new.stations)) add(Part.Stations)
            if (!LiveRadio.played.replace(old.heard, new.heard)) add(Part.Heard)
        }
        rebuild()
        if (old.dislikes != new.dislikes || old.follows != new.follows || old.notes != new.notes) onTasteChanged()
        return busy
    }

    /** Разделы, чьи файлы не прочитались или пропали */
    val unread: Set<Part> get() = listOf(
        Part.Favorites to favorites, Part.Dislikes to dislikes, Part.Playlists to playlists, Part.Follows to follows,
        Part.Albums to albums, Part.Notes to notes, Part.History to history, Part.Stations to LiveRadio.favorites, Part.Heard to LiveRadio.played,
    ).filterNot { it.second.isRead }.map { it.first }.toSet()

    private fun rebuild() {
        liked = SongSet(favorites.value)
        disliked = SongSet(dislikes.value.map { it.song })
        bans = notes.value.filter { it.opinion == Note.Opinion.Ban }.mapNotNull(::noteKey).toSet()
    }

    // MARK: ♥

    fun isFavorite(song: Song): Boolean = song in liked

    /** true — теперь в избранном */
    fun toggleFavorite(song: Song): Boolean {
        if (isFavorite(song)) { removeFavorite(song); return false }
        addFavorites(listOf(song))
        return true
    }

    /** Добавить; того, что уже есть, не повторяем. Сколько добавилось */
    fun addFavorites(songs: List<Song>): Int {
        var fresh = emptyList<Song>()
        favorites.update { list ->
            val known = SongSet(list)
            fresh = unique(songs).filter { it !in known }
            fresh + list
        }
        rememberLikes(fresh)
        // Песне поставили ♥ — отметка «не нравится» больше не нужна
        val set = SongSet(songs)
        dislikes.update { marks -> marks.filter { it.song !in set } }
        rebuild()
        return fresh.size
    }

    private fun rememberLikes(songs: List<Song>) {
        if (songs.isEmpty()) return
        val now = Core.now()
        val fresh = songs.mapIndexed { index, song -> Like(song.id, now - index) }
        likes.update { list ->
            val kept = favorites.value.map { it.id }.toSet() - fresh.map { it.id }.toSet()
            fresh + list.filter { it.id in kept }
        }
    }

    fun removeFavorite(song: Song) {
        favorites.update { list -> list.filterNot { SongSet.same(it, song) } }
        rebuild()
    }

    // MARK: 👎

    fun isDisliked(song: Song): Boolean = song in disliked

    fun dislike(song: Song): Mark {
        val mark = Mark(song, Core.now(), isFavorite(song))
        dislikes.update { it + mark }
        favorites.update { list -> list.filterNot { SongSet.same(it, song) } }
        rebuild()
        return mark
    }

    /** Снять отметку. true — вместе с ней вернулось ♥, которое она сняла */
    fun undoDislike(song: Song): Boolean {
        val removed = dislikes.value.filter { SongSet.same(it.song, song) }
        dislikes.update { marks -> marks.filterNot { SongSet.same(it.song, song) } }
        val returned = removed.filter { it.wasFavorite }.map { it.song }
        if (returned.isNotEmpty()) favorites.update { returned + it }
        rememberLikes(returned)
        rebuild()
        return returned.isNotEmpty()
    }

    /** Можно включить без просьбы: у песни нет 👎, и ни её, ни исполнителя не просили больше не ставить */
    fun isWelcome(song: Song): Boolean = !isDisliked(song) && !isBanned(song)

    // MARK: Мнения об исполнителях

    fun opinions(): Opinions {
        val result = Opinions()
        for (song in favorites.value) result.likes.merge(song.artistKey, 1, Int::plus)
        for (mark in dislikes.value) mark.song.artistKey.takeIf { it.isNotEmpty() }?.let { result.dislikes.merge(it, 1, Int::plus) }
        result.favorites += (artists(Note.Opinion.Love) + follows.value.map { it.title }).map(Names::artistKey)
        result.banned += artists(Note.Opinion.Ban).map(Names::artistKey)
        return result
    }

    fun artists(opinion: Note.Opinion): List<String> = notes.value.filter { it.opinion == opinion && it.song == null }.mapNotNull { it.artist }

    // MARK: Память ассистента

    private fun noteKey(note: Note): String? {
        if (note.opinion == null) return null
        return NameMatching.nameKey(note.artist ?: return null) + (note.song?.let(::titleKey) ?: "")
    }

    private fun titleKey(title: String) = "|" + NameMatching.nameKey(NameMatching.titleParts(title).firstOrNull() ?: title)

    fun isBanned(song: Song): Boolean {
        val bans = bans
        if (bans.isEmpty()) return false
        val artists = (Names.all(song.artist) + song.artist).map(NameMatching::nameKey).filter { it.isNotEmpty() }.toSet()
        if (artists.any { it in bans }) return true
        val title = titleKey(song.title)
        return artists.any { it + title in bans }
    }

    /** Новое мнение об исполнителе заменяет прежнее, а повтор того же самого не записывается. true — запомнили новое */
    fun remember(source: Note): Boolean {
        val artist = source.artist?.trim()?.ifEmpty { null }
        // Мнение без исполнителя ни на что не влияет, а любовь к одной песне — ещё не к исполнителю
        val opinion = source.opinion?.takeIf { artist != null && !(it == Note.Opinion.Love && source.song != null) }
        val note = Note(source.text.trim().take(200), artist.takeIf { opinion != null }, source.song.takeIf { opinion != null }, opinion, Core.now())
        val key = noteKey(note)
        val isKnown = notes.value.any { old ->
            NameMatching.normalized(old.text) == NameMatching.normalized(note.text) || (key != null && old.opinion == note.opinion && noteKey(old) == key)
        }
        if (note.text.isEmpty() || isKnown) return false
        notes.update { list -> (list.filterNot { key != null && noteKey(it) == key } + note).takeLast(100) }
        rebuild()
        onTasteChanged()
        return true
    }

    fun forget(forgotten: Collection<Note>) {
        notes.update { list -> list.filterNot { it in forgotten } }
        rebuild()
        onTasteChanged()
    }

    // MARK: История, подписки, альбомы

    fun played(song: Song) {
        history.update { list ->
            // Подпись ролика могла смениться, и песня узнаётся сразу в двух прежних строках — остаётся одна
            val (same, others) = list.partition { SongSet.same(it.song, song) }
            (listOf(Played(song, same.sumOf { it.count } + 1, Core.now())) + others).take(500)
        }
    }

    fun toggleFollow(artist: Item): Boolean {
        val key = Names.artistKey(artist.title)
        val isFollowed = follows.value.any { Names.artistKey(it.title) == key }
        follows.update { list -> if (isFollowed) list.filterNot { Names.artistKey(it.title) == key } else listOf(artist) + list }
        onTasteChanged()
        return !isFollowed
    }

    fun toggleAlbum(album: Item): Boolean {
        val isSaved = albums.value.any { it.id == album.id }
        albums.update { list -> if (isSaved) list.filterNot { it.id == album.id } else listOf(album) + list }
        return !isSaved
    }

    // MARK: Плейлисты

    fun createPlaylist(name: String, songs: List<Song> = emptyList()): Playlist {
        val playlist = Playlist(java.util.UUID.randomUUID().toString(), name.trim().ifEmpty { "Новый плейлист" }, unique(songs), Core.now())
        playlists.update { listOf(playlist) + it }
        return playlist
    }

    /** Сколько песен добавилось: повторы пропускаем */
    fun addToPlaylist(id: String, songs: List<Song>): Int {
        var added = 0
        change(id) { playlist ->
            val known = SongSet(playlist.songs)
            val fresh = unique(songs).filter { it !in known }
            added = fresh.size
            playlist.copy(songs = playlist.songs + fresh)
        }
        return added
    }

    fun removeFromPlaylist(id: String, song: Song) = change(id) { it.copy(songs = it.songs.filterNot { other -> other.id == song.id }) }
    fun renamePlaylist(id: String, name: String) = change(id) { it.copy(name = name.trim().ifEmpty { it.name }) }
    fun deletePlaylist(id: String) = playlists.update { list -> list.filterNot { it.id == id } }

    fun moveInPlaylist(id: String, from: Int, to: Int) = change(id) { playlist ->
        if (from !in playlist.songs.indices || to !in playlist.songs.indices) return@change playlist
        playlist.copy(songs = playlist.songs.toMutableList().apply { add(to, removeAt(from)) })
    }

    private fun change(id: String, edit: (Playlist) -> Playlist) = playlists.update { list -> list.map { if (it.id == id) edit(it) else it } }
    private fun unique(songs: List<Song>) = songs.distinctBy { it.id }.distinctBy { SongSet.identity(it) ?: it.id }
}

/** Что человек думает об исполнителях: ♥, подписки, 👎 и просьбы ассистенту (ключ — `Names.artistKey`) */
class Opinions {
    val likes = HashMap<String, Int>()
    val dislikes = HashMap<String, Int>()
    val favorites = HashSet<String>()
    val banned = HashSet<String>()

    /**
     * Больше не ставить. 👎 ставят в любом плеере, и у любимого исполнителя бывают неудачные песни: он уходит,
     * только если отметок не меньше `atLeast` и больше, чем ♥, и на него не подписаны
     */
    fun isOut(artist: String, atLeast: Int = 2): Boolean {
        if (artist in banned) return true
        val count = dislikes[artist] ?: 0
        return count >= atLeast && count > (likes[artist] ?: 0) && artist !in favorites
    }

    /** Как часто радио ставит исполнителя: 1 — обычно, любимого — до трёх раз чаще, с 👎 — редко, 0 — никогда */
    fun weight(artist: String): Double {
        if (isOut(artist)) return 0.0
        if (isOut(artist, 1)) return 0.2
        val hearts = (likes[artist] ?: 0) - (dislikes[artist] ?: 0)
        return 1.0 + (if (artist in favorites) 2 else hearts).coerceIn(0, 2)
    }
}
