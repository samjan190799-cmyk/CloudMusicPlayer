package com.samvel.cloudmusicplayer.core

import com.sun.net.httpserver.HttpServer
import java.net.InetAddress
import java.net.InetSocketAddress
import kotlin.random.Random
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.AfterClass
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.BeforeClass
import org.junit.Test

/**
 * Вход и общая медиатека — с настоящим сервером из папки `server`, запущенным рядом. Приложение в проверке одно,
 * поэтому телефоны включаются по очереди: у каждого свои файлы и настройки
 */
class AccountTest {
    companion object {
        private var server: LocalServer? = null
        private val log = StringBuffer()

        @BeforeClass @JvmStatic fun start() {
            server = LocalServer.start()
            assumeTrue(server != null)
            Account.server = server!!.address
            Account.isAutomatic = false
            Core.logger = { log.append(it).append('\n') }
        }

        @AfterClass @JvmStatic fun stop() {
            server?.stop()
            Core.logger = { println(it) }
            Core.files = MemoryFiles()
            Core.prefs = MemoryPrefs()
        }
    }

    /** Пока телефон меняют, отложенные записи списков никуда не попадают */
    private object Disk : Files {
        @Volatile var current = MemoryFiles()
        @Volatile var isFrozen = false
        override fun read(name: String, cache: Boolean) = current.read(name, cache)
        override fun write(name: String, text: String, cache: Boolean) { if (!isFrozen) current.write(name, text, cache) }
        override fun delete(name: String, cache: Boolean) { if (!isFrozen) current.delete(name, cache) }
    }

    private var held: Phone? = null
    private val login = "проверка ${Random.nextInt(1_000_000_000)}"
    private val password = "очень тайный пароль"

    private inner class Phone(val name: String, val kind: String = "phone") {
        val files = MemoryFiles()
        val prefs = MemoryPrefs()
        var downloaded: List<Pair<Song, Long>> = emptyList()

        fun save() { Library.writeAll(); SoundFinder.write() }

        /** Включить телефон: приложение открывается заново с его файлами */
        fun open() {
            Disk.isFrozen = true
            Core.files = Disk
            Disk.current = files
            Core.prefs = prefs
            (with(Library) { listOf(favorites, dislikes, playlists, follows, albums, notes, history) } + LiveRadio.favorites + LiveRadio.played).forEach { list ->
                @Suppress("UNCHECKED_CAST") (list as Library.Saved<Any>).update { emptyList() }
            }
            Library.load()
            SoundFinder.load()
            Account.me = { Account.Me(name, kind, "ключ $name") }
            Account.downloads = { downloaded }
            Disk.isFrozen = false
            Account.load()
            runBlocking { Account.ready() }
            held = this
        }

        operator fun <T> invoke(work: suspend () -> T): T {
            if (held !== this) { held?.save(); open() }
            return runBlocking { work() }
        }

        fun sync() = this { assertTrue(Account.state.value.problem ?: "сверка не вышла", Account.sync()) }
        fun signIn() = this { assertNull(Account.signIn(login, password)); assertTrue(Account.sync()) }
    }

    private val apple = Song("1450695739", "bad guy", "Billie Eilish", "WHEN WE ALL FALL ASLEEP", 194, "https://is1-ssl.mzstatic.com/a/100x100bb.jpg", true)
    private val deezer = Song("dz:77", "Кукушка", "Кино", seconds = 398, cover = "https://cdn-images.dzcdn.net/a/250x250.jpg")
    private val video = Song.youTube("dQw4w9WgXcQ", "Never Gonna Give You Up", "Rick Astley", 213)
    private fun song(n: Int) = Song("${5000 + n}", "Песня $n", "Zivert", seconds = 180 + n)
    private fun names(songs: List<Song>) = songs.map { it.title }
    private fun station(n: Int) = LiveStation("станция-$n", "Радио $n", "http://radio$n.example.com/live", if (n % 2 == 0) "https://radio$n.example.com/logo.png" else null, "Armenia", "AM", "AAC", 128, n % 3 == 0)
    private fun stars() = LiveRadio.favorites.value.map { it.name }

    /** Второе устройство, которое говорит с сервером само: iPhone, пока приложение в проверке — телефон */
    private inner class Direct {
        val token = server!!.ask("signin", """{"login":"$login","password":"$password","device":{"name":"iPhone","kind":"iphone","key":"сам"}}""")["token"].str!!
        var have = ""
        fun sync(changes: String = "{}"): JsonElement? {
            val answer = server!!.ask("sync", """{"have":${JsonPrimitive(have)},"now":${System.currentTimeMillis()},"wantsAll":true,"changes":$changes}""", token)
            have = answer["etag"].str!!
            return answer["library"]
        }
    }

    @Before fun clean() {
        held = null
        log.setLength(0)
        Http.gate = null
    }

    /** Телефон с аккаунтом и второй, который вошёл в тот же */
    private fun two(fill: suspend () -> Unit = {}): kotlin.Pair<Phone, Phone> {
        val first = Phone("Телефон")
        first { fill(); assertNull(Account.signUp(login, password)) }
        first.sync()
        return first to Phone("Магнитола", "car").apply { signIn() }
    }

