package com.samvel.cloudmusicplayer.core

import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

/** Ссылка на звук и то, что YouTube о нём сообщил */
data class Stream(
    val url: String,
    val mime: String,
    val bitrate: Int,
    /** Размер файла, байт */
    val length: Long?,
    val seconds: Int?,
    /** Насколько запись громче обычного, дБ: по нему выравнивается громкость */
    val loudness: Double?,
) {
    val isOpus get() = "webm" in mime
}

/**
 * Быстрые ссылки на звук YouTube.
 *
 * Чтобы получить рабочую ссылку, нужна программа плеера YouTube (~2,5 МБ JavaScript): она одна на все песни и меняется
 * раз в несколько дней. Поэтому она готовится один раз и запоминается — в памяти и на диске; на каждую следующую
 * песню остаётся один запрос и расшифровка за единицы миллисекунд. Разбор — скрипты yt-dlp/ejs
 * (Meriyah + astring), те же, что в версии для iPhone, но видят они не всю программу: см. `PlayerProgram`.
 */
object YouTubeLinks {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default + Core.safety)

    private class Program(val timestamp: Int, val visitorData: String, val preparedAt: Long, val session: JsSession)

    @Serializable
    private data class Saved(val timestamp: Int, val visitorData: String, val preparedAt: Long)

    @Volatile private var program: Program? = null
    private val loading = Mutex()
    private var loader: Deferred<Program>? = null
    private var refresh: Deferred<Unit>? = null
    /** Подготовка не удалась — до этого времени не пробуем снова */
    private var retryAfter = 0L
    /** Разные видео подряд не сыграли — похоже, программа плеера сменилась */
    private val failures = ArrayDeque<String>()
    /** Почему ссылка не получена: номер ролика → причина */
    val reasons = ConcurrentHashMap<String, String>()
    /** Так начинается причина, в которой ролик не виноват */
    const val NOT_READY = "Программа плеера не готова:"
    const val OFFLINE = "нет связи"
    private class Offline : Exception(OFFLINE)

    private val stages = MutableStateFlow<String?>(null)
    /** Чем занята подготовка программы плеера: в первый раз это заметно, и ожидание должно быть видно */
    val stage: StateFlow<String?> = stages.asStateFlow()
    /** Чем кончилась последняя подготовка: null — получилась */
    @Volatile var problem: String? = null
        private set

    private const val STALE = 12 * 3600_000L
    private const val KEEP = 14 * 24 * 3600_000L
    private const val PATIENCE = 180_000L
    private const val META = "YouTubeProgram.json"
    private const val CODE = "YouTubeProgram.js"

    /** Подготовить программу заранее — чтобы первая песня не ждала. `isUrgent` — попросил человек: недавняя неудача не в счёт */
    suspend fun warmUp(isUrgent: Boolean = false) {
        if (isUrgent) retryAfter = 0
        runCatching { ensureLoaded() }.onFailure { Core.log("Ссылки YouTube: ${it.message}") }
    }

    val isReady: Boolean get() = program != null

    /** Нехватка памяти: разобранная программа занимает десятки мегабайт. С диска она вернётся за доли секунды */
    fun releaseMemory() {
        program?.session?.close()
        program = null
    }

    /** Ссылка не сработала, и YouTube правда ответил 403. Повторилось на трёх разных песнях — программа устарела */
    suspend fun reportRefusal(videoId: String) {
        val isOutdated = synchronized(failures) {
            failures.addLast(videoId)
            while (failures.size > 6) failures.removeFirst()
            failures.toSet().size >= 3
        }
        if (!isOutdated) return
        Core.log("Ссылки YouTube: программа плеера перестала подходить — забываем её")
        loading.withLock { forget() }
    }

    private fun forget() {
        releaseMemory()
        synchronized(failures) { failures.clear() }
        Core.files.delete(META, cache = true)
        Core.files.delete(CODE, cache = true)
    }

    private suspend fun ensureLoaded(): Program {
        program?.let { ready ->
            if (Core.now() - ready.preparedAt > STALE && refresh?.isActive != true && Core.now() >= retryAfter) {
                // Не ждём обновления — текущая программа ещё может работать, просто готовим свежую на будущее
                refresh = scope.async {
                    delay(15_000)
                    runCatching { prepareFresh() }
                        .onSuccess { fresh -> releaseMemory(); program = fresh; synchronized(failures) { failures.clear() } }
                        .onFailure { retryAfter = Core.now() + 600_000 }
                    stages.value = null
                    Unit
                }
            }
            return ready
        }
        return loading.withLock {
            program?.let { return it }
            if (Core.now() < retryAfter) error(problem ?: "подготовка недавно не удалась")
            // Готовится сама по себе: на медленном телефоне песня устанет ждать раньше, а сделанное пропасть не должно
            loader?.takeIf { it.isActive } ?: scope.async {
                try {
                    program ?: (readDisk() ?: prepareFresh()).also { program = it; problem = null }
                } catch (e: Exception) {
                    problem = e.message ?: e.javaClass.simpleName
                    // Нет связи — не наша неудача: появится, и попробуем сразу
                    if (e !is Offline) retryAfter = Core.now() + 60_000
                    throw e
                } finally {
                    stages.value = null
                }
            }.also { loader = it }
        }.await()
    }

    // MARK: Вход

    /** Ссылка на звук за один короткий запрос; null — не вышло, причина в `reasons` */
    suspend fun stream(videoId: String, timeoutMs: Long = 25_000): Stream? {
        // Первая подготовка на медленной магнитоле — дело не секунд, а минуты: пока она идёт, песня ждёт, а не сдаётся
        if (program == null) try {
            withTimeoutOrNull(PATIENCE) { ensureLoaded() } ?: return null.also { reasons[videoId] = "$NOT_READY слишком долго" }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            reasons[videoId] = if (e is Offline) OFFLINE else "$NOT_READY ${e.message}"
            return null
        }
        return withTimeoutOrNull(timeoutMs) { ask(videoId) }
    }

    private suspend fun ask(videoId: String): Stream? {
        // Второй заход — если система закрыла исполнителя JavaScript: телефону не хватило памяти. Новый открывается за доли секунды
        for (attempt in 0 until 2) {
            var ready: Program? = null
            val answer = try {
                ready = ensureLoaded()
                bestAnswer(videoId, ready) ?: return null
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Core.log("Ссылки YouTube: ${e.message}")
                reasons[videoId] = if (e is Offline) OFFLINE else "$NOT_READY ${e.message}"
                if (ready == null) return null
                if (program === ready) releaseMemory()
                continue
            }
            val wait = answer.availableAt - Core.now()
            if (wait > 12_000) { reasons[videoId] = "YouTube отдаёт звук только после рекламы"; return null }
            if (wait > 0) delay(wait)
            reasons.remove(videoId)
            return answer.stream
        }
        return null
    }

    // MARK: Запрос и выбор дорожки

    private class Answer(val stream: Stream, val availableAt: Long)

    private class Client(val name: String, val id: Int, val version: String, val userAgent: String, val extra: Map<String, String>)

    private val tv = Client(
        "TVHTML5", 7, "5.20260707",
        "Mozilla/5.0 (SMART-TV; Linux; Tizen 2.4.0) AppleWebKit/538.1 (KHTML, like Gecko) Version/2.4.0 TV Safari/538.1",
        mapOf("deviceMake" to "Samsung", "deviceModel" to "UKS9800", "osName" to "Tizen", "osVersion" to "2.4.0"),
    )
    private val vision = Client(
        "VISIONOS", 101, "1.02",
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
        mapOf("deviceMake" to "Apple", "deviceModel" to "RealityDevice17,1", "osName" to "visionOS", "osVersion" to "26.5.23O471"),
    )

    /** Клиент телевизора почти всегда отвечает без рекламы и сразу целиком; второй — запасной */
    private suspend fun bestAnswer(videoId: String, program: Program): Answer? {
        val first = request(videoId, tv, program)
        if (first != null && first.availableAt - Core.now() <= 1_500) return first
        val second = request(videoId, vision, program)
        return listOfNotNull(first, second).minByOrNull { it.availableAt }
    }

    private val adult = Regex("your age|age.restricted|inappropriate", RegexOption.IGNORE_CASE)

    /**
     * Почему YouTube не отдаёт ролик; null — отдаёт. «Войдите» он говорит и всему адресу («подтвердите, что вы не бот»),
     * и про один ролик — для взрослых или закрытый автором. Путать нельзя: из-за одной такой песни радио замолкало
     */
    fun refusal(answer: JsonElement?): String? {
        val status = answer["status"].str
        if (status == "OK") return null
        val text = answer["reason"].str ?: ""
        val kind = when {
            status != "LOGIN_REQUIRED" -> status
            answer["desktopLegacyAgeGateReason"].int != null || adult.containsMatchIn(text) -> "AGE"
            "private" in text.lowercase() -> "PRIVATE"
            else -> status
        }
        return "$kind: $text"
    }

    private suspend fun request(videoId: String, client: Client, program: Program): Answer? {
        val body = buildJsonObject {
            putJsonObject("context") {
                putJsonObject("client") {
                    put("clientName", client.name)
                    put("clientVersion", client.version)
                    for ((key, value) in client.extra) put(key, value)
                }
            }
            put("videoId", videoId)
            putJsonObject("playbackContext") {
                putJsonObject("contentPlaybackContext") {
                    put("html5Preference", "HTML5_PREF_WANTS")
                    put("signatureTimestamp", program.timestamp)
                }
            }
            put("contentCheckOk", true)
            put("racyCheckOk", true)
        }
        val answer = Http.post(
            "https://www.youtube.com/youtubei/v1/player?prettyPrint=false", body.toString(),
            mapOf(
                "User-Agent" to client.userAgent, "Accept-Language" to "en-US,en",
                "X-Goog-Visitor-Id" to program.visitorData, "Origin" to "https://www.youtube.com",
                "X-YouTube-Client-Version" to client.version, "X-YouTube-Client-Name" to client.id.toString(),
            ), 8_000,
        )
        val root = answer.json.takeIf { answer.status == 200 }
        if (root == null) {
            reasons[videoId] = if (answer.status == 0) OFFLINE else "HTTP ${answer.status}"
            return null
        }
        refusal(root["playabilityStatus"])?.let { reason ->
            reasons[videoId] = reason
            Core.log("Ссылки YouTube: ${client.name} → $reason ($videoId)")
            return null
        }
        val returned = root["videoDetails"]["videoId"].str
        if (returned != null && returned != videoId) return null

        val format = pickFormat(root["streamingData"])
        if (format == null) {
            reasons[videoId] = "YouTube не дал ссылок на звук"
            return null
        }
        val url = solvedUrl(format, program.session)
        if (url == null) {
            reasons[videoId] = "не удалось подписать ссылку"
            return null
        }
        val stream = Stream(
            url, format["mimeType"].str ?: "audio/mp4", format["bitrate"].int ?: 0,
            format["contentLength"].long, root["videoDetails"]["lengthSeconds"].int,
            format["loudnessDb"].double ?: root["playerConfig"]["audioConfig"]["loudnessDb"].double,
        )
        return Answer(stream, Core.now() + prerollMs(root))
    }

    /** Лучшая звуковая дорожка; автоматический перевод не берём. Настройка «Экономить трафик» выбирает самую лёгкую из внятных */
    fun pickFormat(streaming: JsonElement?): JsonElement? {
        fun isOpen(format: JsonElement) = format["drmFamilies"].list.isEmpty() && (format["url"] != null || format["signatureCipher"] != null)
        val audio = streaming["adaptiveFormats"].list.filter { format ->
            val mime = format["mimeType"].str ?: ""
            (mime.startsWith("audio/mp4") || mime.startsWith("audio/webm")) && isOpen(format) &&
                format["audioTrack"]["displayName"].str?.lower()?.endsWith("original") != false
        }
            .let { all -> if (Core.hasOpus()) all else all.filter { (it["mimeType"].str ?: "").startsWith("audio/mp4") }.ifEmpty { all } }
        val bitrate = { format: JsonElement -> format["bitrate"].int ?: 0 }
        if (Core.prefs.bool(SAVE_TRAFFIC, false)) audio.filter { bitrate(it) >= 45_000 }.minByOrNull(bitrate)?.let { return it }
        return audio.maxByOrNull(bitrate)
            ?: streaming["formats"].list.filter { (it["mimeType"].str ?: "").startsWith("video/mp4") && isOpen(it) }.minByOrNull(bitrate)
    }

    const val SAVE_TRAFFIC = "saveTraffic"

    // MARK: Реклама перед песней: ссылку до её конца не открыть, и это не обходится, а честно пережидается

    private fun prerollMs(root: JsonElement): Long {
        val ads = mutableListOf<JsonElement>()
        for (slot in root["adSlots"].list) {
            val renderer = slot["adSlotRenderer"]
            if (renderer["adSlotMetadata"]["triggerEvent"].str == "SLOT_TRIGGER_EVENT_BEFORE_CONTENT") {
                renderer["fulfillmentContent"]["fulfilledLayout"]?.walk { node -> node["instreamVideoAdRenderer"]?.let { ads += it; true } ?: false }
            }
        }
        for (placement in root["adPlacements"].list) {
            val renderer = placement["adPlacementRenderer"]
            if (renderer["config"]["adPlacementConfig"]["kind"].str == "AD_PLACEMENT_KIND_START") {
                renderer["renderer"]?.walk { node -> node["instreamVideoAdRenderer"]?.let { ads += it; true } ?: false }
            }
        }
        return ads.sumOf { ad ->
            ad["skipOffsetMilliseconds"].long
                ?: ((parseQuery(ad["playerVars"].str ?: "")["length_seconds"]?.toDoubleOrNull() ?: 0.0) * 1000).toLong()
        }
    }

    // MARK: Подпись ссылки

    private suspend fun solvedUrl(format: JsonElement, session: JsSession): String? {
        val direct = format["url"].str
        if (direct != null) return withN(direct, session)
        val parts = parseQuery(format["signatureCipher"].str ?: return null)
        val url = withN(parts["url"] ?: return null, session) ?: return null
        val signature = solve(session, null, parts["s"] ?: return null).second?.takeIf { it.isNotEmpty() } ?: return null
        return "$url&${parts["sp"] ?: "signature"}=${signature.urlEncoded()}"
    }

    private val nParameter = Regex("""([?&]n=)([^&]+)""")

    /** Расшифровывает «n»: без него googlevideo режет скорость или отвечает 403 */
    private suspend fun withN(url: String, session: JsSession): String? {
        val match = nParameter.find(url) ?: return url
        val wanted = java.net.URLDecoder.decode(match.groupValues[2], "UTF-8")
        val solved = solve(session, wanted, null).first?.takeIf { it.isNotEmpty() && wanted !in it } ?: return null
        return url.replaceRange(match.range, match.groupValues[1] + solved.urlEncoded())
    }

    /** Вход и вызов — одно целое: без замка две песни сразу получили бы подписи друг друга */
    private val solving = Mutex()

    private suspend fun solve(session: JsSession, n: String?, sig: String?): Pair<String?, String?> = solving.withLock {
        val input = buildJsonObject { n?.let { put("n", it) }; sig?.let { put("sig", it) } }
        session.set("__ytIn", input.toString())
        val answer = session.eval(
            """
            (function () {
              const i = JSON.parse(__ytIn), o = {};
              try { if (i.n !== undefined) o.n = __ytSolver.n(i.n); } catch (e) {}
              try { if (i.sig !== undefined) o.sig = __ytSolver.sig(i.sig); } catch (e) {}
              return JSON.stringify(o);
            })()
            """.trimIndent(),
        )
        val root = answer?.let(::parseJson)
        root["n"].str to root["sig"].str
    }

    private fun parseQuery(query: String): Map<String, String> =
        "https://x/?$query".toHttpUrlOrNull()?.let { url -> url.queryParameterNames.associateWith { url.queryParameter(it) ?: "" } } ?: emptyMap()

    // MARK: Подготовка программы плеера (редко — раз в несколько дней)

    private suspend fun prepareFresh(): Program {
        val started = Core.now()
        stages.value = "Открываю YouTube"
        // Подойдёт любое видео — нужны только адрес программы плеера и идентификатор посетителя
        val page = Http.get(
            "https://www.youtube.com/watch?v=jNQXAC9IVRw&bpctr=9999999999&has_verified=1",
            mapOf("User-Agent" to "Mozilla/5.0", "Accept-Language" to "en-US,en"), 20_000,
        )
        if (page.status == 0) throw Offline()
        val html = page.body
        val visitorData = first(""""VISITOR_DATA":"([^"]+)"""", html) ?: YouTube.visitorData ?: ""
        val path = first(""""PLAYER_JS_URL"\s*:\s*"(/s/player/[\w./-]+\.js)"""", html)
            ?: first("""(/s/player/[A-Za-z0-9_]+/[\w./-]+/(?:base|tv-player-[\w-]+)\.js)""", html)
            ?: widgetPath() ?: error("не нашли адрес программы плеера (${page.status})")
        val playerId = first("""/s/player/([A-Za-z0-9_]+)/""", path) ?: error("не нашли номер программы плеера")
        val variant = playerVariant(playerId, path.substringAfter("/s/player/$playerId"), html)

        stages.value = "Скачиваю программу плеера"
        val script = Http.get("https://www.youtube.com/s/player/$playerId$variant", timeoutMs = 90_000)
        if (script.status == 0) throw Offline()
        if (!script.isOk) error("программа плеера не скачалась (${script.status})")
        // Номер версии программы: без него YouTube выдаст ссылки под другую программу, и подписи не подойдут
        val timestamp = first("""(?:signatureTimestamp|sts)\s*:\s*([0-9]{5,8})""", script.body)?.toIntOrNull() ?: error("не нашли версию программы плеера")

        val downloaded = Core.now()
        stages.value = "Готовлю программу плеера"
        val (prepared, session) = solver(script.body)
        val ready = Program(timestamp, visitorData, Core.now(), session)
        Core.files.write(CODE, prepared, cache = true)
        Core.files.write(META, json.encodeToString(Saved.serializer(), Saved(timestamp, visitorData, ready.preparedAt)), cache = true)
        Core.log("Ссылки YouTube: программа плеера $playerId готова за ${seconds(Core.now() - started)} с, из них разбор ${seconds(ready.preparedAt - downloaded)} с")
        return ready
    }

    /**
     * Страница ролика открывается не всем: в странах ЕС вместо неё приходит вопрос о cookie. Номер той же программы есть и в открытом
     * скрипте, которым чужие сайты ставят к себе плеер YouTube, — там ни о чём не спрашивают
     */
    private suspend fun widgetPath(): String? =
        first("""/s\\?/player\\?/([A-Za-z0-9_]+)\\?/""", Http.get("https://www.youtube.com/iframe_api", mapOf("User-Agent" to "Mozilla/5.0"), 10_000).body)
            ?.let { "/s/player/$it/player_ias.vflset/en_US/base.js" }

    private fun seconds(ms: Long) = ms / 100 / 10.0

    private suspend fun readDisk(): Program? {
        val saved = Core.files.read(META, cache = true)?.let { runCatching { json.decodeFromString(Saved.serializer(), it) }.getOrNull() } ?: return null
        if (Core.now() - saved.preparedAt > KEEP) return null
        val code = Core.files.read(CODE, cache = true)?.takeIf { it.isNotEmpty() } ?: return null
        stages.value = "Готовлю программу плеера"
        val session = try { openSolver(code) } catch (e: CancellationException) { throw e } catch (e: Exception) { return null }
        return Program(saved.timestamp, saved.visitorData, saved.preparedAt, session)
    }

    /** Совместимый вариант программы плеера: телевизорная короче и почти всегда подходит */
    private fun playerVariant(playerId: String, path: String, html: String): String {
        val tvPlayer = "/tv-player-ias.vflset/tv-player-ias.js"
        val tcl = if (playerId == "75013312") "/tv-player-ias-tcl.vflset/tv-player-ias-tcl.js" else "/player_ias_tcl.vflset/en_US/base.js"
        val sts = first(""""STS"\s*:\s*"?([0-9]+)"?\s*[,}]""", html)
        if (sts != null && (sts.toLongOrNull() ?: 0L) != 0L) {
            if (sts.length == 5) return tvPlayer
            return if (sts.length == 8 && sts.endsWith("001")) tcl else path
        }
        if (Regex("[_-]tcl[.-]").containsMatchIn(path)) return tcl
        return if (Regex("^/player_(?:ias|es6|embed|embed_es6)(?:_tcc|_tce)?\\.vflset/").containsMatchIn(path)) tvPlayer else path
    }

    private fun first(pattern: String, text: String): String? = Regex(pattern).find(text)?.groupValues?.get(1)

    // MARK: JavaScript

    private fun resource(name: String): String =
        YouTubeLinks::class.java.getResourceAsStream("/ejs/$name")?.use { it.readBytes().decodeToString() } ?: error("нет файла $name")

    private fun engine(): JsEngine = Core.js ?: error("нет исполнителя JavaScript")

    /** Проверкам: сразу разбирать программу целиком, не пробуя короткий путь */
    @Volatile var isThorough = false

    /** Готовый решатель и его текст. Сначала — коротким путём; не вышло — программа разбирается целиком: это долго, зато без догадок */
    internal suspend fun solver(script: String): Pair<String, JsSession> {
        if (!isThorough) try {
            PlayerProgram.of(script)?.let { program ->
                val prepared = program.solver(preprocess(program.sample)) ?: error("ответ не собрался")
                return prepared to openSolver(prepared)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Core.log("Программа плеера: коротким путём не вышло (${e.message}), разбираю целиком")
        }
        stages.value = "Разбираю программу плеера целиком"
        val prepared = preprocess(script)
        return prepared to openSolver(prepared)
    }

    /** Скрипты ejs: найти функции подписи и собрать программу, которая их отдаёт */
    internal suspend fun preprocess(script: String): String {
        val session = engine().open()
        try {
            session.eval(resource("shims.js") + "\n'ok'")
            session.eval(resource("lib.min.js") + "\n" + LIBRARY)
            // Запускать собранное ejs незачем: это сделает `openSolver`
            session.eval(resource("core.min.js") + "\n;globalThis.Function = () => () => {}; 'ok'")
            session.set("__ytPlayer", script)
            return session.eval("jsc.default({ type: 'player', player: __ytPlayer, requests: [], output_preprocessed: true }).preprocessed_player")
                ?.takeIf { it.isNotEmpty() } ?: error("не удалось разобрать программу плеера")
        } finally {
            session.close()
        }
    }

    /** astring дописывает текст к строке по кусочку, а QuickJS каждый раз копирует её всю — на мегабайтах это минуты. Поэтому куски копятся в списке */
    private val LIBRARY = """
        ;globalThis.require = (name) => name !== 'astring' ? lib.lib[name] : Object.assign({}, lib.lib.astring, {
          generate: (node, options) => {
            const parts = [];
            lib.lib.astring.generate(node, Object.assign({}, options, { output: { write: (text) => { parts.push(text); } } }));
            return parts.join('');
          },
        }); 'ok'
    """.trimIndent()

    /** Готовый решатель: программу остаётся один раз выполнить. Не подписывает пробную строку — не годится */
    private suspend fun openSolver(prepared: String): JsSession {
        val session = engine().open()
        try {
            session.eval(resource("shims.js") + "\n'ok'")
            session.eval("globalThis.__ytSolver = { n: null, sig: null }; (function (_result) {$prepared\n})(__ytSolver); 'ok'")
            val (n, sig) = solve(session, SAMPLE_N, SAMPLE_SIG)
            if (n == null || SAMPLE_N in n || sig.isNullOrEmpty()) error("программа плеера не подписывает ссылки")
            return session
        } catch (e: Exception) {
            session.close()
            throw e
        }
    }

    private const val SAMPLE_N = "ZdZIqFPQK-Ty8wId"
    private const val SAMPLE_SIG = "gN7a-hudCuAuPH6fByOk1_GNXN0yNMHShjZXS2VOgsEItAJz0tipeavEOmNdYN-wUtcEqD3bCXjc0iyKfAyZxCBGgIARwsSdQfJ2CJtt"

    fun warmUpInBackground() { scope.launch { warmUp() } }
}
