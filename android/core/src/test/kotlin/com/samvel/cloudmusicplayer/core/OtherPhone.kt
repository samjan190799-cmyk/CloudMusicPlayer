package com.samvel.cloudmusicplayer.core

import java.net.URLDecoder
import kotlin.math.absoluteValue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.HttpUrl

/**
 * Телефон другого человека: своя страна, сеть и медиатека. Каждый сервис здесь можно закрыть так, как он бывает закрыт у людей, —
 * в настоящую сеть проверка не ходит. Запускает его `OutageTest`, каждый раз в чистом приложении
 */
class OtherPhone {
    /** Пусто — «ответил, но без песен»; отказ — 403; молчит — ответа нет. `after` — через сколько миллисекунд */
    enum class Kind { Works, Empty, Refused, Silent }
    private class Mode(val kind: Kind, val after: Long = 150)
    private val works = Mode(Kind.Works)
    private val empty = Mode(Kind.Empty)
    private val refused = Mode(Kind.Refused, 1_000)
    private val silent = Mode(Kind.Silent, 2_000)

    /** Каталог Deezer, поиск Apple и чарты Apple (по странам) */
    private var deezer = works
    private var itunes = works
    private var charts: (String) -> Mode = { works }
    /** YouTube: «миксы», что стоит рядом с роликом, редакторские плейлисты, остальные плейлисты, поиск */
    private var mixes = works
    private var beside = works
    private var curated = works
    private var lists = works
    private var search = works
    private var isOnline = true
    /** В плейлистах одни и те же восемь песен, и на каждой в каталоге — пометка Explicit: фильтр песен не пропустит ни одной */
    private var isStrict = false

    private val lines = mutableListOf<String>()
    private val problems = mutableListOf<String>()
    private val asked = java.util.concurrent.ConcurrentHashMap<String, Int>()

    private fun check(name: String, isGood: Boolean, detail: Any) {
        lines += "  ${if (isGood) "OK " else "НЕТ"} $name — $detail"
        if (!isGood) problems += "$name — $detail"
    }

    /** Что случилось, по строкам, и сколько проверок не прошло */
    fun run(case: String): Array<String> {
        val journal = java.util.Collections.synchronizedList(mutableListOf<String>())
        Core.logger = { journal += it }
        Core.prefs = MemoryPrefs(); Core.files = MemoryFiles(); Core.js = OwnJs()
        // YouTube Music на поиск молчит — так он ведёт себя и в Армении
        Core.prefs.put("musicSearchUnavailableUntil", (Core.now() + 3600_000).toString())
        Http.gate = ::answer
        val started = System.currentTimeMillis()
        try {
            runBlocking { withTimeoutOrNull(70_000) { withContext(main) { cases.getValue(case)() } } ?: check("Уложились в минуту", false, "нет") }
        } catch (e: Throwable) {
            check("Без ошибок", false, e.stackTraceToString().lines().take(6).joinToString(" "))
        }
        lines.add(0, "${if (problems.isEmpty()) "хорошо" else "ПЛОХО "} $case (${(System.currentTimeMillis() - started) / 1000} с, запросы: ${asked.entries.sortedByDescending { it.value }.joinToString { "${it.key} ${it.value}" }})")
        if (problems.isNotEmpty()) lines += journal.takeLast(12).map { "       $it" }
        return (listOf(problems.size.toString()) + lines).toTypedArray()
    }

    // MARK: Случаи

    private val everything: OtherPhone.() -> Unit = { mixes = refused; beside = refused; curated = refused; lists = refused; search = refused }