    @Test fun `вход, ошибки и выход`() {
        val phone = Phone("Телефон")
        phone {
            assertEquals("Пароль — не короче 8 символов", Account.signUp(login, "123"))
            assertEquals("Логин или пароль не подходят", Account.signIn(login, password))
            assertFalse(Account.isIn)
            Library.addFavorites(listOf(apple))
            assertNull(Account.signUp(login, password))
            assertTrue(Account.isIn)
            assertEquals("Такой логин уже занят. Если он ваш — нажмите «Войти»", Account.signUp(login.uppercase(), password))
        }
        phone.sync()
        val other = Phone("Планшет", "tablet")
        other.signIn()
        other {
            assertEquals(login, Account.state.value.login)
            assertEquals(setOf("Телефон" to "phone", "Планшет" to "tablet"), Account.state.value.devices.map { it.name to it.kind }.toSet())
            assertEquals("Планшет", Account.state.value.devices.single { it.isThis }.name)
            assertNull(Account.rename(Account.state.value.devices.single { it.isThis }, "Кухня"))
            assertEquals(listOf("bad guy"), names(Library.favorites.value))
            assertNull(Account.signOut(keeps = true))
            assertFalse(Account.isIn)
            assertEquals(1, Library.favorites.value.size)
            assertNull(files().read("Shared.json"))
        }
        other.signIn()
        other { assertNull(Account.signOut(keeps = false)); assertEquals(0, Library.favorites.value.size) }
        // Ушёл с одного телефона — на другом всё на месте
        phone.sync()
        phone {
            assertEquals(listOf("bad guy"), names(Library.favorites.value))
            assertEquals(listOf("Телефон"), Account.state.value.devices.map { it.name })
        }
    }

    private fun files() = held!!.files

    @Test fun `пароль, отключение устройства и удаление аккаунта`() {
        val (phone, car) = two { Library.addFavorites(listOf(apple)) }
        phone.sync()
        phone {
            assertNull(Account.changePassword("совсем другой пароль"))
            assertEquals("Такой пароль подберут первым. Придумайте другой", Account.changePassword("11111111"))
            assertNull(Account.remove(Account.state.value.devices.single { it.name == "Магнитола" }))
        }
        car {
            assertFalse(Account.sync())
            assertFalse(Account.isIn)
            assertEquals("Это устройство отключено от аккаунта. Войдите снова", Account.state.value.problem)
            assertEquals("песни остаются", 1, Library.favorites.value.size)
            assertEquals("Логин или пароль не подходят", Account.signIn(login, password))
            assertNull(Account.signIn(login, "совсем другой пароль"))
            assertNull(Account.delete(keeps = true))
            assertFalse(Account.isIn)
        }
        phone { assertFalse(Account.sync()); assertFalse(Account.isIn); assertEquals(1, Library.favorites.value.size) }
        // Ни пароля, ни ключа входа в журнале быть не должно
        assertFalse(password in log || "Bearer" in log || "совсем другой" in log)
    }

    @Test fun `избранное одинаково на всех устройствах`() {
        val (phone, car) = two { Library.addFavorites(listOf(video)); Library.addFavorites(listOf(deezer)); Library.addFavorites(listOf(apple)) }
        car {
            val songs = Library.favorites.value
            assertEquals(listOf("bad guy", "Кукушка", "Never Gonna Give You Up"), names(songs))
            assertEquals("у песен каталога номера общие", apple, songs[0])
            assertEquals("yt:dQw4w9WgXcQ", songs[2].id)
            assertEquals(video.cover, songs[2].cover)
            // Без номера песня узнаётся по названию
            assertTrue(songs[1].id.startsWith(Song.NAMED) && songs[1].seconds == 398 && songs[1].cover == deezer.cover)
            Library.removeFavorite(songs[1])
            Library.addFavorites(listOf(song(1)))
        }
        car.sync()
        phone { Library.addFavorites(listOf(song(2))) }
        phone.sync()
        val expected = listOf("Песня 2", "Песня 1", "bad guy", "Never Gonna Give You Up")
        phone { assertEquals(expected, names(Library.favorites.value)) }
        car.sync()
        car { assertEquals(expected, names(Library.favorites.value)) }
        // Больше ничего не менялось — и отправлять нечего
        car { assertTrue(Account.sync()); assertTrue(Account.changesForTests().isEmpty) }
        // Перезапуск ничего не меняет
        car.save(); car.open()
        car { assertTrue(Account.changesForTests().isEmpty); assertEquals(expected, names(Library.favorites.value)) }
    }

