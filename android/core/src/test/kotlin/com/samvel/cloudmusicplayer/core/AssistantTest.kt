package com.samvel.cloudmusicplayer.core

import com.sun.net.httpserver.HttpServer
import java.io.File
import java.net.InetSocketAddress
import kotlin.random.Random
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** Чат, тексты и скачивание — без настоящих сервисов */
class AssistantTest {
    private val phone = object : Assistant.Phone {
        override var current: Song? = null
        override var downloaded: List<Song> = emptyList()
        var played: List<Song> = emptyList()
        val toasts = mutableListOf<String>()
        override fun play(songs: List<Song>) { played = songs }
        override fun download(songs: List<Song>) { downloaded = songs }
        override fun toast(text: String) { toasts += text }
    }

    private fun song(id: Int, title: String, artist: String) = Song("$id", title, artist, seconds = 200)
    private val songs = (1..300).map { song(it, "Песня номер $it", if (it % 3 == 0) "Кино" else "Zivert") }

    @Before fun clean() {
        Core.prefs = MemoryPrefs()
        Core.files = MemoryFiles()
        Library.notes.update { emptyList() }; Library.dislikes.update { emptyList() }; Library.playlists.update { emptyList() }; Library.history.update { emptyList() }
        Library.favorites.update { songs }
        Library.load()
        AI.stand = null
        Core.prefs.put(AIProvider.Gemini.keyName, "ключ для проверки")
    }

    private fun library(own: List<Playlist> = emptyList()) = AssistantLibrary(songs, songs.take(5), own, emptyList())

    @Test fun `номера песен`() {
        val library = library(listOf(Playlist("p", "В дорогу", songs.subList(9, 12) + song(900, "Перемен", "Кино"))))
        assertEquals(300, library.lastFavorite)
        assertEquals(listOf(10, 11, 12, 301), library.playlists[0].numbers)
        assertEquals("P1 «В дорогу» — 4: 10-12, 301", library.text.lines().last())
        fun numbers(vararg items: Any) = library.picks(items.map { if (it is Int) JsonPrimitive(it) else JsonPrimitive(it as String) }).map { it.song?.id ?: it.wish.caption }
        assertEquals(listOf("3", "5", "6", "7", "Цой — Звезда"), numbers(3, "5-7", 5, "Цой — Звезда"))
        assertEquals(300, numbers("♥").size)
        assertEquals(listOf("10", "11", "12", "900"), numbers("P1"))
        assertEquals(listOf("7"), numbers("Зиверт — песня номер 7"))
        assertEquals(AssistantLibrary.FAVORITES, library.target("♥")?.first)
        assertEquals("p", library.target("в дорогу")?.first)
    }

    @Test fun `оборванный ответ`() {
        val cut = AssistantAnswer("```json\n{\"reply\": \"Вот\nплейлист\", \"playlists\": [{\"name\": \"А\", \"songs\": [1, 2, {\"title\": \"Перемен\", \"artist\": \"Кино\"}, {\"title\": \"Звез")
        assertTrue(cut.isCut)
        assertEquals(3, cut.songCount)
        assertEquals("Вот\nплейлист", cut.reply)
        assertTrue(AssistantAnswer("{\"reply\": \"Оборв").isBroken)
        assertEquals("Просто текст", AssistantAnswer("Просто текст").reply)
        assertEquals(1, AssistantAnswer("{\"reply\": \"ок\", \"playlists\": [{\"name\": \"Б\", \"songs\": [4,],}]}").songCount)
    }

    @Test fun `просьбы о памяти`() {
        assertEquals(MemoryCommand.Show, MemoryCommand.of("Что ты обо мне помнишь?"))
        assertEquals(MemoryCommand.Ban("Моргенштерна"), MemoryCommand.of("Больше не включай Моргенштерна, пожалуйста"))
        assertEquals(MemoryCommand.Remember("я люблю джаз по вечерам"), MemoryCommand.of("Запомни, что я люблю джаз по вечерам"))
        assertEquals(MemoryCommand.Opinion(Note.Opinion.Love, "Кино"), MemoryCommand.of("Я очень люблю Кино!"))
        assertEquals(MemoryCommand.ForgetAll, MemoryCommand.of("Забудь всё"))
        assertNull(MemoryCommand.of("Плейлист для пробежки"))
        assertEquals("Кино", MemoryCommand.artist("песни группы «Кино»"))
    }