    private val cases: Map<String, suspend () -> Unit> = linkedMapOf(
        "Радио: всё отвечает" to suspend {
            radio("rrupop", limit = 3.0) { new -> new >= 4 }
            radio("g14", limit = 3.0) { new -> new >= 4 }
        },
        "Радио: «миксы» приходят пустыми (страны ЕС)" to suspend { mixes = empty; radio("rrupop", limit = 6.0) { new -> new >= 4 } },
        "Радио: в «миксах» отказано, и отказ идёт семь секунд" to suspend { mixes = Mode(Kind.Refused, 7_000); radio("rrurap", limit = 7.0) },
        "Радио: редакторские плейлисты закрыты" to suspend { curated = refused; radio("g18", limit = 7.0) },
        "Радио: редакторские плейлисты пустые" to suspend { curated = empty; radio("g7", limit = 7.0) },
        "Радио: поиск отказывает, «миксов» нет" to suspend { mixes = empty; beside = empty; search = refused; radio("schanson", limit = 7.0) },
        "Радио: YouTube отказывает во всём, кроме песен" to suspend { everything(); radio("rrupop", limit = 7.0) },
        "Радио: то же и без каталогов" to suspend { everything(); deezer = silent; itunes = silent; charts = { silent }; radio("g14", limit = 7.0) },
        "Радио: интернета нет" to suspend { isOnline = false; radio("rrupop", limit = 7.0, count = 0) },
        "Радио: всё, что нашлось, не прошло фильтр песен" to suspend { isStrict = true; radio("g14", limit = 7.0, count = 15) },
        "Радио: вчера всё работало, сегодня YouTube отказывает" to suspend {
            val before = radio("rrupop", limit = 3.0, count = 12)
            everything()
            val after = radio("rrupop", limit = 7.0, count = 12)
            check("Вчерашние песни не повторились", after.none { song -> before.any { it.key == song.key } }, "повторов ${after.count { song -> before.any { it.key == song.key } }} из ${after.size}")
        },
        "Волна: всё отвечает" to suspend { love(); wave(limit = 3.0); wave(limit = 3.0, style = WaveStyle.Discover) },
        "Волна: Deezer закрыт" to suspend { love(); deezer = silent; wave(limit = 8.0) },
        "Волна: Deezer отвечает пустыми списками" to suspend { love(); deezer = empty; wave(limit = 8.0) },
        "Волна: все каталоги закрыты" to suspend { love(); deezer = refused; itunes = refused; charts = { refused }; wave(limit = 9.0) },
        "Волна: каталоги отвечают по девять секунд" to suspend { love(); val slow = Mode(Kind.Works, 9_000); deezer = slow; itunes = slow; charts = { slow }; wave(limit = 8.0) },
        "Волна: медиатека пустая" to suspend { wave(limit = 3.0) },
        "Волна: медиатека пустая, чарта этой страны нет" to suspend { charts = { if (it == "am") refused else works }; wave(limit = 6.0) },
        "Волна: медиатека пустая, каталоги закрыты" to suspend { deezer = silent; itunes = silent; charts = { silent }; wave(limit = 9.0) },
        "Волна: медиатека пустая, закрыто всё, кроме песен" to suspend { everything(); deezer = silent; itunes = silent; charts = { silent }; wave(limit = 9.0) },
        "Волна: интернета нет" to suspend { love(); isOnline = false; wave(limit = 9.0, count = 0) },
        "Звук: вместо страницы ролика — вопрос о cookie (страны ЕС)" to suspend {
            YouTubeLinks.warmUp(isUrgent = true)
            check("Программа плеера нашлась и без страницы", programs.any { "/s/player/e03ac44d/" in it }, programs.ifEmpty { listOf(YouTubeLinks.problem) })
        },
        "Звук: YouTube отказал всей сети" to suspend {
            val song = Song("1", "ЯТЛ", "Zivert", seconds = 200)
            for (reason in listOf("HTTP 403", "HTTP 429", "LOGIN_REQUIRED: Подтвердите, что вы не бот")) {
                SoundFinder.remember(song, "abcdefghijk", 200)
                StreamFinder.stand = { YouTubeLinks.reasons[it] = reason; null }
                val problem = StreamFinder.sound(song).exceptionOrNull() as? SoundException
                check(reason, problem?.isRefused == true && !problem.isOffline && SoundFinder.known(song)?.videoId == "abcdefghijk", "${problem?.message}; ролик песни ${if (SoundFinder.known(song) != null) "помним" else "забыли"}")
            }
        },
        "Звук: ролик песни открывается только взрослым после входа" to suspend {
            val song = Song("1", "ЯТЛ", "Zivert", seconds = 200)
            SoundFinder.remember(song, "abcdefghijk", 200)
            val answer = parseJson("""{"status":"LOGIN_REQUIRED","reason":"Sign in to confirm your age","desktopLegacyAgeGateReason":1}""")
            StreamFinder.stand = { id -> if (id == "abcdefghijk") { YouTubeLinks.reasons[id] = YouTubeLinks.refusal(answer)!!; null } else Stream("https://example.com", "audio/mp4", 128_000, 1_000, 200, null) }
            val found = StreamFinder.sound(song)
            check("Играет другая загрузка той же песни", found.getOrNull()?.videoId == "zivert00001", found.getOrNull()?.videoId ?: "${found.exceptionOrNull()?.message}")
            val network = YouTubeLinks.refusal(parseJson("""{"status":"LOGIN_REQUIRED","reason":"Sign in to confirm you’re not a bot"}""")).orEmpty()
            check("А «подтвердите, что вы не бот» — отказ всей сети", network.startsWith("LOGIN_REQUIRED"), network)
        },
        "Звук: YouTube отказывает только поиску" to suspend {
            search = refused
            val problem = StreamFinder.sound(Song("1", "ЯТЛ", "Zivert", seconds = 200)).exceptionOrNull() as? SoundException
            check("Это отказ, а не обрыв связи", problem?.isRefused == true && !problem.isOffline, problem?.message.toString())
        },
        "Звук: интернета нет" to suspend {
            isOnline = false
            val problem = StreamFinder.sound(Song("1", "ЯТЛ", "Zivert", seconds = 200)).exceptionOrNull() as? SoundException
            check("Это обрыв связи, а не отказ", problem?.isOffline == true && !problem.isRefused, problem?.message.toString())
        },
    )

