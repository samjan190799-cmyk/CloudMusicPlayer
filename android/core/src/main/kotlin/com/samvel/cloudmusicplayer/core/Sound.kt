package com.samvel.cloudmusicplayer.core

import java.util.concurrent.ConcurrentHashMap
import kotlin.math.abs
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject

/** Находит на YouTube ролик со звуком песни из каталога и запоминает пару */
object SoundFinder {
    @Serializable
    data class Pair(val videoId: String, val seconds: Int)

    sealed interface Result {
        data class Found(val pair: Pair) : Result
        /** YouTube ответил, но такой песни там нет */
        data object Missing : Result
        /** YouTube не ответил */
        data object Offline : Result
    }

    private const val FILE = "Pairs.json"
    private val serializer = MapSerializer(String.serializer(), Pair.serializer())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default + Core.safety)
    private val pairs = ConcurrentHashMap<String, Pair>()
    private val searches = ConcurrentHashMap<String, Deferred<Result>>()
    /** Ролики, которые не сыграли: для этой песни их больше не берём */
    private val bad = ConcurrentHashMap<String, MutableSet<String>>()
    /** Поиск заранее идёт по двое, чтобы не мешать песне, которую ждут */
    private val background = Semaphore(2)
    @Volatile private var isSaving = false

    fun load() {
        pairs.clear()
        Core.files.read(FILE)?.let { text -> runCatching { json.decodeFromString(serializer, text) }.getOrNull()?.let(pairs::putAll) }
    }

    fun write() = Core.files.write(FILE, json.encodeToString(serializer, pairs.toMap()))

    /** Записать, если что-то ещё не записано: программа закрывается */
    fun flush() { if (isSaving) write() }

    private fun save() {
        if (isSaving) return
        isSaving = true
        scope.launch {
            delay(3_000)
            isSaving = false
            write()
        }
    }

    fun known(song: Song): Pair? = song.videoId?.takeIf { it !in bad[song.id].orEmpty() }?.let { Pair(it, song.seconds) } ?: pairs[song.id]

    /** Пара известна заранее: песню взяли из ролика, а подпись — из каталога */
    fun remember(song: Song, videoId: String, seconds: Int) {
        pairs[song.id] = Pair(videoId, seconds)
        save()
    }

    /** Звук этой песни нашли на другом устройстве. Своя пара важнее, а ролик, который здесь не сыграл, не берём */
    fun suggest(song: Song, videoId: String, seconds: Int) {
        if (known(song) == null && videoId !in bad[song.id].orEmpty() && pairs.putIfAbsent(song.id, Pair(videoId, seconds)) == null) save()
    }

    /** Ролик не сыграл: ищем другую запись той же песни */
    fun forget(song: Song, videoId: String) {
        bad.getOrPut(song.id) { ConcurrentHashMap.newKeySet() } += videoId
        if (pairs[song.id]?.videoId == videoId) { pairs.remove(song.id); save() }
    }

    /** `thorough = false` — заранее, в запас: один-два запроса, без повторов */
    suspend fun find(song: Song, thorough: Boolean = true): Result {
        known(song)?.let { return Result.Found(it) }
        val search = searches.getOrPut(song.id + thorough) {
            scope.async {
                try {
                    val result = if (thorough) search(song, true) else background.withPermit { search(song, false) }
                    if (result is Result.Found && pairs.putIfAbsent(song.id, result.pair) == null) save()
                    result
                } finally {
                    searches.remove(song.id + thorough)
                }
            }
        }
        return search.await()
    }

    /** Следующие песни очереди — заранее, чтобы нажатие «Дальше» не ждало поиска */
    fun prepare(songs: List<Song>) {
        for (song in songs) if (known(song) == null) scope.launch { runCatching { find(song, thorough = false) } }
    }

    private suspend fun search(requested: Song, thorough: Boolean): Result {
        // В чарте длительности нет, а по ней выбирается запись (альбомная, а не клип со вступлением или сборник)
        var song = requested
        if (song.seconds == 0 && thorough) withDeadline(3_000) { length(song) }?.let { song = song.copy(seconds = it) }

        val artist = SongText.primaryArtist(song.artist)
        val clean = SongText.cleanTitle(song.title)
        // Каталог пишет исполнителя кириллицей или армянскими буквами, а на YouTube он числится латиницей
        var queries = listOfNotNull(
            "$artist $clean", NameMatching.latinName(artist)?.let { "$it $clean" }, "${song.artist} ${song.title}", "$clean ${song.artist}",
        ).distinct()
        if (!thorough) queries = queries.take(1)

        val excluded = bad[song.id].orEmpty()
        fun List<Video>.fresh() = filter { it.id !in excluded }
        var isReachable = false
        var loose = emptyList<Video>()
        var best: Video? = null

        // 1. Песни YouTube Music — там, где он отвечает на поиск
        if (!YouTube.isMusicSilent) for (query in queries.take(if (thorough) 3 else 1)) {
            val found = YouTube.searchMusicSongs(query) ?: continue
            isReachable = true
            // На обычный запрос ни одной песни — YouTube Music здесь молчит: другие варианты у него не спрашиваем
            if (found.isEmpty()) break
            val top = found.map { Video(it.videoId ?: "", it.title, it.artist, it.seconds) }.fresh().take(10)
            best = strictMatch(top, song)
            if (best != null) break
            if (loose.isEmpty()) loose = top.take(6)
        }
        // В запас — только точная пара: остальное найдём по нажатию
        if (best == null && !thorough && loose.isNotEmpty()) return Result.Missing

        // 2. Обычный YouTube. Отсюда берём только с совпадающим названием: первый попавшийся ролик может оказаться чужим
        if (best == null) for (query in queries.take(if (thorough) 3 else 1)) {
            val found = YouTube.searchVideos(query) ?: continue
            isReachable = true
            val top = found.videos.fresh().take(12)
            best = strictMatch(top, song) ?: bestMatch(top, song, requireTitle = true)
            if (best != null) break
        }

        // 3. Ничего точного — лучшее из YouTube Music
        if (best == null) best = bestMatch(loose, song, requireTitle = false)
        val found = best ?: return if (isReachable) Result.Missing else Result.Offline
        return Result.Found(Pair(found.id, if (found.seconds > 0) found.seconds else song.seconds))
    }

    private suspend fun length(song: Song): Int? {
        val found = if (song.id.all(Char::isDigit) && Apple.isOpen) Apple.song(song.id) else null
        return (found ?: Deezer.songs("${SongText.primaryArtist(song.artist)} ${SongText.cleanTitle(song.title)}", 5)?.firstOrNull { it.key == song.key })?.seconds?.takeIf { it > 0 }
    }

    /**
     * Совпадают и название, и исполнитель. Из нескольких таких — ближайшая по длительности: «(Extended Mix)», «(Live)»
     * и клипы со вступлением иначе проходили бы как та же песня, и таймкоды текста расходились бы со звуком
     */
    fun strictMatch(candidates: List<Video>, song: Song): Video? {
        val wantedTitle = NameMatching.normalized(SongText.cleanTitle(song.title))
        val primary = SongText.primaryArtist(song.artist)
        val wantedArtist = NameMatching.normalized(primary)
        if (wantedTitle.isEmpty()) return null
        val matches = candidates.filter { video ->
            // Живая запись, ускоренная версия, караоке и т. п. — не та песня
            if (isOther(video, song)) return@filter false
            val shown = video.display
            val title = NameMatching.normalized(SongText.cleanTitle(shown.title))
            val names = "${shown.artist} ${video.channel} ${video.title}"
            val artist = NameMatching.normalized(names)
            val isTitle = title.isNotEmpty() && (title == wantedTitle || title.startsWith(wantedTitle) || wantedTitle.startsWith(title) ||
                wantedTitle in NameMatching.normalized(video.title)) ||
                NameMatching.titlesAlike(shown.title, song.title) || NameMatching.titlesAlike(video.title, song.title)
            isTitle && (wantedArtist.isEmpty() || wantedArtist in artist || NameMatching.mentions(names, primary))
        }
        // Ремикс, караоке и акустика — другая запись: берём, только если самой песни нет
        val marks = TrackQuality.recordingMarks(song.title)
        return closest(matches.filter { TrackQuality.recordingMarks(it.title) == marks }, song, wantedArtist) ?: closest(matches, song, wantedArtist)
    }

    private val voiceless = setOf("karaoke", "караоке", "минус", "instrumental", "инструментал")

    /** Не та запись: живая, ускоренная — или вовсе без голоса, если об этом не просили */
    private fun isOther(video: Video, song: Song) = TrackQuality.introducesJunk(video.title, song.title) ||
        (TrackQuality.recordingMarks(video.title) - TrackQuality.recordingMarks(song.title)).any { it in voiceless }

    private fun closest(matches: List<Video>, song: Song, artist: String): Video? {
        if (song.seconds <= 0) return matches.firstOrNull { isOfficial(it, artist) } ?: matches.firstOrNull()
        fun gap(video: Video) = if (video.seconds > 0) abs(video.seconds - song.seconds) else 15
        // Почти та же длина — та же запись; иначе — с официального канала, если не сильно длиннее или короче;
        // сильно другая длина (часовой повтор, отрывок, концертная версия) — не берём совсем
        matches.filter { gap(it) <= 4 }.minByOrNull(::gap)?.let { return it }
        val near = matches.filter { gap(it) <= 25 }
        return near.firstOrNull { isOfficial(it, artist) } ?: near.firstOrNull() ?: matches.firstOrNull { gap(it) <= TrackQuality.allowedGap(song.seconds) }
    }

    /** Канал исполнителя, «… - Topic» (официальный звук YouTube) или VEVO */
    private fun isOfficial(video: Video, artist: String): Boolean {
        val channel = video.channel.lower()
        return channel.endsWith("- topic") || "vevo" in channel || (artist.isNotEmpty() && artist in NameMatching.normalized(video.channel))
    }

    /** Совпадает название (с точностью до «feat.» и ремастеров) и исполнитель; иначе — почти та же длина */
    fun bestMatch(all: List<Video>, song: Song, requireTitle: Boolean): Video? {
        fun gap(video: Video): Int? = if (song.seconds > 0 && video.seconds > 0) abs(video.seconds - song.seconds) else null
        // Каверы, караоке, живые записи и ролики совсем другой длины не рассматриваем
        val candidates = all.filter { !isOther(it, song) && (gap(it) ?: 0) <= TrackQuality.allowedGap(song.seconds) }
        val wantedTitle = NameMatching.normalized(SongText.cleanTitle(song.title))
        val primary = SongText.primaryArtist(song.artist)
        val wantedArtist = NameMatching.normalized(primary)
        fun isTitle(video: Video): Boolean {
            val title = NameMatching.normalized(SongText.cleanTitle(video.display.title))
            if (title.isEmpty() || wantedTitle.isEmpty()) return false
            return title.startsWith(wantedTitle) || wantedTitle.startsWith(title) || NameMatching.titlesAlike(video.display.title, song.title)
        }
        fun isArtist(video: Video): Boolean {
            val names = "${video.display.artist} ${video.channel}"
            return wantedArtist.isEmpty() || wantedArtist in NameMatching.normalized(names) || NameMatching.mentions(names, primary)
        }
        // Похожее название у другого исполнителя («Не виновен, но прости») берём, только если совпадает длина
        val titled = candidates.firstOrNull { isTitle(it) && isArtist(it) && (gap(it) ?: 0) <= 20 }
            ?: candidates.firstOrNull { isTitle(it) && isArtist(it) }
            ?: candidates.firstOrNull { isTitle(it) && (gap(it) ?: 99) <= 5 }
        // Название другое (перевод, транслит) — только при совпадении длины до 3 секунд
        return if (requireTitle) titled else titled ?: candidates.firstOrNull { (gap(it) ?: 99) <= 3 }
    }
}

