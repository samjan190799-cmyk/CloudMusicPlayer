package com.samvel.cloudmusicplayer.core

import java.net.InetAddress
import java.util.Calendar
import java.util.GregorianCalendar
import kotlin.random.Random
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** Логика без сети */
class LogicTest {
    @Before fun clean() {
        Core.prefs = MemoryPrefs()
        Core.files = MemoryFiles()
        listOf(Library.favorites, Library.dislikes, Library.history).forEach { saved -> @Suppress("UNCHECKED_CAST") (saved as Library.Saved<Any>).update { emptyList() } }
        Library.notes.update { emptyList() }
        Library.follows.update { emptyList() }
        Library.load()
        AI.stand = null
    }

    private fun song(id: String, title: String, artist: String, seconds: Int = 200) = Song(id, title, artist, seconds = seconds)

    @Test fun `подписи роликов`() {
        fun shown(title: String, channel: String) = RadioSongs.name(Video("abcdefghijk", title, channel, 200)).let { "${it.artist} | ${it.title}" }
        assertEquals("Rammstein | Sonne", shown("Rammstein - Sonne (Official Video)", "Rammstein Official"))
        assertEquals("Eminem | Without Me", shown("Without Me", "Eminem - Topic"))
        assertEquals("Shakira | Antologia", shown("Shakira- Antologia", "Подборка"))
        assertEquals("Михаил Шуфутинский | Третье сентября", shown("Михаил Шуфутинский «Третье сентября»", "Шансон ТВ"))
        assertEquals("Enrasta | Джованна", shown("Enrasta - Джованна | Премьера клипа 2022", "Enrasta"))
        assertEquals("КУЧЕР & JANAGA | По щекам слёзы", shown("КУЧЕР & JANAGA - По щекам слёзы | Mood Video", "Лейбл"))
        assertEquals("Chief Keef | Faneto", shown("Chief Keef \"Faneto\" (WSHH Exclusive - Official Music Video)", "WORLDSTARHIPHOP"))
        assertEquals("Linkin Park | Numb", shown("Numb – Linkin Park", "Linkin Park"))
    }

    @Test fun `ссылки YouTube`() {
        assertEquals(PastedLink.Watch("jNQXAC9IVRw", null), PastedLink.find("https://youtu.be/jNQXAC9IVRw?si=abc"))
        assertEquals(PastedLink.Watch("jNQXAC9IVRw", "VLPL123"), PastedLink.find("Послушай: www.youtube.com/watch?v=jNQXAC9IVRw&list=PL123&index=2!"))
        assertEquals(PastedLink.Watch("jNQXAC9IVRw", null), PastedLink.find("https://music.youtube.com/watch?v=jNQXAC9IVRw&list=RDAMVMjNQXAC9IVRw"))
        assertEquals(PastedLink.Watch("jNQXAC9IVRw", null), PastedLink.find("https://youtube.com/shorts/jNQXAC9IVRw?feature=share"))
        assertEquals(PastedLink.Playlist("VLOLAK5uy_abc"), PastedLink.find("https://music.youtube.com/playlist?list=OLAK5uy_abc&si=x"))
        assertEquals(PastedLink.Album("MPREb_abc"), PastedLink.find("https://music.youtube.com/browse/MPREb_abc"))
        assertEquals(PastedLink.Channel("UCabc"), PastedLink.find("https://www.youtube.com/channel/UCabc"))
        assertEquals(PastedLink.Personal, PastedLink.find("https://www.youtube.com/playlist?list=WL"))
        assertTrue(PastedLink.find("https://www.youtube.com/@zivert") is PastedLink.Page)
        assertNull(PastedLink.find("https://notyoutube.com/watch?v=jNQXAC9IVRw"))
        assertNull(PastedLink.find("https://youtube.com.ru/watch?v=jNQXAC9IVRw"))
        assertTrue(PastedLink.mentionsYouTube("https://www.youtube.com/feed/subscriptions"))
    }