    @Test fun `найденный звук переходит на другие устройства`() {
        val (phone, car) = two { Library.addFavorites(listOf(deezer, apple)) }
        phone { SoundFinder.remember(Library.favorites.value.single { it.title == "bad guy" }, "DyDfgMOUjCI", 195) }
        phone.sync()
        car.sync()
        car {
            val song = Library.favorites.value.single { it.title == "bad guy" }
            assertEquals("DyDfgMOUjCI", SoundFinder.known(song)?.videoId)
            // Здесь он не сыграл: берём другой, и прежний с сервера не возвращается
            SoundFinder.forget(song, "DyDfgMOUjCI")
            assertNull(SoundFinder.known(song))
        }
        phone { Library.addFavorites(listOf(song(3))) }
        phone.sync()
        car.sync()
        car {
            assertNull(SoundFinder.known(Library.favorites.value.single { it.title == "bad guy" }))
            assertEquals(3, Library.favorites.value.size)
        }
    }

    @Test fun `плейлисты меняют с двух сторон`() {
        val (phone, car) = two { Library.createPlaylist("В дорогу", (1..4).map(::song)) }
        phone { Library.playlists.value[0].let { list -> Library.addToPlaylist(list.id, listOf(song(5))); Library.removeFromPlaylist(list.id, song(1)) } }
        car {
            val list = Library.playlists.value.single()
            assertEquals("В дорогу", list.name)
            Library.moveInPlaylist(list.id, 3, 0)
            Library.renamePlaylist(list.id, "Дальняя дорога")
            Library.createPlaylist("Ночь", listOf(video, deezer))
        }
        phone.sync(); car.sync(); phone.sync()
        val expected = listOf("Ночь" to listOf("Never Gonna Give You Up", "Кукушка"), "Дальняя дорога" to listOf("Песня 4", "Песня 5", "Песня 2", "Песня 3"))
        for (one in listOf(phone, car)) one { assertEquals(expected, Library.playlists.value.map { it.name to names(it.songs) }) }
        // Опустошили — не значит удалили; удалили — исчез везде
        car { val list = Library.playlists.value[1]; list.songs.forEach { Library.removeFromPlaylist(list.id, it) }; Library.deletePlaylist(Library.playlists.value[0].id) }
        car.sync(); phone.sync()
        phone { assertEquals(listOf("Дальняя дорога" to emptyList<String>()), Library.playlists.value.map { it.name to names(it.songs) }) }
    }

    @Test fun `отметки, подписки, альбомы, память и история`() {
        val artist = Item(Item.Kind.Artist, "42", "Кино", artist = "Кино", artistId = "42")
        val nobody = Item(Item.Kind.Artist, "", "Молчат Дома", artist = "Молчат Дома")
        val album = Item(Item.Kind.Album, "1450695723", "WHEN WE ALL FALL ASLEEP", "Billie Eilish", apple.cover, "Billie Eilish", year = 2019, count = 14)
        val list = Item(Item.Kind.Playlist, "VLPL123", "Рок", "YouTube", count = 30)
        val (phone, car) = two {
            Library.toggleFollow(artist); Library.toggleFollow(nobody); Library.toggleAlbum(album); Library.toggleAlbum(list)
            Library.remember(Note("Любит Кино", "Кино", null, Note.Opinion.Love)); Library.dislike(song(7)); Thread.sleep(2); Library.dislike(song(8))
            repeat(3) { Library.played(apple); Thread.sleep(2) }
            Library.played(video)
        }
        car {
            assertEquals(listOf("Молчат Дома", "Кино"), Library.follows.value.map { it.title })
            assertEquals("", Library.follows.value[0].id)
            assertEquals(artist, Library.follows.value[1])
            assertEquals(listOf("Рок", album.title), Library.albums.value.map { it.title })
            assertEquals(listOf(album.year, album.count, album.artist, album.cover), Library.albums.value[1].let { listOf(it.year, it.count, it.artist, it.cover) })
            assertEquals(listOf("Песня 7", "Песня 8"), Library.dislikes.value.map { it.song.title })
            assertTrue(Library.isDisliked(song(7)) && "Кино" in Library.artists(Note.Opinion.Love))
            assertEquals(listOf("Never Gonna Give You Up" to 1, "bad guy" to 3), Library.history.value.map { it.song.title to it.count })
            Library.played(apple)
            Library.addFavorites(listOf(song(7)))
            Library.toggleFollow(nobody); Library.toggleAlbum(list); Library.forget(Library.notes.value)
        }
        phone { Library.played(apple) }
        car.sync(); phone.sync(); car.sync()
        for (one in listOf(phone, car)) one {
            assertEquals(listOf("Кино"), Library.follows.value.map { it.title })
            assertEquals(1 to 0, Library.albums.value.size to Library.notes.value.size)
            assertEquals(listOf("Песня 8"), Library.dislikes.value.map { it.song.title })
            assertTrue(Library.isFavorite(song(7)))
            assertEquals(mapOf("bad guy" to 5, "Never Gonna Give You Up" to 1), Library.history.value.associate { it.song.title to it.count })
        }
        phone { Library.history.update { emptyList() } }
        phone.sync(); car.sync()
        car { assertEquals(0, Library.history.value.size) }
    }

