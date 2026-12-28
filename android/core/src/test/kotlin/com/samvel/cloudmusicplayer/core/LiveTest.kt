package com.samvel.cloudmusicplayer.core

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test

/** Настоящие ответы сервисов: -Plive, одна проверка — -Plive -Ponly=radio */
class LiveTest {
    @Before fun prepare() {
        assumeTrue(System.getProperty("live") == "1")
        Core.prefs = MemoryPrefs()
        Core.files = MemoryFiles()
        Core.js = Node()
        // Второй официальный адрес того же сервиса: первый с адресов дата-центров отвечает реже
        System.getenv("YT_HOST")?.let {
            YouTube.host = it
            // YouTube Music на поиск молчит — так он ведёт себя и в Армении
            Core.prefs.put("musicSearchUnavailableUntil", (Core.now() + 3600_000).toString())
        }
        Polite.install()
    }

    private fun only(name: String) = assumeTrue(System.getProperty("only").let { it == null || name in it.split(",") })

    /** Очередь, в которой песни «играют» по команде */
    class FakeDeck : Deck {
        override var context: String? = null
        override var current: Song? = null
        override var upcoming: List<Song> = emptyList()
        override fun append(songs: List<Song>, context: String) { if (context == this.context) upcoming = upcoming + songs }
        override fun replaceUpcoming(songs: List<Song>, context: String) { if (context == this.context) upcoming = songs }
        fun next(): Song? { current = upcoming.firstOrNull(); upcoming = upcoming.drop(1); return current }
    }

    @Test fun catalog() = runBlocking {
        only("catalog")
        val chart = Catalog.chart("am")!!
        println("чарт Армении: ${chart.size}, первая — ${chart[0].artist} — ${chart[0].title}")
        assertTrue(chart.size >= 50)
        val songs = Catalog.songs("Zivert ЯТЛ")!!
        println("поиск: " + songs.take(3).joinToString { "${it.artist} — ${it.title} ${clock(it.seconds)} [${it.id}]" })
        val artist = Deezer.find("Zivert")!!
        val page = Catalog.artist(artist)!!
        println("исполнитель: ${page.item.title}, ${page.item.subtitle}; песен ${page.songs.size}, альбомов ${page.albums.size}, похожих ${page.similar.size}")
        assertTrue(page.songs.size > 10 && page.albums.isNotEmpty() && page.similar.isNotEmpty())
        val album = Catalog.album(page.albums.first { it.count != 1 }.id)
        println("альбом: ${album?.item?.title} — ${album?.songs?.size} песен, ${album?.note}")
    }

    @Test fun captions() = runBlocking {
        only("captions")
        val songs = listOf(
            "Kendrick Lamar" to "Not Like Us", "Eminem" to "Godzilla ft. Juice WRLD", "Gunna" to "wgft (feat. Burna Boy)", "POP SMOKE" to "DIOR",
            "Mac Miller" to "Self Care", "King Von" to "Crazy Story", "JONY" to "Небесные розы", "Макс Барских" to "Туманы", "NYUSHA / НЮША" to "Цунами",
            "Ханна" to "Музыка звучит", "Lil Uzi Vert" to "XO Tour Llif3", "ARTIK & ASTI" to "Под гипнозом", "LOBODA" to "Родной",
        ).map { (artist, title) -> Song.youTube("x", title, artist, 0) }
        val found = songs.map { song -> async(Dispatchers.Default) { song to Catalog.caption(song) } }.awaitAll()
        for ((song, caption) in found) println("${song.artist} — ${song.title} → ${caption?.let { "${it.artist} — ${it.title}, ${it.album}" }}")
        assertTrue(found.count { it.second != null } >= songs.size - 2)
    }

    @Test fun sound() = runBlocking {
        only("sound")
        val chart = Catalog.chart("am")!!.take(12)
        var found = 0
        for (song in chart) {
            val started = System.currentTimeMillis()
            val result = SoundFinder.find(song)
            if (result is SoundFinder.Result.Found) found += 1
            println("${song.artist} — ${song.title}: ${(result as? SoundFinder.Result.Found)?.pair ?: result} (${System.currentTimeMillis() - started} мс)")
        }
        assertTrue("нашлось $found из ${chart.size}", found >= chart.size - 1)
    }