    @Test fun `ссылки из других приложений`() {
        fun open(text: String) = MusicLink.find(text)
        assertEquals(MusicLink.Target.Song("1450695739"), open("I used Shazam to discover bad guy by Billie Eilish. https://www.shazam.com/song/1450695739/bad-guy?referrer=share"))
        assertEquals(MusicLink.Target.Song("1450695739"), open("https://music.apple.com/ru/album/bad-guy/1450695723?i=1450695739"))
        assertEquals(MusicLink.Target.Song("1450695739"), open("https://music.apple.com/us/song/bad-guy/1450695739"))
        assertEquals(MusicLink.Target.Album("1450695723"), open("https://music.apple.com/ru/album/when-we-all-fall-asleep/1450695723"))
        assertEquals(MusicLink.Target.Artist("1065981054"), open("https://music.apple.com/ru/artist/billie-eilish/1065981054"))
        assertEquals(MusicLink.Target.Song("dz:908604612"), open("https://www.deezer.com/ru/track/908604612?utm_source=deezer"))
        assertEquals(MusicLink.Target.Words("ЯТЛ Zivert"), open("Я нашёл «ЯТЛ» (Zivert) с помощью Shazam. https://www.shazam.com/track/468848450/yatl"))
        assertEquals(MusicLink.Target.Words("blinding lights"), open("https://www.shazam.com/track/468848450/blinding-lights"))
        assertEquals(MusicLink.Target.Words("Blinding Lights The Weeknd"), open("I used Shazam to discover Blinding Lights by The Weeknd. https://www.shazam.com/track/468848450/blinding-lights"))
        assertEquals(MusicLink.Target.Unknown("Spotify"), open("https://open.spotify.com/track/0VjIjW4GlUZAMYd2vXMi3b?si=abc"))
        assertEquals(MusicLink.Target.Unknown("Яндекс Музыки"), open("https://music.yandex.ru/album/123/track/456"))
        assertNull(open("https://youtu.be/jNQXAC9IVRw"))
        assertNull(open("просто слова"))
        assertFalse(MusicLink.isIn("Zivert ЯТЛ"))
    }

    @Test fun `плохой адрес или ключ приложение не закрывают`() = runBlocking {
        assertEquals(0, Http.get("не адрес").status)
        assertEquals(0, Http.get("https://localhost/", mapOf("x-api-key" to "ключ")).status)
        for (provider in AIProvider.entries) {
            Core.prefs.put(provider.keyName, "мой ключ")
            val (isGood, text) = AI.check(provider)
            assertTrue(text, !isGood && "не подошёл" in text)
        }
    }

    @Test fun `к YouTube одним путём`() {
        val four = InetAddress.getByName("142.250.1.1")
        val six = InetAddress.getByName("2a00:1450:4001::1")
        var answer = listOf(six, four)
        val path = Http.OnePath { answer }
        assertEquals("Пока отказов нет, выбирает система", answer, path.lookup("www.youtube.com"))
        path.isOn = true
        assertEquals(listOf(four), path.lookup("rr1---sn-abc.googlevideo.com"))
        assertEquals("Каталогов это не касается", answer, path.lookup("api.deezer.com"))
        answer = listOf(six)
        assertEquals("Другого адреса нет — берём какой есть", answer, path.lookup("www.youtube.com"))
    }

    @Test fun `звук под устройство`() {
        val data = parseJson("""{"adaptiveFormats":[{"itag":251,"mimeType":"audio/webm; codecs=\"opus\"","bitrate":140000,"url":"а"},
            {"itag":140,"mimeType":"audio/mp4; codecs=\"mp4a.40.2\"","bitrate":130000,"url":"б"}]}""")
        val usual = YouTubeLinks.pickFormat(data)
        Core.hasOpus = { false }
        assertEquals("Опус устройство не играет — берём AAC", "б", YouTubeLinks.pickFormat(data)["url"].str)
        Core.hasOpus = { true }
        assertEquals(usual, YouTubeLinks.pickFormat(data))
    }