    @Test fun `любимые станции и «Что играло» — одни и те же на всех устройствах`() {
        val (phone, car) = two { (1..3).forEach { LiveRadio.toggleFavorite(station(it)) }; LiveRadio.note("Кино — Кукушка", "Радио 1") }
        car {
            assertEquals("со всеми подробностями и в том же порядке", listOf(station(3), station(2), station(1)), LiveRadio.favorites.value)
            assertEquals(listOf("Кино — Кукушка" to "Радио 1"), LiveRadio.played.value.map { it.text to it.station })
            // Одну убрали, остальные переставили — а на телефоне тем временем добавили новую
            LiveRadio.toggleFavorite(station(3))
            LiveRadio.favorites.update { it.asReversed() }
            LiveRadio.note("Zivert — ЯТЛ", "Радио 2")
        }
        phone { LiveRadio.toggleFavorite(station(4)) }
        phone.sync(); car.sync(); phone.sync()
        for (one in listOf(phone, car)) one {
            assertEquals(listOf("Радио 4", "Радио 1", "Радио 2"), stars())
            assertEquals(listOf("Zivert — ЯТЛ", "Кино — Кукушка"), LiveRadio.played.value.map { it.text })
            assertTrue(Account.changesForTests().isEmpty)
        }
        // Перезапуск ничего не меняет
        car.save(); car.open()
        car { assertTrue(Account.changesForTests().isEmpty) }
        // Файл станций пропал — вернутся с сервера, а не исчезнут везде
        car.save()
        held = null
        car.files.delete("LiveRadioFavorites.json")
        car.open()
        car { assertEquals(emptyList<String>(), stars()); LiveRadio.toggleFavorite(station(5)) }
        car.sync(); phone.sync()
        for (one in listOf(phone, car)) one { assertEquals(setOf("Радио 5", "Радио 4", "Радио 1", "Радио 2"), stars().toSet()) }
        // Убрали все — их нет нигде
        phone { LiveRadio.favorites.value.forEach(LiveRadio::toggleFavorite); LiveRadio.played.update { emptyList() } }
        phone.sync(); car.sync()
        car { assertEquals(0 to 0, LiveRadio.favorites.value.size to LiveRadio.played.value.size) }
    }

    @Test fun `станция, которую сервер не примет, остаётся на своём устройстве`() {
        val (phone, car) = two { LiveRadio.favorites.update { listOf(LiveStation("odd", "Без адреса", "mms://radio.example/9"), station(1)) } }
        phone.sync()
        phone { assertEquals(listOf("Радио 1", "Без адреса"), stars()); assertTrue(Account.changesForTests().isEmpty) }
        car { assertEquals(listOf("Радио 1"), stars()) }
    }

    /** Память о сверке — такой, какой её записала версия без станций */
    private fun Phone.downgrade() {
        save()
        held = null
        val memory = parseJson(files.read("Shared.json")!!)!!.jsonObject
        val shown = JsonObject(memory["shown"]!!.jsonObject - setOf("stations", "heard", "extras"))
        files.write("Shared.json", JsonObject(memory - "knows" + ("shown" to shown)).toString())
        open()
    }

    @Test fun `приложение обновили — станции с обоих устройств складываются сами`() {
        val (phone, car) = two { Library.addFavorites(listOf(apple)) }
        // Прежние версии станций не отправляли, и сервер о них не слышал
        phone { LiveRadio.toggleFavorite(station(1)) }
        car { LiveRadio.toggleFavorite(station(2)) }
        phone.downgrade(); car.downgrade()
        phone.sync(); car.sync(); phone.sync()
        for (one in listOf(phone, car)) one { assertEquals(setOf("Радио 1", "Радио 2"), stars().toSet()); assertEquals(1, Library.favorites.value.size) }
        // Нового на сервере нет, а обновлённое приложение станций ещё не видело: их нужно спросить самому
        car { LiveRadio.favorites.update { emptyList() } }
        car.downgrade()
        car.sync()
        car { assertEquals(2, LiveRadio.favorites.value.size); assertTrue(Account.changesForTests().isEmpty) }
    }

    @Test fun `прежний сервер о станциях не знает — здешние остаются, а дойдут, когда он обновится`() {
        val (phone, car) = two { LiveRadio.toggleFavorite(station(1)) }
        val address = Account.server
        val old = HttpServer.create(InetSocketAddress(InetAddress.getLoopbackAddress(), 0), 0)
        old.createContext("/") { exchange ->
            val body = parseJson(exchange.requestBody.reader().readText())!!.jsonObject
            val changes = body["changes"]?.let { JsonObject(it.jsonObject - setOf("stations", "heard", "extras")) }
            val token = exchange.requestHeaders.getFirst("Authorization").removePrefix("Bearer ")
            val answer = server!!.ask(exchange.requestURI.path.substringAfter("/v1/"), JsonObject(if (changes == null) body else body + ("changes" to changes)).toString(), token)!!.jsonObject
            val library = answer["library"]?.let { JsonObject(it.jsonObject - setOf("stations", "heard", "extras")) }
            val bytes = JsonObject(if (library == null) answer else answer + ("library" to library)).toString().toByteArray()
            exchange.sendResponseHeaders(200, bytes.size.toLong())
            exchange.responseBody.use { it.write(bytes) }
        }
        old.start()
        try {
            Account.server = "http://127.0.0.1:${old.address.port}"
            phone { Library.addFavorites(listOf(apple)); LiveRadio.toggleFavorite(station(2)) }
            phone.sync(); phone.sync()
            phone { assertEquals(listOf("Радио 2", "Радио 1"), stars()) }
        } finally { Account.server = address; old.stop(0) }
        phone.sync(); car.sync()
        for (one in listOf(phone, car)) one { assertEquals(listOf("Радио 2", "Радио 1"), stars()); assertEquals(1, Library.favorites.value.size) }
    }