    @Test fun `список человека не теряет песен`() {
        val text = "Собери плейлист:\n1. Кино — Перемен\n2. Zivert — ЯТЛ\n3. Баста - Сансара\n4) Сплин — Выхода нет"
        val lines = Assistant.songLines(text)
        assertEquals(4, lines.size)
        val answer = AssistantAnswer("{\"playlists\":[{\"name\":\"А\",\"songs\":[{\"title\":\"Перемен\",\"artist\":\"Кино\"},{\"title\":\"Сансара\",\"artist\":\"Баста\"}]}]}")
        val whole = library().picks(Assistant.adding(lines, answer.lists[0].songs, library())).map { it.wish.title }
        assertEquals(listOf("Перемен", "ЯТЛ", "Сансара", "Выхода нет"), whole)
    }

    /** «Все мои песни Кино»: модель взяла половину, приложение показало ей остальные, и плейлист сохранился целиком */
    @Test fun `все песни исполнителя из избранного`() = runBlocking {
        val kino = songs.indices.filter { songs[it].artist == "Кино" }.map { it + 1 }
        AI.stand = { _, history ->
            val question = history.last().text
            if (question.startsWith("[Приложение]")) {
                val shown = Regex("""(?m)^(\d+)\. Кино""").findAll(question).map { it.groupValues[1] }.toList()
                """{"reply": "", "playlists": [{"name": "Моё Кино", "songs": [${shown.joinToString()}]}]}"""
            } else """{"reply": "Собрал", "playlists": [{"name": "Моё Кино", "pick": "all", "actions": ["save"], "songs": [${kino.take(50).joinToString()}]}]}"""
        }
        val job = Job()
        val assistant = Assistant(CoroutineScope(coroutineContext + job + Dispatchers.Default.limitedParallelism(1)), phone)
        assistant.send("Создай плейлист: все мои песни Кино")
        withDeadline(5_000) { while (assistant.messages.value.lastOrNull()?.list?.let(assistant::isSaved) != true) delay(20) }
        val saved = Library.playlists.value.firstOrNull()
        assertNotNull(saved)
        assertEquals(kino.map { "$it" }.toSet(), saved!!.songs.map { it.id }.toSet())
        assertTrue(phone.toasts.toString(), phone.toasts.any { "100 песен" in it })
        job.cancel()
    }

    @Test fun `текст песни по времени`() {
        val lines = LyricsFinder.parse("[ar:Zivert]\n[00:12.50] Первая\n[00:20.00][01:20.00] Припев\n[00:15.10]\n")
        assertEquals(listOf("Первая", "", "Припев", "Припев"), lines.map { it.text })
        val lyrics = Lyrics(lines)
        assertEquals(-1, lyrics.index(5.0))
        assertEquals(0, lyrics.index(12.4))
        assertEquals(2, lyrics.index(30.0))
        assertEquals(3, lyrics.index(500.0))
    }

    @Test fun `скачивание кусками`() = runBlocking {
        val content = Random(5).nextBytes(5 * 1_048_576 + 12_345)
        var failuresLeft = 2
        val server = HttpServer.create(InetSocketAddress("127.0.0.1", 0), 0)
        server.executor = java.util.concurrent.Executors.newFixedThreadPool(4)
        server.createContext("/song") { exchange ->
            val (from, to) = exchange.requestHeaders.getFirst("Range").removePrefix("bytes=").split("-").map { it.toInt() }
            // Дважды отказать и один раз отдать меньше, чем просили
            if (from > 2_000_000 && synchronized(this) { failuresLeft-- > 0 }) { exchange.sendResponseHeaders(503, -1); exchange.close(); return@createContext }
            val end = minOf(to, content.size - 1, if (from == 1_048_576) from + 300_000 else Int.MAX_VALUE)
            exchange.responseHeaders.add("Content-Range", "bytes $from-$end/${content.size}")
            exchange.sendResponseHeaders(206, (end - from + 1).toLong())
            exchange.responseBody.use { it.write(content, from, end - from + 1) }
        }
        server.createContext("/gone") { exchange -> exchange.sendResponseHeaders(403, -1); exchange.close() }
        server.start()
        val base = "http://127.0.0.1:${server.address.port}"
        val file = File.createTempFile("song", ".m4a")
        val steps = mutableListOf<Float>()
        assertEquals(content.size.toLong(), Downloader.download("$base/song", file) { synchronized(steps) { steps += it } })
        assertArrayEquals(content, file.readBytes())
        assertEquals(1f, steps.max(), 0f)
        assertTrue(runCatching { Downloader.download("$base/gone", file) }.exceptionOrNull() is Downloader.Refused)
        server.stop(0)
        file.delete()
        assertFalse(file.exists())
    }
}