/** Ссылка на звук ролика: из запомненных, быстрым путём или запасным */
object StreamFinder {
    private class Kept(val stream: Stream, val at: Long)

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default + Core.safety)
    private val kept = ConcurrentHashMap<String, Kept>()
    private val requests = ConcurrentHashMap<String, Deferred<Stream?>>()
    private const val KEEP = 3600_000L

    fun known(videoId: String): Stream? = kept[videoId]?.takeIf { Core.now() - it.at < KEEP }?.stream
    /** YouTube отказал по этой ссылке: следующую берём заново и ходим за ней и за звуком одним путём */
    fun forget(videoId: String) { kept.remove(videoId); Http.stayOnePath() }

    /** В проверках звук отдаёт свой сервер: серверам GitHub YouTube его почти всегда не даёт */
    var stand: ((videoId: String) -> Stream?)? = null

    /** На один ролик — один запрос, сколько бы мест его ни ждали */
    suspend fun stream(videoId: String): Stream? {
        stand?.let { return it(videoId) }
        known(videoId)?.let { return it }
        return requests.getOrPut(videoId) {
            scope.async {
                try {
                    (YouTubeLinks.stream(videoId) ?: fallback(videoId))?.also { kept[videoId] = Kept(it, Core.now()) }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    Core.log("Звук $videoId: $e")
                    null
                } finally {
                    requests.remove(videoId)
                }
            }
        }.await()
    }

    /** Ролик песни и ссылка на его звук. Не вышло с этим роликом — другая загрузка той же песни */
    data class Sound(val videoId: String, val seconds: Int, val stream: Stream)

    suspend fun sound(song: Song): kotlin.Result<Sound> {
        var problem = "Такой песни на YouTube не нашлось"
        repeat(3) {
            val pair = when (val found = SoundFinder.find(song)) {
                is SoundFinder.Result.Found -> found.pair
                SoundFinder.Result.Missing -> return kotlin.Result.failure(SoundException(problem, isOffline = false))
                // Поиск не ответил, а сам YouTube открывается — это отказ, а не обрыв: ждать интернета бесполезно
                SoundFinder.Result.Offline -> return kotlin.Result.failure(if (YouTube.isReachable()) refused() else SoundException("YouTube не отвечает — проверьте интернет", isOffline = true))
            }
            stream(pair.videoId)?.let { return kotlin.Result.success(Sound(pair.videoId, it.seconds ?: pair.seconds, it)) }
            val reason = YouTubeLinks.reasons[pair.videoId] ?: ""
            if (reason == YouTubeLinks.OFFLINE) return kotlin.Result.failure(SoundException("Нет связи с YouTube", isOffline = true))
            // «Подтвердите, что вы не бот» или отказ вместо ответа — это всему адресу: другие ролики ответят так же, искать их незачем
            if (reason.startsWith("LOGIN_REQUIRED") || reason.startsWith("HTTP ")) return kotlin.Result.failure(refused())
            // Не готова программа плеера — ролик ни при чём: другой ответит так же, а этот ещё пригодится
            if (reason.startsWith(YouTubeLinks.NOT_READY)) return kotlin.Result.failure(SoundException("Не получилось подготовить YouTube. Почему — покажет «Проверка звука» в настройках", isOffline = false, isRefused = true, isUnprepared = true))
            problem = explain(reason)
            SoundFinder.forget(song, pair.videoId)
        }
        return kotlin.Result.failure(SoundException(problem, isOffline = false))
    }

    private fun refused() = SoundException("YouTube не отдаёт песни этой сети. Подключите другую сеть или смените сервер VPN", isOffline = false, isRefused = true)

    private fun explain(reason: String): String = when {
        reason.startsWith("UNPLAYABLE") || reason.startsWith("ERROR") -> "YouTube не отдаёт эту песню в вашей стране"
        reason.startsWith("AGE") -> "YouTube отдаёт эту песню только после входа"
        reason.startsWith("PRIVATE") -> "Автор закрыл ролик с этой песней"
        else -> "Не получилось открыть звук"
    }

    // MARK: Запасной путь — короткий ответ `player` с прямой ссылкой, без программы плеера

    private class Client(val name: String, val id: Int, val version: String, val userAgent: String, val extra: Map<String, String>)

    /** IOS — первым: у ANDROID_VR googlevideo часто отдаёт только первый мегабайт */
    private val clients = listOf(
        Client(
            "IOS", 5, "20.10.4", "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
            mapOf("deviceMake" to "Apple", "deviceModel" to "iPhone16,2", "osName" to "iPhone", "osVersion" to "18.3.2.22D82"),
        ),
        Client(
            "ANDROID_VR", 28, "1.65.10", "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
            mapOf("androidSdkVersion" to "32", "deviceMake" to "Oculus", "deviceModel" to "Quest 3", "osName" to "Android", "osVersion" to "12L"),
        ),
    )
    private var failures = 0
    private var pausedUntil = 0L
    private var pause = 1800_000L

    private suspend fun fallback(videoId: String): Stream? {
        // Отказ всему адресу или удалённый ролик другим вопросом не исправить
        val reason = YouTubeLinks.reasons[videoId] ?: ""
        if (listOf("LOGIN_REQUIRED", "HTTP 403", "HTTP 429", "UNPLAYABLE", "ERROR", "AGE", "PRIVATE").any(reason::startsWith) || Core.now() < pausedUntil) return null
        for (client in clients) {
            val stream = request(videoId, client) ?: continue
            if (!isServedWhole(stream)) { YouTubeLinks.reasons[videoId] = "googlevideo отдаёт только начало песни"; continue }
            failures = 0
            pause = 1800_000L
            return stream
        }
        failures += 1
        if (failures >= 3) {
            failures = 0
            pausedUntil = Core.now() + pause
            pause = minOf(pause * 2, 6 * 3600_000L)
        }
        return null
    }

    private suspend fun request(videoId: String, client: Client): Stream? {
        val body = buildJsonObject {
            putJsonObject("context") {
                putJsonObject("client") {
                    put("clientName", client.name); put("clientVersion", client.version); put("hl", "en"); put("gl", "US")
                    for ((key, value) in client.extra) put(key, value)
                }
            }
            put("videoId", videoId); put("contentCheckOk", true); put("racyCheckOk", true)
        }
        val headers = buildMap {
            put("User-Agent", client.userAgent); put("X-YouTube-Client-Name", client.id.toString()); put("X-YouTube-Client-Version", client.version)
            YouTube.visitorData?.let { put("X-Goog-Visitor-Id", it) }
        }
        val answer = Http.post("https://www.youtube.com/youtubei/v1/player?prettyPrint=false", body.toString(), headers, 10_000)
        val root: JsonElement = answer.json?.takeIf { answer.status == 200 } ?: return null
        YouTubeLinks.refusal(root["playabilityStatus"])?.let { reason ->
            YouTubeLinks.reasons[videoId] = reason
            // YouTube мог пометить именно наш идентификатор посетителя — дальше обходимся без него
            if (reason.startsWith("LOGIN_REQUIRED")) YouTube.visitorData = null
            return null
        }
        if (root["videoDetails"]["videoId"].str?.let { it != videoId } == true) return null
        val format = YouTubeLinks.pickFormat(root["streamingData"]) ?: return null
        val url = format["url"].str ?: return null
        return Stream(
            url, format["mimeType"].str ?: "audio/mp4", format["bitrate"].int ?: 0, format["contentLength"].long,
            root["videoDetails"]["lengthSeconds"].int, format["loudnessDb"].double ?: root["playerConfig"]["audioConfig"]["loudnessDb"].double,
        )
    }

    /** По таким ссылкам часто отдаётся только первый мегабайт: трек оборвётся, поэтому проверяем заранее */
    private suspend fun isServedWhole(stream: Stream): Boolean {
        val offset = 1_572_864L
        if ((stream.length ?: Long.MAX_VALUE) <= offset) return true
        val status = Http.get(stream.url, mapOf("Range" to "bytes=$offset-${offset + 1}"), 10_000).status
        return status == 206 || status == 200
    }
}

/** Песня не далась. `isRefused` — дело не в ней: YouTube отказал всей сети или (`isUnprepared`) не готова программа плеера */
class SoundException(message: String, val isOffline: Boolean, val isRefused: Boolean = false, val isUnprepared: Boolean = false) : Exception(message)

/** Ответ вовремя или никакого: зависший запрос не должен останавливать всё остальное */
suspend fun <T> withDeadline(ms: Long, work: suspend () -> T?): T? = kotlinx.coroutines.withTimeoutOrNull(ms) { work() }