    @Test fun `фильтры песен и порядок жанров — тоже общие`() {
        val (phone, car) = two { Core.prefs.put(ContentFilter.DARK, "false") }
        car {
            assertFalse("приняла настройку телефона", ContentFilter.hidesDark)
            assertNull("не выбирали нигде — остаётся обычной", Core.prefs.get(ContentFilter.EXPLICIT))
            Core.prefs.put(ContentFilter.DARK, "true")
        }
        // Порядок жанров задают на iPhone. Об одном из здешних он ещё не слышал — тот встаёт на своё обычное место
        val iPhone = Direct()
        val order = RadioStations.genres.map { it.id }.reversed() - "rrurap"
        iPhone.sync("""{"extras":{"set":{"order.radio.genres":${JsonPrimitive(order.joinToString("\",\"", "[\"", "\"]"))},"note.dQw4w9WgXcQ":"наша песня"}}}""")
        car.sync(); phone.sync()
        for (one in listOf(phone, car)) one {
            assertTrue(ContentFilter.hidesDark)
            assertEquals(listOf(order[0], "rrurap") + order.drop(1), genres())
            assertTrue(Account.changesForTests().isEmpty)
        }
        phone.save(); phone.open()
        phone { assertEquals("после перезапуска", order[0], genres()[0]) }
        // Чего здесь не понимают, то цело
        phone { Core.prefs.put(ContentFilter.EXPLICIT, "false") }
        phone.sync()
        assertEquals(setOf("filter.dark", "filter.explicit", "order.radio.genres", "note.dQw4w9WgXcQ"), iPhone.sync()["extras"]!!.jsonObject.keys)
        // Вышли, убрав всё своё, — настройки снова обычные
        phone { assertNull(Account.signOut(keeps = false)); assertNull(Core.prefs.get(ContentFilter.EXPLICIT)); assertEquals(RadioStations.genres.map { it.id }, genres()) }
    }

    private fun genres() = Account.state.value.ordered("radio.genres", RadioStations.genres) { it.id }.map { it.id }

    @Test fun `сделанное на другом устройстве появляется само`() {
        val phone = Phone("Телефон")
        phone { assertNull(Account.signUp(login, password)) }
        phone.sync()
        val iPhone = Direct()
        iPhone.sync()
        val isNear = MutableStateFlow(true)
        fun star(n: Int) = """{"stations":{"now":[{"id":"станция-$n","name":"Радио $n","url":"https://radio$n.example.com/live"}]}}"""
        fun wait(limit: Long, isReady: () -> Boolean): Long? {
            val started = System.nanoTime()
            return runBlocking { withTimeoutOrNull(limit) { while (!isReady()) delay(20) } }?.let { (System.nanoTime() - started) / 1_000_000 }
        }
        phone {
            Account.isAutomatic = true
            val work = Account.follow(emptyFlow<Unit>(), MutableStateFlow(true), isNear) { false }
            try {
                delay(1_000)
                iPhone.sync(star(1))
                println("С iPhone сюда: ${wait(6_000) { "Радио 1" in stars() } ?: error("станция не пришла\n$log")} мс")
                // Здесь поставили ♥ — он уходит сам
                Library.addFavorites(listOf(apple))
                println("Отсюда на iPhone: ${wait(6_000) { iPhone.sync()["favorites"].list.size == 1 } ?: error("♥ не ушёл")} мс")
                // Ничего не происходит — сервер не дёргаем
                delay(500)
                var requests = 0
                Http.gate = { _, _ -> requests++; null }
                delay(5_000)
                Http.gate = null
                assertTrue("лишних запросов нет: $requests", requests == 0)
                // Приложение убрали с экрана — не спрашиваем, вернулись — новое уже ждёт
                isNear.value = false
                delay(200)
                iPhone.sync(star(2))
                assertNull(wait(3_000) { "Радио 2" in stars() })
                isNear.value = true
                println("Вернулись на экран: ${wait(4_000) { "Радио 2" in stars() } ?: error("станция не пришла")} мс")
                assertEquals(2, LiveRadio.favorites.value.size)
            } finally { work.cancel(); Account.isAutomatic = false }
        }
    }

    @Test fun `закрывают сразу после ♥ — он успевает уйти`() {
        val (phone, car) = two { Library.addFavorites(listOf(apple)) }
        phone { Library.addFavorites(listOf(video)); Account.send().join(); assertTrue(Account.changesForTests().isEmpty) }
        car.sync()
        car { assertEquals(2, Library.favorites.value.size) }
    }

