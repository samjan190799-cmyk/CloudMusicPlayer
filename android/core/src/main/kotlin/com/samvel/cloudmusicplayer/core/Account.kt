package com.samvel.cloudmusicplayer.core

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.flow.debounce
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put

/** Что скачано на другом устройстве человека */
data class Elsewhere(val device: SharedDevice, val songs: List<Song>)

/**
 * Аккаунт CloudPlayer: ♥, плейлисты и остальное — одни и те же на всех устройствах. Без него и без интернета
 * приложение работает как раньше: всё своё лежит на телефоне, а с сервером оно только сверяется
 */
object Account {
    const val SERVER = "https://cloudplayer-sync.netlify.app"
    /** Проверкам — сервер на своём компьютере */
    @Volatile var server = SERVER

    data class State(
        /** null — не вошли. Пустой — аккаунт из «Входа с Apple» на iPhone: логина у него нет, пока его не зададут */
        val login: String? = null,
        val devices: List<SharedDevice> = emptyList(),
        val elsewhere: List<Elsewhere> = emptyList(),
        val isBusy: Boolean = false,
        /** Когда всё совпало в последний раз */
        val at: Long = 0,
        /** Почему сейчас не совпадает */
        val problem: String? = null,
        private val orders: Map<String, List<String>> = emptyMap(),
    ) {
        /** Порядок, который человек задал на iPhone перетаскиванием. Чего в нём нет — на своём обычном месте */
        fun <T : Any> ordered(list: String, items: List<T>, id: (T) -> String): List<T> {
            val order = orders[list] ?: return items
            val known = items.associateBy(id)
            val result = order.mapNotNull(known::get).toMutableList()
            items.forEachIndexed { index, item -> if (id(item) !in order) result.add(minOf(index, result.size), item) }
            return result
        }
    }

    private val states = MutableStateFlow(State())
    val state: StateFlow<State> = states.asStateFlow()
    val isIn: Boolean get() = token != null

    /** Как это устройство называется в списке. `key` — чтобы после переустановки оно не появилось там вторым */
    class Me(val name: String, val kind: String, val key: String)

    @Volatile var me: () -> Me = { Me("Телефон", "phone", "") }
    /** Скачанные песни и когда они скачаны */
    @Volatile var downloads: () -> List<Pair<Song, Long>> = { emptyList() }

    /** Что помним о прошлой сверке */
    @Serializable
    private data class Memory(
        /** Метка общей медиатеки, которую это устройство уже видело */
        val have: String = "",
        val shown: Shown = Shown(),
        val devices: List<SharedDevice> = emptyList(),
        val songs: Map<String, List<SharedSong>> = emptyMap(),
        val albumSongs: Map<String, List<SharedSong>> = emptyMap(),
        /** Разделы, чьи файлы пропали с телефона: ждём, пока их вернёт сервер, а не удаляем эти песни на всех устройствах */
        val lost: Set<Part> = emptySet(),
        val at: Long = 0,
        /** Какие разделы понимала версия, которая это записала. Меньше, чем эта, — медиатеку нужно взять заново целиком */
        val knows: Int = 0,
    ) {
        val isBehind get() = have.isEmpty() || knows < KNOWS
    }

    /** 1 — станции, «Что играло» и настройки */
    private const val KNOWS = 1