    @Test fun links() = runBlocking {
        only("links")
        YouTubeLinks.warmUp()
        assertTrue(YouTubeLinks.isReady)
        val stream = YouTubeLinks.stream("jNQXAC9IVRw")
        println("ссылка: ${stream?.mime} ${stream?.bitrate} ${stream?.length}; причина: ${YouTubeLinks.reasons["jNQXAC9IVRw"]}")
        YouTubeLinks.releaseMemory()
        val started = System.currentTimeMillis()
        YouTubeLinks.warmUp()
        println("с диска за ${System.currentTimeMillis() - started} мс")
        assertTrue(YouTubeLinks.isReady)
        // Телефону не хватило памяти, и система закрыла исполнителя JavaScript: следующая ссылка всё равно должна получиться
        (Core.js as Node).kill()
        val at = System.currentTimeMillis()
        val next = YouTubeLinks.stream("dQw4w9WgXcQ")
        println("исполнитель закрылся, ссылка: ${next?.mime} ${next?.length} за ${System.currentTimeMillis() - at} мс; причина: ${YouTubeLinks.reasons["dQw4w9WgXcQ"]}")
        if (stream != null) assertTrue("после закрытия исполнителя ссылка есть", next != null)
    }

    @Test fun radio() = runBlocking {
        only("radio")
        for (id in (System.getenv("STATIONS") ?: "rrupop,g18").split(",")) {
            val station = (RadioStations.genres + RadioStations.moods).first { it.id == id }
            val deck = FakeDeck()
            val job = Job()
            val session = RadioSession(station, deck, CoroutineScope(coroutineContext + job + Dispatchers.Default.limitedParallelism(1)))
            val started = System.currentTimeMillis()
            val first = session.begin()
            println("«${station.title}»: первые ${first.size} песен за ${(System.currentTimeMillis() - started) / 1000.0} с")
            assertTrue(first.isNotEmpty())
            deck.context = station.context
            deck.upcoming = first
            val played = mutableListOf<Song>()
            while (played.size < 30) {
                val song = deck.next() ?: run { delay(2_000); deck.next() } ?: break
                session.songStarted(song)
                played += song
                if (played.size == 5) { println("  ♥ ${song.artist} — ${song.title}"); session.favoriteChanged(song, song.videoId, true) }
                session.work()
                delay(if (deck.upcoming.size < 6) 2_500 else 150)
            }
            println(played.joinToString("\n") { "  ${it.artist} — ${it.title}" + if (it.cover?.contains("ytimg") == true) "  (без обложки каталога)" else "" })
            session.close()
            job.cancel()
            assertEquals("станция не должна замолчать", 30, played.size)
            assertEquals("без повторов", 30, played.map { it.key }.toSet().size)
        }
    }

    @Test fun wave() = runBlocking {
        only("wave")
        Library.addFavorites(listOf("Zivert" to "ЯТЛ", "Miyagi" to "Captain", "Баста" to "Сансара", "Eminem" to "Without Me").mapIndexed { i, (a, t) -> Song("$i", t, a) })
        val deck = FakeDeck()
        val job = Job()
        val wave = Wave(deck, CoroutineScope(coroutineContext + job + Dispatchers.Default.limitedParallelism(1))) { null }
        val started = System.currentTimeMillis()
        val first = wave.begin()
        println("волна: ${first.size} песен за ${System.currentTimeMillis() - started} мс")
        deck.context = Wave.CONTEXT
        deck.upcoming = first
        val played = mutableListOf<Song>()
        while (played.size < 60) {
            val song = deck.next() ?: run { delay(3_000); deck.next() } ?: break
            played += song
            wave.work()
            delay(200)
        }
        println(played.joinToString("\n") { "  ${it.artist} — ${it.title}" })
        job.cancel()
        assertEquals(60, played.size)
    }
}