    @Test fun `одна и та же песня`() {
        assertTrue(SongSet.same(song("1", "На дне (feat. Егор Крид)", "Zivert"), song("yt:x", "На дне", "Zivert - Topic")))
        assertFalse(SongSet.same(song("1", "ЯТЛ", "Zivert"), song("2", "ЯТЛ (Remix)", "Zivert")))
        assertFalse(SongSet.same(song("1", "Track 01", "YouTube"), song("2", "Track 01", "YouTube")))
    }

    @Test fun `избранное и не нравится`() {
        val song = song("1", "ЯТЛ", "Zivert")
        assertTrue(Library.toggleFavorite(song))
        assertTrue(Library.isFavorite(song("dz:5", "ЯТЛ", "Zivert")))
        Library.dislike(song)
        assertFalse(Library.isFavorite(song))
        assertFalse(Library.isWelcome(song("yt:q", "ЯТЛ", "Zivert")))
        assertTrue(Library.undoDislike(song))
        assertTrue(Library.isFavorite(song))
        assertEquals(1, Library.addFavorites(listOf(song, song("2", "Life", "Zivert"), song("3", "Life", "Zivert"))))
    }

    @Test fun `повторы в медиатеке и истории`() {
        // Каталог прислал одну песню дважды: второй раз — с другой подписью
        assertEquals(1, Library.addFavorites(listOf(song("7", "Life", "Zivert"), song("7", "Life (клип)", "Zivert Official"))))
        // Два ролика оказались одной песней: в истории остаётся одна строка с общим счётом
        Library.played(song("yt:1", "премьера клипа", "Канал")); Library.played(song("yt:2", "Life", "Zivert"))
        Library.played(song("yt:1", "Life", "Zivert"))
        assertEquals(listOf(3), Library.history.value.map { it.count })
    }

    @Test fun `не включай исполнителя`() {
        assertTrue(Library.remember(Note("Не включать Мота", "Мот", opinion = Note.Opinion.Ban)))
        assertFalse(Library.remember(Note("Не включать Мота", "Мот", opinion = Note.Opinion.Ban)))
        assertFalse(Library.isWelcome(song("1", "Капкан", "Artik & Asti, Мот")))
        assertTrue(Library.isWelcome(song("1", "Life", "Zivert")))
        assertEquals(0.0, Library.opinions().weight(Names.artistKey("Мот")), 0.0)
    }

    @Test fun `жанр на русских станциях`() {
        val pop = RadioStations.genres.first { it.id == "rrupop" }
        val rap = RadioStations.genres.first { it.id == "rrurap" }
        assertFalse(RadioGuard.fits(song("1", "In Da Club", "50 Cent"), pop))
        assertFalse(RadioGuard.fits(song("1", "In Da Club (перевод)", "50 Cent"), pop))
        assertTrue(RadioGuard.fits(song("1", "ЯТЛ", "Zivert"), pop))
        assertFalse(RadioGuard.fits(song("1", "Ice Baby", "Гуф"), pop))
        assertTrue(RadioGuard.fits(song("1", "Ice Baby", "Гуф"), rap))
        assertTrue(RadioGuard.fits(song("1", "Gimme The Loot", "Big Baby Tape"), rap))
        val world = RadioStations.genres.first { it.id == "g14" }
        assertFalse(RadioGuard.fits(song("1", "ЯТЛ", "Zivert"), world))
        assertFalse(RadioGuard.fits(Video("a", "BTS (방탄소년단) 'SWIM' Official MV", "HYBE LABELS", 200), world, isChecked = false))
        assertFalse(RadioGuard.isHolidaySeason(GregorianCalendar(2026, Calendar.JULY, 1)))
        assertTrue(RadioGuard.isHolidaySeason(GregorianCalendar(2026, Calendar.DECEMBER, 27)))
        assertTrue(RadioStations.curated("g18").size > 10 && RadioStations.seeds("rrupop").size > 10)
    }