    @Test fun `прослушивания не удваиваются, а очищенная история не возвращается`() {
        fun heard() = Library.history.value.map { it.song.title to it.count }
        val (phone, car) = two { repeat(3) { Library.played(video); Thread.sleep(2) }; Library.played(song(1)) }
        // Ту же песню включили из каталога Apple: строка одна, а номер у неё уже другой
        car { Library.played(Song("77", video.title, video.artist, seconds = 213)); assertEquals(listOf(video.title to 4, "Песня 1" to 1), heard()) }
        car.sync(); phone.sync(); car.sync()
        for (one in listOf(phone, car)) one { assertEquals(listOf(video.title to 4, "Песня 1" to 1), heard()) }
        // Очистили и тут же включили одну из прежних песен
        car { Library.history.update { emptyList() }; Thread.sleep(2); Library.played(song(1)) }
        car.sync(); phone.sync()
        for (one in listOf(phone, car)) one { assertEquals(listOf("Песня 1" to 1), heard()) }
        // Всё, что было в истории, включили ещё раз — это не очистка
        phone { Library.played(song(2)) }
        car { Library.played(song(1)) }
        phone.sync(); car.sync(); phone.sync()
        for (one in listOf(phone, car)) one { assertEquals(mapOf("Песня 1" to 2, "Песня 2" to 1), heard().toMap()) }
    }

    @Test fun `из ♥ и 👎 остаётся то, что поставили позже`() {
        val (phone, car) = two()
        // В машине нет интернета: ♥ поставили раньше, чем 👎 на телефоне, а отправили позже
        car { Library.addFavorites(listOf(song(1))) }
        Thread.sleep(5)
        phone { Library.dislike(song(1)); Library.dislike(song(2)) }
        phone.sync()
        Thread.sleep(5)
        car { Library.addFavorites(listOf(song(2))) }
        car.sync(); phone.sync()
        for (one in listOf(phone, car)) one {
            assertEquals(listOf("Песня 2"), names(Library.favorites.value))
            assertEquals(listOf("Песня 1"), Library.dislikes.value.map { it.song.title })
        }
    }

    @Test fun `скачанное видно на других устройствах`() {
        val (phone, car) = two()
        phone.downloaded = listOf(apple to 2000L, video to 1000L)
        phone.sync(); car.sync()
        car {
            val elsewhere = Account.state.value.elsewhere.single()
            assertEquals("Телефон" to listOf("bad guy", "Never Gonna Give You Up"), elsewhere.device.name to names(elsewhere.songs))
        }
        phone.downloaded = emptyList()
        phone { assertEquals(0, Account.state.value.elsewhere.size) }
        phone.sync(); car.sync()
        car { assertEquals(0, Account.state.value.elsewhere.size) }
    }

    @Test fun `пропавший файл не удаляет песни на других устройствах`() {
        val (phone, car) = two { Library.addFavorites((1..12).map(::song)); Library.createPlaylist("Любимое", listOf(video)) }
        for (damage in listOf("{ испорчен", null)) {
            car { }
            car.save()
            held = null
            if (damage == null) car.files.delete("Favorites.json") else car.files.write("Favorites.json", damage)
            car.open()
            car {
                assertEquals(0, Library.favorites.value.size)
                // Человек успел поставить ♥ до сверки, а плейлист удалил сам
                Library.addFavorites(listOf(song(if (damage == null) 20 else 21)))
            }
            // Связи ещё не было, а приложение открыли снова: файл уже есть, но в нём только новый ♥
            if (damage == null) { car.save(); held = null; car.open() }
            car.sync()
            car { assertEquals(if (damage == null) 14 else 13, Library.favorites.value.size) }
        }
        phone.sync()
        phone { assertEquals(14, Library.favorites.value.size); assertEquals(1, Library.playlists.value.size) }
        // А убранное самим человеком убирается, сколько бы песен ни было
        car { Library.favorites.value.forEach(Library::removeFavorite) }
        car.sync(); phone.sync()
        phone { assertEquals(0, Library.favorites.value.size) }
    }

    @Test fun `сервер потерял медиатеку — телефоны её восстанавливают`() {
        val (phone, car) = two { Library.addFavorites((1..5).map(::song)); Library.createPlaylist("Любимое", listOf(video)) }
        server!!.lose()
        phone { Library.addFavorites(listOf(apple)) }
        phone.sync(); car.sync()
        for (one in listOf(phone, car)) one { assertEquals(6 to 1, Library.favorites.value.size to Library.playlists.value.size) }
    }

    @Test fun `изменения во время сверки не теряются`() {
        val (phone, car) = two { Library.addFavorites((1..5).map(::song)); Library.createPlaylist("Любимое", listOf(video)) }
        phone { Library.removeFavorite(song(1)); Library.addToPlaylist(Library.playlists.value[0].id, listOf(song(9))) }
        phone.sync()
        var requests = 0
        car {
            Http.gate = { _, _ -> if (requests++ == 0) { Library.addFavorites(listOf(apple)); Library.createPlaylist("Срочно", listOf(song(1))) }; null }
            assertTrue(Account.sync())
            Http.gate = null
            assertEquals(2, requests)
            assertEquals(listOf("bad guy", "Песня 2", "Песня 3", "Песня 4", "Песня 5"), names(Library.favorites.value))
            assertEquals(listOf("Срочно" to 1, "Любимое" to 2), Library.playlists.value.map { it.name to it.songs.size })
            assertTrue(Account.changesForTests().isEmpty)
        }
        phone.sync()
        phone { assertEquals(5 to 2, Library.favorites.value.size to Library.playlists.value.size) }
    }

