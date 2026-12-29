package com.samvel.cloudmusicplayer.core

import java.io.IOException
import java.net.Inet4Address
import java.net.InetAddress
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonElement
import okhttp3.Call
import okhttp3.Callback
import okhttp3.ConnectionPool
import okhttp3.Dispatcher
import okhttp3.Dns
import okhttp3.HttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response

/** Сеть. Каждый запрос — со сроком: запрос без срока однажды не ответил, и радио молча ждало его вечно */
object Http {
    val client: OkHttpClient by lazy {
        OkHttpClient.Builder()
            .dispatcher(Dispatcher().apply { maxRequestsPerHost = 12 })
            .connectTimeout(10, TimeUnit.SECONDS)
            .readTimeout(15, TimeUnit.SECONDS)
            .writeTimeout(15, TimeUnit.SECONDS)
            .retryOnConnectionFailure(true)
            .dns(path)
            .build()
    }

    /**
     * Ответа, которого ждут долго, — от ИИ или «есть новое?» от сервера аккаунтов. Соединение откликается каждые десять секунд:
     * сеть сменилась или компьютер спал — это видно сразу, а не в конце ожидания
     */
    private val patient by lazy { client.newBuilder().connectionPool(ConnectionPool()).pingInterval(10, TimeUnit.SECONDS).build() }

    /**
     * Ссылка на звук привязана к адресу, с которого её попросили. У телефона их бывает два, IPv4 и IPv6: попросил с одного,
     * пошёл за песней с другого — отказ. После первого отказа к YouTube ходим только по IPv4, если он есть
     */
    class OnePath(private val system: Dns = Dns.SYSTEM) : Dns {
        @Volatile var isOn = false

        override fun lookup(hostname: String): List<InetAddress> {
            val all = system.lookup(hostname)
            return if (isOn && hosts.any(hostname::endsWith)) all.filterIsInstance<Inet4Address>().ifEmpty { all } else all
        }

        private companion object { val hosts = listOf("youtube.com", "googleapis.com", "googlevideo.com") }
    }

    private val path = OnePath()

    /** Звать не из главного потока: закрывает соединения, открытые прежним путём */
    fun stayOnePath() {
        if (path.isOn) return
        path.isOn = true
        client.connectionPool.evictAll()
        Core.log("Сеть: YouTube отказал — дальше к нему только по IPv4")
    }

    /** Код 0 — ответа не было */
    class Answer(val status: Int, val body: String) {
        val isOk get() = status in 200..299
        val json: JsonElement? by lazy { parseJson(body) }
    }

    suspend fun get(url: String, headers: Map<String, String> = emptyMap(), timeoutMs: Long = 12_000): Answer = send(url, null, headers, timeoutMs)

    suspend fun post(url: String, body: String, headers: Map<String, String> = emptyMap(), timeoutMs: Long = 12_000): Answer = send(url, body, headers, timeoutMs)

    /** Проверкам: ответить вместо сети, а если ответа нет (null) — придержать запрос, чтобы не засыпать сервис вопросами */
    var gate: (suspend (url: HttpUrl, body: String?) -> Answer?)? = null

    private val jsonType = "application/json".toMediaType()

    private suspend fun send(url: String, body: String?, headers: Map<String, String>, timeoutMs: Long): Answer = withContext(Dispatchers.IO) {
        try {
            val request = Request.Builder().url(url).apply { for ((name, value) in headers) header(name, value) }
                .apply { if (body != null) post(body.toByteArray().toRequestBody(jsonType)) }.build()
            gate?.invoke(request.url, body)?.let { return@withContext it }
            // Обычный клиент обрывает ответ, который молчит пятнадцать секунд
            val own = if (timeoutMs <= client.readTimeoutMillis) client else patient.newBuilder().readTimeout(timeoutMs, TimeUnit.MILLISECONDS).build()
            val call = own.newCall(request)
            call.timeout().timeout(timeoutMs, TimeUnit.MILLISECONDS)
            call.await().use { Answer(it.code, it.body.string()) }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            // Обрыв связи, а ещё — адрес или ключ с буквами, которые в запрос не вставить
            Core.log("Сеть: ${url.substringAfter("//").substringBefore('/')} — ${if (e is IOException) e.message ?: e.javaClass.simpleName else e.javaClass.simpleName}")
            Answer(0, "")
        }
    }
}

suspend fun Call.await(): Response = suspendCancellableCoroutine { continuation ->
    continuation.invokeOnCancellation { runCatching { cancel() } }
    enqueue(object : Callback {
        override fun onFailure(call: Call, e: IOException) {
            if (!continuation.isCancelled) continuation.resumeWithException(e)
        }

        override fun onResponse(call: Call, response: Response) {
            if (continuation.isActive) continuation.resume(response) else response.close()
        }
    })
}

fun String.urlEncoded(): String = java.net.URLEncoder.encode(this, "UTF-8").replace("+", "%20")