    private const val FILE = "Shared.json"
    private const val TOKEN = "accountToken"
    private const val LOGIN = "accountLogin"
    /** Настройки, которых не должно быть в резервной копии */
    val secrets = setOf(TOKEN)

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default + Core.safety)
    private val lock = Mutex()
    @Volatile private var memory = Memory()
    /** Метка медиатеки, которая сейчас на устройстве. null — не вошли */
    private val seen = MutableStateFlow<String?>(null)
    private val token: String? get() = Core.prefs.get(TOKEN)

    /** После `Library.load()`. Память о сверке у большой медиатеки — мегабайты: читаем её, не задерживая открытие */
    fun load() {
        // Вход хранится отдельно и в резервную копию не попадает: на новом телефоне списки есть, а входа ещё нет
        states.value = State(Core.prefs.get(LOGIN).takeIf { isIn })
        val unread = Library.unread
        loading = scope.launch {
            val saved = Core.files.read(FILE)?.let { text -> runCatching { json.decodeFromString(Memory.serializer(), text) }.getOrNull() } ?: Memory()
            val lost = (saved.shown.filled intersect unread) - saved.lost
            memory = saved
            if (lost.isNotEmpty()) {
                Core.log("Аккаунт: не прочитались $lost — вернём с сервера")
                // Записываем сразу: до связи с сервером приложение могут открыть ещё не раз, а новый ♥ уже создаст файл заново
                keep(saved.copy(lost = saved.lost + lost))
            }
            if (isIn) show()
            seen.value = memory.have.takeIf { isIn }
        }
    }

    private var loading: Job? = null
    internal suspend fun ready() { loading?.join() }

    // MARK: Вход

    /** Возвращают null, если получилось, иначе — что сказать человеку */
    suspend fun signIn(login: String, password: String): String? = enter("signin", login, password)
    suspend fun signUp(login: String, password: String): String? = enter("signup", login, password)

    private suspend fun enter(request: String, login: String, password: String): String? {
        val answer = ask(request, buildJsonObject { put("login", login); put("password", password); put("device", device()) })
        if (!answer.isOk) return answer.problem
        start(answer.json)
        return null
    }

    /** Код, который показывает новое устройство. Секрет остаётся у него. Живёт `seconds` секунд */
    class Code(val digits: String, internal val secret: String, val seconds: Int) {
        val shown: String get() = digits.take(4) + "\u00A0" + digits.drop(4)
        /** Адрес для QR-кода: камера телефона откроет страницу, а она — приложение */
        val address: String get() = "$server/connect?code=$digits"
    }

    class CodeAnswer(val code: Code?, val problem: String?)

    suspend fun askCode(): CodeAnswer {
        val answer = ask("link/start", buildJsonObject { put("device", device()) })
        val digits = answer.json["code"].str
        val secret = answer.json["secret"].str
        if (!answer.isOk || digits == null || secret == null) return CodeAnswer(null, answer.problem)
        return CodeAnswer(Code(digits, secret, answer.json["seconds"].int ?: 600), null)
    }

    enum class Claim { Waiting, Done, Gone }

    /** Пустили ли это устройство. Спрашиваем, пока код на экране */
    suspend fun claim(code: Code): Claim {
        val answer = ask("link/claim", buildJsonObject { put("code", code.digits); put("secret", code.secret) })
        if (answer.status == 404) return Claim.Gone
        if (!answer.isOk || answer.json["isReady"].bool != true) return Claim.Waiting
        start(answer.json)
        return Claim.Done
    }

    /** Чьё устройство просится по этому коду: название или что сказать человеку */
    suspend fun look(code: String): Pair<SharedDevice?, String?> {
        val answer = ask("link/look", buildJsonObject { put("code", code) }, isIn = true)
        val device = answer.json["device"]
        if (!answer.isOk || device == null) return null to answer.problem
        return SharedDevice("", device["name"].str ?: "Устройство", device["kind"].str ?: "") to null
    }

    suspend fun confirm(code: String): String? = ask("link/confirm", buildJsonObject { put("code", code) }, isIn = true).run { if (isOk) null else problem }

    private suspend fun start(answer: JsonElement?) = lock.withLock {
        ready()
        val token = answer["token"].str ?: return@withLock
        // Прошлый аккаунт этому не указ: всё, что есть на устройстве, добавится к новому
        keep(Memory())
        Core.prefs.put(TOKEN, token)
        Core.prefs.put(LOGIN, answer["login"].str)
        states.value = State(answer["login"].str ?: "")
        Core.log("Аккаунт: устройство вошло")
        syncSoon(0)
    }

    /**
     * `keeps` — оставить ♥, плейлисты и остальное на этом устройстве. Скачанные файлы остаются в любом случае.
     * null — вышли, иначе — что сказать человеку
     */
    suspend fun signOut(keeps: Boolean): String? = withContext(Dispatchers.Default) {
        ready()
        lock.withLock {
            if (!keeps && isIn) {
                // Здесь песен не останется, поэтому сначала всё новое должно дойти до сервера
                exchange()?.let { return@withLock "Сначала нужно отправить последние изменения. $it" }
                // Пока вы здесь, устройство отключили с другого: песни остаются
                if (!isIn) return@withLock state.value.problem
            }
            // Не дошло до сервера — не страшно: устройство можно отключить с любого другого
            if (isIn) ask("signout", isIn = true)
            forget(keeps)
            null
        }
    }

    suspend fun delete(keeps: Boolean): String? = lock.withLock {
        val answer = ask("delete", isIn = true)
        if (!answer.isOk && answer.code != SIGNED_OUT) return@withLock answer.problem
        forget(keeps)
        null
    }

    suspend fun changePassword(password: String): String? =
        ask("password", buildJsonObject { put("password", password) }, isIn = true).run { if (isOk) null else problem }

    /** Для аккаунта из «Входа с Apple»: с логином и паролем войти можно и там, где iPhone нет под рукой */
    suspend fun setLogin(login: String, password: String): String? = manage("password", buildJsonObject { put("login", login); put("password", password) })

    suspend fun rename(device: SharedDevice, name: String): String? = manage("device/rename", buildJsonObject { put("id", device.id); put("name", name) })
    suspend fun remove(device: SharedDevice): String? = manage("device/remove", buildJsonObject { put("id", device.id) })

    private suspend fun manage(request: String, body: JsonObject): String? {
        val answer = ask(request, body, isIn = true)
        if (!answer.isOk) return answer.problem
        syncSoon(0)
        return null
    }

    private fun forget(keeps: Boolean) {
        Core.prefs.put(TOKEN, null)
        Core.prefs.put(LOGIN, null)
        keep(Memory())
        states.value = State()
        if (keeps) return
        Library.replace(Library.contents, Library.Contents())
        settings.values.forEach { Core.prefs.put(it, null) }
    }

    // MARK: Сверка с сервером

    private var planned: Job? = null
    private var plannedAt = 0L
    @Volatile private var failures = 0

    /**
     * Следит за своими списками и сверяется сам. `isNear` — приложение перед глазами: сделанное на другом устройстве
     * должно появляться само. Не перед глазами, но играет музыка — хватит и пяти минут
     */
    @OptIn(FlowPreview::class, ExperimentalCoroutinesApi::class)
    fun follow(downloaded: Flow<*>, isOnline: StateFlow<Boolean>, isNear: StateFlow<Boolean>, isPlaying: () -> Boolean): Job = scope.launch {
        val lists: List<Flow<*>> = with(Library) { listOf(favorites.flow, playlists.flow, follows.flow, albums.flow, dislikes.flow, notes.flow) } + LiveRadio.favorites.flow + downloaded
        val logs = listOf(Library.history.flow, LiveRadio.played.flow)
        // Человек ставит ♥ подряд — отправляем вместе. Прослушанное — раз в минуту, а очищенное — сразу
        val edits = lists.map { it.drop(1) } + logs.map { log -> log.drop(1).filter { it.isEmpty() } }
        launch { merge(*edits.toTypedArray()).debounce(1_000).collect { send() } }
        launch { merge(*logs.map { it.drop(1) }.toTypedArray()).conflate().collect { delay(60_000); send() } }
        launch { isOnline.drop(1).collect { if (it) syncSoon(1_000) } }
        launch { combine(seen, isNear, isOnline) { have, near, online -> have.takeIf { near && online } }.distinctUntilChanged().collectLatest { if (it != null) listen(it) } }
        while (true) {
            delay(60_000)
            if (isOnline.value && (isNear.value || isPlaying()) && isOlder(5 * 60_000) && state.value.problem == null) syncSoon()
        }
    }

    /** Приложение открыли: свежее с других устройств нужно сразу, но не при каждом возвращении с соседнего экрана */
    fun opened() { if (isOlder(30_000)) syncSoon() }

    /** Давно ли всё совпадало. Часы у магнитол сбиваются: время из будущего — тоже «давно» */
    private fun isOlder(limit: Long) = Core.now() - state.value.at !in 0..limit

    /** Отправить новое, если оно есть. Приложение закрывают — тоже сюда: ждать следующего раза нельзя */
    fun send(): Job = scope.launch { ready(); if (isIn && !changes().isEmpty) sync() }

    /** Проверкам: сверяться только по просьбе */
    internal var isAutomatic = true

    /** Сверится не позже этого срока: то, что назначено раньше, остаётся в силе */
    @Synchronized fun syncSoon(delayMs: Long = 0) {
        if (!isIn || !isAutomatic) return
        val at = System.nanoTime() / 1_000_000 + delayMs
        if (planned?.isActive == true && plannedAt <= at) return
        planned?.cancel()
        plannedAt = at
        // Отменяется только ожидание, а не начатая сверка
        planned = scope.launch { delay(delayMs); scope.launch { sync() } }
    }

    /**
     * «Есть новое?» — сервер отвечает, когда оно появится, или через полминуты. Сменилась метка — сверились сами или пришло
     * чужое, — и вопрос задаётся заново уже с ней
     */
    private suspend fun listen(have: String) {
        var misses = 0
        while (true) {
            delay(300)
            // Сверка идёт — дождёмся. Не удалась — она повторит себя сама
            states.first { !it.isBusy && it.problem == null }
            val started = System.nanoTime()
            if (ask("news", buildJsonObject { put("have", have) }, isIn = true, timeoutMs = 45_000).json["isNew"].bool == false) {
                misses = 0
                states.update { it.copy(at = Core.now()) }
                // Ответил раньше срока — всё равно не частим
                delay(20_000 - (System.nanoTime() - started) / 1_000_000)
            } else {
                // Новое есть — или вместо ответа ошибка: тогда просто сверяемся, но всё реже. Метка сменится — и мы начнём сначала
                scope.launch { sync() }.join()
                delay(15_000L shl misses.coerceAtMost(4))
                misses += 1
            }
        }
    }

    internal fun changesForTests() = changes()

    private fun changes(): Changes = memory.let { Changes.between(it.shown, show(Library.contents, it.shown), it.lost, it.isBehind) }

    /** Когда поставили ♥: о чём сервер уже знает — как у него, новое — как запомнил телефон */
    private fun dates(known: Shown): Map<String, Long> = Library.likedAt + known.favorites.mapValues { it.value.at ?: 0 }

    /** true — всё совпало */
    suspend fun sync(): Boolean = withContext(Dispatchers.Default) {
        ready()
        lock.withLock {
            if (!isIn) return@withLock false
            states.update { it.copy(isBusy = true) }
            val problem = try { exchange() } finally { states.update { it.copy(isBusy = false) } }
            if (!isIn) return@withLock false
            failures = if (problem == null) 0 else failures + 1
            states.update { it.copy(problem = problem) }
            if (problem != null) {
                Core.log("Аккаунт: сверка не вышла — $problem")
                // Сами повторяем всё реже: пять секунд, двадцать, минута, две, четыре… Человек может нажать кнопку в любой момент
                syncSoon(when (failures) { 1 -> 5_000L; 2 -> 20_000L; else -> 60_000L shl (failures - 3).coerceAtMost(4) })
            }
            problem == null
        }
    }

    private suspend fun exchange(): String? {
        var wantsAll = false
        repeat(6) {
            val was = Library.contents
            val known = memory
            val chosen = chosen()
            val shown = show(was, known.shown)
            val answer = ask("sync", buildJsonObject {
                put("have", known.have)
                put("now", Core.now())
                put("wantsAll", wantsAll || known.lost.isNotEmpty() || known.isBehind)
                put("changes", json.encodeToJsonElement(Changes.serializer(), Changes.between(known.shown, shown, known.lost, known.isBehind)))
            }, isIn = true)
            when (answer.code) {
                SIGNED_OUT -> { forget(keeps = true); states.value = State(problem = answer.problem); return null }
                // На сервере медиатеки больше нет — отправляем свою целиком
                "start_over" -> { keep(Memory(devices = known.devices, songs = known.songs)); return@repeat }
            }
            if (!answer.isOk) return answer.problem
            val etag = answer.json["etag"].str ?: return "Сервер ответил непонятно. Попробуйте позже"
            val devices = runCatching { json.decodeFromJsonElement<List<SharedDevice>>(answer.json["devices"] ?: JsonNull) }.getOrDefault(known.devices)
            answer.json["login"].str?.let { login -> Core.prefs.put(LOGIN, login); states.update { it.copy(login = login) } }
            val source = answer.json["library"]
            if (source == null) {
                keep(known.copy(have = etag, shown = shown, devices = devices, at = Core.now()))
                return null
            }
            val library = runCatching { json.decodeFromJsonElement<SharedLibrary>(source) }.getOrElse {
                Core.log("Аккаунт: медиатека не прочиталась — $it")
                return "Сервер ответил непонятно. Обновите приложение"
            }
            val arrived = Arrival(library, was, shown)
            val busy = Library.replace(was, arrived.contents)
            choose(library.extras, chosen)
            keep(Memory(
                // Пока шёл запрос, человек что-то поменял: это уйдёт следующим кругом, и всё придёт ещё раз
                have = if (busy.isEmpty()) etag else known.have,
                shown = arrived.shown(busy), devices = devices, songs = library.songs,
                albumSongs = library.albums.mapNotNull { album -> album.songs?.let { album.id to it } }.toMap(),
                lost = known.lost intersect busy,
                at = if (busy.isEmpty()) Core.now() else known.at,
                knows = if (library.stations == null) 0 else KNOWS,
            ))
            if (busy.isEmpty()) return null
            wantsAll = true
        }
        return "Списки всё время меняются. Попробуйте ещё раз"
    }

    // MARK: Настройки

    /** Настройки, которые человек делает для себя, а не для устройства: название у сервера → название здесь */
    private val settings = mapOf("filter.explicit" to ContentFilter.EXPLICIT, "filter.dark" to ContentFilter.DARK)

    /** Только то, что человек выбрал сам */
    private fun chosen(): Map<String, String> = settings.mapNotNull { (shared, own) -> Core.prefs.get(own)?.let { shared to it } }.toMap()

    /** `before` — какими настройки были до запроса: переключили за это время — остаётся здешняя, она уйдёт следующей сверкой */
    private fun choose(extras: Map<String, String>, before: Map<String, String>) {
        for ((shared, own) in settings) extras[shared]?.let { if (Core.prefs.get(own) == before[shared]) Core.prefs.put(own, it) }
    }

    // MARK: Своё → общее

    private fun show(own: Library.Contents, known: Shown): Shown = show(own, dates(known)).copy(extras = known.extras + chosen())

    internal fun show(own: Library.Contents, dates: Map<String, Long>): Shown {
        val ages = ages(own.favorites, dates, Core.now())
        return Shown(
            favorites = own.favorites.keyed({ it.id }) { SharedSong.of(it, ages[it.id]) },
            dislikes = own.dislikes.keyed({ it.song.id }) { SharedSong.of(it.song, it.at) },
            songs = downloads().keyed({ it.first.id }) { (song, at) -> SharedSong.of(song, at) },
            follows = own.follows.keyed({ "${it.kind}:${it.id}:${Names.artistKey(it.title)}" }) { SharedItem.of(it) },
            albums = own.albums.keyed({ it.id }) { SharedItem.of(it) },
            notes = own.notes.keyed({ it.text }) { SharedNote.of(it) },
            history = own.history.keyed({ it.song.id }) { SharedSong.of(it.song, it.at, it.count) },
            playlists = own.playlists.keyed({ it.id }) { SharedPlaylist(it.id, it.name, it.createdAt, it.songs.map(SharedSong::of)) },
            stations = own.stations.mapNotNull(SharedStation::of).distinctBy { it.id },
            heard = own.heard.keyed({ "${it.at} ${it.station} ${it.text}" }) { it },
        )
    }

    private fun <T, R> List<T>.keyed(key: (T) -> String, value: (T) -> R): Map<String, R> {
        val result = LinkedHashMap<String, R>(size * 2)
        for (item in this) key(item).let { if (it !in result) result[it] = value(item) }
        return result
    }

    /** Когда поставили ♥. У песен из прежних версий даты нет, но порядок известен: свежие — первыми */
    internal fun ages(songs: List<Song>, dates: Map<String, Long>, now: Long): Map<String, Long> {
        val result = HashMap<String, Long>(songs.size * 2)
        var limit = maxOf(now, dates.values.maxOrNull() ?: 0)
        for (song in songs) {
            limit = minOf(dates[song.id]?.takeIf { it > 0 } ?: (limit - 1), limit)
            result[song.id] = limit
        }
        return result
    }

    // MARK: Общее → своё

    /** Пришедшая медиатека глазами этого устройства. Свои песни остаются собой: у них есть альбом, жанр и найденный звук */
    private class Arrival(private val library: SharedLibrary, private val was: Library.Contents, private val sent: Shown) {
        private val book = HashMap<String, Song>()

        init {
            for (song in was.favorites + was.playlists.flatMap { it.songs } + was.history.map { it.song } + downloads().map { it.first }) {
                book.putIfAbsent(song.id, song)
                (song.videoId ?: SoundFinder.known(song)?.videoId)?.let { book.putIfAbsent(Song.YT + it, song) }
            }
        }

        private val favorites = place(library.favorites, was.favorites)
        private val dislikes = place(library.dislikes, was.dislikes.map { it.song })
        private val history = place(library.history, was.history.map { it.song })

        val contents: Library.Contents = Library.Contents(
            favorites = favorites.map { it.second },
            dislikes = was.dislikes.associateBy { it.song.id }.let { old ->
                dislikes.map { (shared, song) -> Mark(song, shared.at ?: 0, old[song.id]?.wasFavorite ?: false) }.asReversed()
            },
            playlists = was.playlists.associateBy { it.id }.let { old ->
                library.playlists.map { Playlist(it.id, it.name, place(it.songs, old[it.id]?.songs.orEmpty()).map { (_, song) -> song }, it.at) }
            },
            follows = items(library.follows, was.follows),
            albums = items(library.albums, was.albums),
            notes = library.notes.map { it.open() }.asReversed(),
            history = recent(),
            stations = library.stations?.let { all -> all.map { it.open() } + was.stations.filter { SharedStation.of(it) == null } } ?: was.stations,
            heard = if (library.stations == null) was.heard else library.heard,
        )

        /** На сервере — только последние 300 песен истории, на телефоне помним больше */
        private fun recent(): List<Played> {
            val shared = history.map { (shared, song) -> Played(song, shared.count ?: 1, shared.at ?: 0) }
            if (shared.size < 300) return shared
            val ids = shared.map { it.song.id }.toSet()
            return (shared + was.history.filter { it.song.id !in ids && it.at < shared.last().at }).take(500)
        }

        /** Сначала — точные совпадения, потом — по названию: своя песня не должна достаться чужой строке */
        private fun place(shared: List<SharedSong>, own: List<Song>): List<Pair<SharedSong, Song>> {
            val free = LinkedHashMap<String, Song>()
            for (song in own) free[song.id] = song
            val videos = HashMap<String, Song>()
            for (song in own) SoundFinder.known(song)?.let { videos.putIfAbsent(it.videoId, song) }
            val found = arrayOfNulls<Song>(shared.size)
            for ((index, one) in shared.withIndex()) {
                val song = one.apple?.let(free::get) ?: one.video?.let { free[Song.YT + it] ?: videos[it]?.takeIf { song -> song.id in free } } ?: continue
                found[index] = free.remove(song.id)
            }
            val names = HashMap<String, Song>()
            for (song in free.values) SongSet.identity(song)?.let { names.putIfAbsent(it, song) }
            return shared.mapIndexed { index, one ->
                val opened by lazy { one.open() }
                val song = found[index] ?: free.remove(opened.id) ?: SongSet.identity(opened)?.let(names::remove)?.let { free.remove(it.id) }
                    ?: book[opened.id] ?: one.video?.let { book[Song.YT + it] } ?: opened
                // Звук уже нашли на другом устройстве — здесь его можно не искать
                if (one.video != null) SoundFinder.suggest(song, one.video, one.seconds ?: song.seconds)
                one to song
            }.distinctBy { it.second.id }
        }

        private fun items(shared: List<SharedItem>, own: List<Item>): List<Item> {
            val known = own.associateBy { SharedItem.of(it).run { "$kind:$id" } }
            val named = own.associateBy { "${it.kind}:${Names.artistKey(it.title)}|${Names.artistKey(it.artist)}" }
            return shared.mapNotNull { one ->
                val opened = one.open() ?: return@mapNotNull null
                known["${one.kind}:${one.id}"] ?: named["${opened.kind}:${Names.artistKey(opened.title)}|${Names.artistKey(opened.artist)}"] ?: opened
            }.distinctBy { SharedItem.of(it).run { "$kind:$id" } }
        }

        /** Что запомнить как показанное: в занятых разделах — то, что отправили, в остальных — то, что встало */
        fun shown(busy: Set<Part>): Shown {
            val now = show(contents, favorites.associate { (shared, song) -> song.id to (shared.at ?: 0) })
            fun <T> kept(part: Part, list: (Shown) -> T): T = list(if (part in busy) sent else now)
            return Shown(
                kept(Part.Favorites) { it.favorites }, kept(Part.Dislikes) { it.dislikes }, sent.songs, kept(Part.Follows) { it.follows },
                kept(Part.Albums) { it.albums }, kept(Part.Notes) { it.notes }, kept(Part.History) { it.history }, kept(Part.Playlists) { it.playlists },
                // Прежнему серверу станции не показаны: дойдут, когда он обновится
                if (library.stations == null) emptyList() else kept(Part.Stations) { it.stations },
                if (library.stations == null) emptyMap() else kept(Part.Heard) { it.heard },
                library.extras,
            )
        }
    }

    // MARK: Другие устройства

    private fun keep(next: Memory) {
        memory = next
        if (isIn || next.at > 0) Core.files.write(FILE, json.encodeToString(Memory.serializer(), next)) else Core.files.delete(FILE)
        show()
        seen.value = next.have.takeIf { isIn }
    }

    private fun show() {
        val memory = memory
        val elsewhere = memory.devices.filter { !it.isThis }.mapNotNull { device ->
            val songs = memory.songs[device.id]?.map { it.open() }?.distinctBy { it.id }.orEmpty()
            if (songs.isEmpty()) null else Elsewhere(device, songs)
        }
        val orders = memory.shown.extras.filterKeys { it.startsWith(ORDER) }.map { (key, ids) -> key.removePrefix(ORDER) to parseJson(ids).list.mapNotNull { it.str }.distinct() }.toMap()
        states.update { it.copy(devices = memory.devices, elsewhere = elsewhere, at = memory.at, orders = orders) }
    }

    private const val ORDER = "order."

    /** Песни альбома или плейлиста, который сохранили на другом устройстве, а здесь его не открыть */
    fun songs(item: Item): List<Song>? = memory.albumSongs[item.id]?.map { it.open() }

    // MARK: Запросы

    private const val SIGNED_OUT = "signed_out"

    private class Answer(val status: Int, val json: JsonElement?) {
        val isOk get() = status in 200..299 && json is JsonObject
        val code: String? get() = json["error"].str
        val problem: String get() = json["message"].str ?: when {
            Core.isClockWrong -> "На устройстве неверная дата: с ней сервер не открывается. Поставьте правильные дату и время"
            status == 0 -> "Нет связи с сервером. Проверьте интернет"
            status == 429 -> "Слишком часто. Подождите минуту"
            else -> "Сервер сейчас не отвечает. Попробуйте позже"
        }
    }

    private fun device(): JsonElement = me().let { me -> buildJsonObject { put("name", me.name); put("kind", me.kind); put("key", me.key) } }

    private suspend fun ask(request: String, body: JsonObject = JsonObject(emptyMap()), isIn: Boolean = false, timeoutMs: Long = 30_000): Answer {
        val headers = if (isIn) mapOf("Authorization" to "Bearer ${token ?: ""}") else emptyMap()
        val answer = Http.post("$server/api/v1/$request", JsonObject(body.filterValues { it !is JsonPrimitive || it != JsonNull }).toString(), headers, timeoutMs)
        return Answer(answer.status, answer.json)
    }
}