    @Test fun `машина входит по коду`() {
        val phone = Phone("Телефон")
        phone { Library.addFavorites(listOf(apple)); assertNull(Account.signUp(login, password)) }
        phone.sync()
        val car = Phone("Магнитола", "car")
        val code = car { Account.askCode().code!! }
        car { assertEquals(Account.Claim.Waiting, Account.claim(code)); assertFalse(Account.isIn) }
        assertTrue(code.shown.matches(Regex("""\d{4}\u00A0\d{4}""")) && code.address.endsWith("/connect?code=${code.digits}"))
        phone {
            assertEquals("Код не подошёл или устарел. Посмотрите новый на том устройстве", Account.look("00000000").second)
            assertEquals("Магнитола" to "car", Account.look(code.shown).first?.let { it.name to it.kind })
            assertNull(Account.confirm(code.digits))
        }
        car { assertEquals(Account.Claim.Done, Account.claim(code)) }
        car.sync()
        car { assertEquals(login to listOf("bad guy"), Account.state.value.login to names(Library.favorites.value)) }
    }

    @Test fun `аккаунт из «Входа с Apple» — по коду, а логин ему можно задать`() {
        val iPhone = server!!.enterWithApple("человек-${Random.nextInt(1_000_000_000)}")
        val wire = """{"video":"${video.videoId}","title":"${video.title}","artist":"${video.artist}","seconds":213,"at":${System.currentTimeMillis()}}"""
        server!!.ask("sync", """{"have":"","now":${System.currentTimeMillis()},"changes":{"favorites":{"add":[$wire]}}}""", iPhone)
        val car = Phone("Магнитола", "car")
        val code = car { Account.askCode().code!! }
        server!!.ask("link/confirm", """{"code":"${code.digits}"}""", iPhone)
        car {
            assertEquals(Account.Claim.Done, Account.claim(code))
            assertTrue(Account.sync())
            assertEquals("" to listOf(video.title), Account.state.value.login to names(Library.favorites.value))
        }
        car.save(); car.open()
        car {
            assertEquals("приложение открыли заново", "", Account.state.value.login)
            assertEquals("Логин — не короче 3 символов: почта, телефон или любое имя", Account.setLogin("", password))
            assertEquals("Пароль — не короче 8 символов", Account.setLogin(login, "123"))
            assertEquals("", Account.state.value.login)
            assertNull(Account.setLogin(login, password))
            assertTrue(Account.sync())
            assertEquals(login, Account.state.value.login)
        }
        val phone = Phone("Телефон")
        phone.signIn()
        phone {
            assertEquals(login to listOf(video.title), Account.state.value.login to names(Library.favorites.value))
            assertEquals(setOf("iPhone", "Магнитола", "Телефон"), Account.state.value.devices.map { it.name }.toSet())
        }
    }

    @Test fun `нет связи — всё остаётся и отправляется потом`() {
        val (phone, car) = two { Library.addFavorites(listOf(apple)) }
        val address = Account.server
        car {
            Account.server = "http://127.0.0.1:1"
            Library.addFavorites(listOf(video))
            assertFalse(Account.sync())
            assertEquals("Нет связи с сервером. Проверьте интернет", Account.state.value.problem)
            assertTrue(Account.isIn && Library.favorites.value.size == 2)
            Account.server = address
        }
        car.sync(); phone.sync()
        car { assertNull(Account.state.value.problem); assertTrue(Account.state.value.at > 0) }
        phone { assertEquals(2, Library.favorites.value.size) }
    }

    @Test fun `нет связи — убрать песни и выйти нельзя, иначе новые пропали бы везде`() {
        val (phone, car) = two { Library.addFavorites(listOf(apple)) }
        val address = Account.server
        car {
            Account.server = "http://127.0.0.1:1"
            Library.addFavorites(listOf(video))
            assertEquals("Сначала нужно отправить последние изменения. Нет связи с сервером. Проверьте интернет", Account.signOut(keeps = false))
            assertTrue(Account.isIn && Library.favorites.value.size == 2)
            // Песни остаются здесь — тогда выйти можно и без связи
            Account.server = address
            assertNull(Account.signOut(keeps = false))
            assertTrue(!Account.isIn && Library.favorites.value.isEmpty())
        }
        phone.sync()
        phone { assertEquals("♥ из машины не пропал", 2, Library.favorites.value.size); assertEquals(1, Account.state.value.devices.size) }
        phone {
            Account.server = "http://127.0.0.1:1"
            assertNull(Account.signOut(keeps = true))
            assertTrue(!Account.isIn && Library.favorites.value.size == 2)
            Account.server = address
        }
    }

