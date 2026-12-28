package com.samvel.cloudmusicplayer.core

import java.io.IOException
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
import okhttp3.Dispatcher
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
            .build()
    }

    /** Код 0 — ответа не было */
    class Answer(val status: Int, val body: String) {
        val isOk get() = status in 200..299
        val json: JsonElement? by lazy { parseJson(body) }
    }

    suspend fun get(url: String, headers: Map<String, String> = emptyMap(), timeoutMs: Long = 12_000): Answer =
        send(url, headers, timeoutMs) { this }

    suspend fun post(url: String, body: String, headers: Map<String, String> = emptyMap(), timeoutMs: Long = 12_000): Answer =
        send(url, headers, timeoutMs) { post(body.toByteArray().toRequestBody(jsonType)) }

    /** Проверкам: придержать запрос к этому адресу, чтобы не засыпать сервис вопросами */
    var gate: (suspend (host: String) -> Unit)? = null

    private val jsonType = "application/json".toMediaType()

    private suspend fun send(url: String, headers: Map<String, String>, timeoutMs: Long, fill: Request.Builder.() -> Request.Builder): Answer = withContext(Dispatchers.IO) {
        try {
            val request = Request.Builder().url(url).apply { for ((name, value) in headers) header(name, value) }.fill().build()
            gate?.invoke(request.url.host)
            val call = client.newCall(request)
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