    /** Какие программы плеера попросили */
    private val programs = java.util.Collections.synchronizedList(mutableListOf<String>())

    /** Станция начинается за `limit` секунд, подходит по жанру и не замолкает, пока звучит `count` песен */
    private suspend fun radio(id: String, limit: Double, count: Int = 30, isEnough: (Int) -> Boolean = { true }): List<Song> {
        val station = (RadioStations.genres + RadioStations.moods).first { it.id == id }
        return play(station.context, "«${station.title}»", limit, count, isEnough, { deck, scope -> RadioSession(station, deck, scope) }) { (it as RadioSession).begin() }
            .also { songs -> check("Чужого на станции нет", songs.all { RadioGuard.fits(it, station, isChecked = true) }, songs.firstOrNull { !RadioGuard.fits(it, station, isChecked = true) }?.let { "${it.artist} — ${it.title}" } ?: "все ${songs.size} подходят") }
    }

    private suspend fun wave(limit: Double, count: Int = 40, style: WaveStyle = WaveStyle.Favorite): List<Song> =
        play(Wave.CONTEXT, "«${style.title}»", limit, count, { true }, { deck, scope -> Wave(deck, scope) { null }.also { it.style = style } }) { (it as Wave).begin() }

    private suspend fun play(
        context: String, name: String, limit: Double, count: Int, isEnough: (Int) -> Boolean, make: (Deck, CoroutineScope) -> Endless, begin: suspend (Endless) -> List<Song>,
    ): List<Song> {
        val deck = LiveTest.FakeDeck()
        val job = Job()
        val source = make(deck, CoroutineScope(main + job))
        val started = System.currentTimeMillis()
        val first = begin(source)
        val time = (System.currentTimeMillis() - started) / 1000.0
        val new = first.count { it.isInvented }
        check("$name начинается", first.size >= 4 && time <= limit && isEnough(new), "песен ${first.size}, из них с YouTube и каталогов сейчас $new, за $time с (можно $limit)")
        deck.context = context
        deck.upcoming = first
        val played = mutableListOf<Song>()
        while (played.size < count) {
            // Настоящая песня звучит минуты; здесь она кончается сразу, но на новые даём десять секунд
            val song = deck.next() ?: withTimeoutOrNull(10_000) { while (deck.upcoming.isEmpty()) { source.work(); delay(50) }; deck.next() } ?: break
            source.songStarted(song)
            played += song
            source.work()
            delay(30)
        }
        if (count > 0) check("$name не замолкает", played.size == count, "прозвучало ${played.size} из $count, разных ${played.map { it.key }.toSet().size}")
        val near = played.windowed(10).count { songs -> songs.map { it.key }.toSet().size < songs.size }
        if (count > 0) check("$name не повторяется", near == 0, if (near == 0) "десять песен подряд всегда разные" else "повторы рядом: $near раз")
        (source as? RadioSession)?.close()
        job.cancel()
        return played.ifEmpty { first }
    }

    private fun love() = Library.addFavorites(
        listOf("Zivert" to "ЯТЛ", "Miyagi" to "Captain", "Баста" to "Сансара", "Eminem" to "Without Me", "Jony" to "Комета")
            .mapIndexed { index, (artist, title) -> Song.youTube("favorite%03d".format(index), title, artist, 200) },
    )

    // MARK: Ответы сервисов