    @Test fun `устройство отключили, а на нём нажали «Выйти и убрать песни» — песни остаются`() {
        val (phone, car) = two { Library.addFavorites(listOf(apple)) }
        car { Library.addFavorites(listOf(video)) }
        phone.sync()
        phone { assertNull(Account.remove(Account.state.value.devices.single { it.name == "Магнитола" })) }
        car {
            assertEquals("Это устройство отключено от аккаунта. Войдите снова", Account.signOut(keeps = false))
            assertTrue(!Account.isIn && Library.favorites.value.size == 2)
        }
    }

    @Test fun `большая медиатека`() {
        val songs = (1..4000).map { Song("${100_000 + it}", "Песня номер $it", "Исполнитель ${it % 300}", "Альбом ${it % 700}", 200, "https://is1-ssl.mzstatic.com/image/thumb/Music/v4/aa/bb/$it/100x100bb.jpg") }
        val started = System.nanoTime()
        val (phone, car) = two {
            Library.addFavorites(songs)
            repeat(30) { n -> Library.createPlaylist("Список $n", songs.drop(n * 100).take(100)) }
        }
        car { assertEquals(songs, Library.favorites.value); assertEquals(30, Library.playlists.value.size); Library.addFavorites(listOf(video)) }
        car.sync(); phone.sync()
        phone { assertEquals(4001, Library.favorites.value.size) }
        println("Большая медиатека: 5 сверок за ${(System.nanoTime() - started) / 1_000_000} мс")
    }

    @Test fun `случайные правки с трёх телефонов приходят к одному и тому же`() {
        val pool = (0 until 15).map { n ->
            when (n % 3) { 0 -> song(n); 1 -> Song.youTube("video%06d".format(n), "Песня $n", "Zivert", 180 + n); else -> Song("dz:$n", "Песня $n", "Zivert", seconds = 180 + n) }
        }
        fun key(song: Song) = SongSet.identity(song)!!
        val phones = (1..3).map { Phone("Телефон $it") }
        phones[0] { assertNull(Account.signUp(login, password)) }
        phones.drop(1).forEach { it.signIn() }
        // Вход считается долго, поэтому аккаунт один, а медиатеку перед каждым вариантом теряем
        val end = System.nanoTime() + 20_000_000_000
        var seed = 0
        while (seed < 60 && System.nanoTime() < end) {
            seed += 1
            val random = Random(seed)
            val plays = HashMap<String, Int>()
            server!!.lose()
            phones.forEach { phone -> phone { Library.replace(Library.contents, Library.Contents()) } }
            phones.forEach { it.sync() }
            repeat(40) { step ->
                phones.random(random).let { phone -> phone {
                    val some = pool.random(random)
                    val list = Library.playlists.value.randomOrNull(random)
                    when (random.nextInt(15)) {
                        0, 1 -> Library.toggleFavorite(some)
                        2 -> Library.dislike(some)
                        3 -> if (Library.playlists.value.size < 3) Library.createPlaylist("Список $step", listOf(some, pool.random(random)))
                        4, 5 -> list?.let { Library.addToPlaylist(it.id, listOf(some)) }
                        6 -> list?.songs?.randomOrNull(random)?.let { Library.removeFromPlaylist(list.id, it) }
                        7 -> list?.let { Library.moveInPlaylist(it.id, 0, it.songs.size - 1) }
                        8 -> { Library.played(some); plays.merge(key(some), 1, Int::plus); Thread.sleep(2) }
                        9 -> if (SoundFinder.known(some) == null) SoundFinder.remember(some, "found%06d".format(random.nextInt(1000)), 200)
                        10 -> list?.let { Library.renamePlaylist(it.id, "Имя $step") }
                        11, 12 -> LiveRadio.toggleFavorite(station(random.nextInt(8)))
                        13 -> LiveRadio.favorites.update { it.shuffled(random) }
                        else -> assertTrue(Account.sync())
                    }
                } }
            }
            repeat(2) { phones.forEach { it.sync() } }
            fun state() = listOf(
                Library.favorites.value.map(::key), Library.playlists.value.map { listOf(it.id, it.name) + it.songs.map(::key) },
                Library.dislikes.value.map { key(it.song) }.toSet(), Library.history.value.associate { key(it.song) to it.count }, LiveRadio.favorites.value,
            )
            val states = phones.map { phone -> phone { assertTrue(Account.changesForTests().isEmpty); state() } }
            for (state in states) assertEquals("вариант $seed", states[0], state)
            assertEquals("прослушивания не теряются и не удваиваются, вариант $seed", plays, states[0][3])
            phones[0] {
                assertEquals(Library.favorites.value.size, Library.favorites.value.map(::key).toSet().size)
                assertFalse(Library.favorites.value.any(Library::isDisliked))
                for (list in Library.playlists.value) assertEquals(list.songs.size, list.songs.map(::key).toSet().size)
            }
        }
        println("Случайных вариантов: $seed")
        assertTrue(seed >= 10)
        assertNotNull(held)
    }
}