    @Test fun `запас станций`() {
        // Фильтр включён у всех, пока его не выключат: песен без пометки «E» на каждой станции должно хватать и им
        val usual = (RadioStations.genres + RadioStations.moods).filter { it.id !in ContentFilter.darkStations }.associate { it.title to RadioSongs.curate(RadioStations.starters(it.id)).size }
        assertTrue("$usual", usual.values.all { it >= 35 })
        Core.prefs.put(ContentFilter.EXPLICIT, "false")
        Core.prefs.put(ContentFilter.DARK, "false")
        for (station in RadioStations.genres + RadioStations.moods) {
            val songs = RadioStations.starters(station.id)
            assertTrue("${station.title}: ${songs.size}", songs.size >= 40)
            assertEquals("${station.title}: повторы", songs.size, songs.map { it.videoId }.toSet().size)
            assertEquals("${station.title}: лишнее", emptyList<Song>(), songs - RadioSongs.curate(songs).toSet())
            assertEquals("${station.title}: чужое", emptyList<Song>(), songs.filterNot { RadioGuard.fits(it, station, isChecked = true) })
            assertTrue("${station.title}: номера", songs.all { it.videoId!!.length == 11 })
            assertTrue("${station.title}: один исполнитель", songs.groupBy { it.artistKey }.all { it.value.size <= 3 })
        }
        fun near(vararg names: String) = RadioStations.near(names.mapIndexed { index, name -> WaveSeed(Names.artistKey(name), name, null, 10.0 - index) }).first()
        assertEquals("rrupop", near("Zivert", "JONY"))
        assertEquals("rrurap", near("Miyagi", "Баста", "Скриптонит"))
        assertEquals("schanson", near("Михаил Круг"))
        assertEquals("g18", near("Eminem", "50 Cent"))
        assertEquals("g1153", near("Slipknot"))
        assertEquals("rrupop", near("Никому не известный"))
    }

    @Test fun `план радио не повторяется и слушает отметки`() {
        val mix = RadioMix(RadioMemory(), hidesExplicit = true, random = Random(7))
        fun source(id: String, from: Int, kind: RadioMix.Kind = RadioMix.Kind.Station) =
            RadioMix.Source(id, kind, (from until from + 60).map { RadioMix.Item(song("s$it", "Песня $it", "Исполнитель${'a' + it % 25}")) })
        mix.add(source("A", 0)); mix.add(source("B", 60)); mix.add(source("RDx", 120, RadioMix.Kind.Liked))
        val heard = mutableListOf<Song>()
        repeat(12) {
            val next = mix.take(10, heard.takeLast(1).map { RadioMix.artistKey(it.artist) }) { 1.0 }
            assertEquals(10, next.size)
            next.forEach(mix::hear)
            heard += next
        }
        assertEquals("повторов быть не должно", 120, heard.map { it.id }.toSet().size)
        assertTrue("исполнитель не подряд", heard.zipWithNext().none { (a, b) -> a.artist == b.artist })
        val bad = heard.first()
        mix.dislike(bad)
        repeat(20) { assertFalse(bad.id in mix.take(5, emptyList()) { 1.0 }.map { it.id }) }
    }

    @Test fun `выбор записи`() {
        val wanted = song("1", "ЯТЛ", "Zivert", 199)
        val videos = listOf(
            Video("1", "Zivert - ЯТЛ (Live)", "Zivert", 240), Video("2", "Zivert – ЯТЛ | Караоке", "Karaoke", 199),
            Video("3", "Zivert - ЯТЛ (Official Video)", "Zivert", 215), Video("4", "ЯТЛ", "Zivert - Topic", 200), Video("5", "Zivert - ЯТЛ 1 час", "Hour", 3600),
        )
        assertEquals("4", SoundFinder.strictMatch(videos, wanted)?.id)
        assertEquals("3", SoundFinder.strictMatch(videos.filter { it.id != "4" }, wanted)?.id)
        assertNull(SoundFinder.strictMatch(videos.take(2), wanted))
    }
}