    private suspend fun answer(url: HttpUrl, body: String?): Http.Answer {
        if (!isOnline) { delay(50); return Http.Answer(0, "") }
        val path = url.encodedPath
        val words = body.orEmpty()
        val id = Regex(""""(?:playlistId|browseId)":"([^"]+)"""").find(words)?.groupValues?.get(1).orEmpty()
        val (name, mode, content) = when {
            "deezer" in url.host -> Triple("deezer", deezer, ::deezer.let { { catalog(url) } })
            "rss.marketingtools" in url.host -> { val country = url.pathSegments[2]; Triple("чарт $country", charts(country), { chart(country) }) }
            "itunes" in url.host -> Triple("itunes", itunes, { shop(url) })
            path.endsWith("generate_204") -> Triple("связь", works, { "" })
            path == "/watch" -> Triple("страница", works, { "<html>Прежде чем перейти на YouTube…</html>" })
            path == "/iframe_api" -> Triple("чужой плеер", works, { """var scriptUrl = 'https:\/\/www.youtube.com\/s\/player\/e03ac44d\/www-widgetapi.vflset\/www-widgetapi.js';""" })
            path.startsWith("/s/player/") -> { programs += path; Triple("программа", refused, { "" }) }
            path.endsWith("/next") && id.startsWith("RD") -> Triple("микс", mixes, { panel(id) })
            path.endsWith("/next") -> Triple("рядом", beside, { side(words) })
            path.endsWith("/browse") && "RDCLAK" in id -> Triple("редакция", curated, { playlist(id) })
            path.endsWith("/browse") -> Triple("плейлист", lists, { playlist(id) })
            path.endsWith("/search") && "EgIQAw" in words -> Triple("поиск", search, { found(words) })
            path.endsWith("/search") -> Triple("поиск роликов", search, {
                """{"contents":[{"videoRenderer":{"videoId":"zivert00001","title":{"runs":[{"text":"Zivert - ЯТЛ"}]},"ownerText":{"runs":[{"text":"Zivert"}]},"lengthText":{"simpleText":"3:20"},"viewCountText":{"simpleText":"1 000 000 просмотров"}}}]}"""
            })
            else -> error("Неизвестный адрес: $url")
        }
        asked.merge(name, 1, Int::plus)
        delay(mode.after)
        return when (mode.kind) {
            Kind.Works -> Http.Answer(200, content())
            Kind.Empty -> Http.Answer(200, if (name == "микс") """{"contents":{"twoColumnWatchNextResults":{"secondaryResults":${if (beside.kind == Kind.Works) secondary(words) else "{}"}}}}""" else """{"data":[],"results":[]}""")
            Kind.Refused -> Http.Answer(403, "<html>Sorry…</html>")
            Kind.Silent -> Http.Answer(0, "")
        }
    }

    /** Песня, которую придумал стенд: по-русски, если спросили по-русски */
    private val invented = Regex("w\\d{10}")
    private val Song.isInvented get() = videoId?.let(invented::matches) == true || id.startsWith(Deezer.PREFIX) || id.startsWith("9000")
    private fun number(text: String) = text.hashCode().absoluteValue % 900
    private val russian = setOf("rrupop", "rrurap", "schanson").flatMap { RadioStations.seeds(it) }.toSet()
    private val firstWords = listOf("Белая", "Синяя", "Новая", "Старая", "Моя", "Твоя", "Ночная", "Летняя", "Чужая", "Тихая")
    private val lastWords = listOf("дорога", "весна", "река", "звезда", "песня", "луна", "улица", "гитара", "волна", "зима", "мечта")

    /** Ролики списка: у разных списков они в основном разные, но часть общая — как и на YouTube */
    private fun videos(list: String, count: Int, isRussian: Boolean): List<Triple<String, String, String>> = List(count) { place ->
        val n = if (place < 3) place else number(list) * 40 + place
        val title = if (isRussian) "${firstWords[n % 10]} ${lastWords[n / 10 % 11]} ${n / 110}" else "Song about ${listOf("rain", "love", "fire", "night", "gold")[n % 5]} $n"
        val artist = if (isRussian) "Певец ${n % 97}" else "Singer ${n % 97}"
        shown["$artist $title"] = artist to title
        Triple("w%010d".format(n), title, artist)
    }

    private fun isRussian(id: String) = id.removePrefix("RD") in russian || "русск" in id || id.startsWith("w") || id.startsWith("favorite") || id.startsWith("VLPLru")

    private fun panel(id: String): String = """{"contents":{"twoColumnWatchNextResults":{"playlist":{"playlist":{"contents":[${
        videos(id, 25, isRussian(id)).joinToString { (video, title, artist) -> """{"playlistPanelVideoRenderer":{"videoId":"$video","title":{"simpleText":"$artist - $title"},"shortBylineText":{"runs":[{"text":"$artist"}]},"lengthText":{"simpleText":"3:20"}}}""" }
    }]}}}}}"""

    private fun side(words: String) = """{"contents":{"twoColumnWatchNextResults":{"secondaryResults":${secondary(words)}}}}"""

    /** Рядом с роликом стоят и другие ролики, и подборки на час; подборки радио не нужны */
    private fun secondary(words: String): String {
        val id = Regex(""""videoId":"([^"]+)"""").find(words)?.groupValues?.get(1).orEmpty()
        fun item(video: String, title: String, artist: String, length: String) =
            """{"lockupViewModel":{"contentId":"$video","contentType":"LOCKUP_CONTENT_TYPE_VIDEO","contentImage":{"badge":{"thumbnailBadgeViewModel":{"text":"$length"}}},"metadata":{"lockupMetadataViewModel":{"title":{"content":"$artist - $title"},"metadata":{"contentMetadataViewModel":{"metadataRows":[{"metadataParts":[{"text":{"content":"$artist"}}]}]}}}}}}"""
        return """{"results":[${(videos("рядом $id", 7, isRussian(id)).map { item(it.first, it.second, it.third, "3:41") } + List(8) { item("hour%07d".format(it), "Сборник на час $it", "Подборки", "1:02:11") }).joinToString()}]}"""
    }

    private fun playlist(id: String): String = """{"contents":[${
        (if (isStrict) videos("те же", 8, isRussian(id)) else videos(id, 60, isRussian(id))).joinToString { (video, title, artist) -> """{"playlistVideoRenderer":{"videoId":"$video","title":{"runs":[{"text":"$artist - $title"}]},"shortBylineText":{"runs":[{"text":"$artist"}]},"lengthText":{"simpleText":"3:20"}}}""" }
    }]}"""

    private fun found(words: String): String {
        val query = Regex(""""query":"([^"]+)"""").find(words)?.groupValues?.get(1).orEmpty()
        val prefix = if (query.any { it in 'а'..'я' }) "PLru" else "PLen"
        return """{"contents":[${List(8) { """{"playlistRenderer":{"playlistId":"$prefix${number(query)}x$it","title":{"simpleText":"$query"},"videoCount":"60","thumbnails":[{"thumbnails":[{"url":"https://i.ytimg.com/vi/x/hqdefault.jpg"}]}]}}""" }.joinToString()}]}"""
    }

    /** Deezer: у каждого исполнителя сорок песен и двадцать похожих */
    private fun catalog(url: HttpUrl): String {
        val parts = url.pathSegments
        return when {
            parts.last() == "artist" -> url.queryParameter("q").orEmpty().let { """{"data":[{"id":${number(it) + 1},"name":"$it","nb_fan":100}]}""" }
            parts.last() == "top" -> """{"data":[${List(40) { """{"id":${parts[1].toInt() * 100 + it},"type":"track","title":"Track ${parts[1]} $it","duration":200,"artist":{"id":${parts[1]},"name":"Artist ${parts[1]}"},"album":{"id":1,"title":"Album"}}""" }.joinToString()}]}"""
            parts.last() == "related" -> """{"data":[${List(20) { """{"id":${parts[1].toInt() * 10 + it},"name":"Artist ${parts[1].toInt() * 10 + it}"}""" }.joinToString()}]}"""
            // Подпись песни с YouTube: четыре из пяти в каталоге есть, про остальные приложение спросит у Apple — по одной
            else -> url.queryParameter("q").orEmpty().let { query ->
                val song = shown[query].takeIf { number(query) % 5 > 0 || isStrict }
                """{"data":[${song?.let { (artist, title) -> """{"id":${number(query)},"type":"track","title":"$title","duration":200,"explicit_lyrics":$isStrict,"artist":{"id":7,"name":"$artist"},"album":{"id":1,"title":"Album"}}""" }.orEmpty()}]}"""
            }
        }
    }

    /** Песни, которые «YouTube» здесь показывал: запрос в каталог → исполнитель и название */
    private val shown = java.util.concurrent.ConcurrentHashMap<String, Pair<String, String>>()

    private fun chart(country: String): String = """{"feed":{"results":[${List(100) { """{"id":"9000$it","name":"Hit $country $it","artistName":"Star ${it % 60}","genres":[{"name":"Pop"}],"releaseDate":"2026-01-01"}""" }.joinToString()}]}}"""

    private fun shop(url: HttpUrl): String {
        val term = URLDecoder.decode(url.queryParameter("term").orEmpty(), "UTF-8")
        return if (url.queryParameter("limit") != "30") """{"results":[]}""" else """{"results":[${List(30) { """{"wrapperType":"track","kind":"song","trackId":"9000${number(term)}$it","trackName":"Shop song $it","artistName":"$term","trackTimeMillis":200000}""" }.joinToString()}]}"""
    }

    companion object {
        /** Состояние радио и волны живёт на одном потоке — как в приложении */
        private val main = Dispatchers.Default.limitedParallelism(1)
        val names: List<String> get() = OtherPhone().cases.keys.toList()
    }
}
