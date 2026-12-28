package com.samvel.cloudmusicplayer.phone

import android.annotation.SuppressLint
import android.content.Context
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.javascriptengine.IsolateStartupParameters
import androidx.javascriptengine.JavaScriptIsolate
import androidx.javascriptengine.JavaScriptSandbox
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.JsEngine
import com.samvel.cloudmusicplayer.core.JsSession
import com.samvel.cloudmusicplayer.core.str
import com.samvel.cloudmusicplayer.core.parseJson
import kotlin.coroutines.resume
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.guava.await
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonPrimitive

/**
 * JavaScript на телефоне. Сначала — отдельный изолированный V8 системы: он не занимает память приложения и не трогает
 * экран. На старых телефонах, где его нет, — невидимая страница WebView
 */
class PhoneJs(private val context: Context) : JsEngine {
    private var sandbox: JavaScriptSandbox? = null
    private val lock = Mutex()

    override suspend fun open(): JsSession {
        if (JavaScriptSandbox.isSupported()) {
            // Система могла закрыть прошлый V8 — тогда открываем новый
            for (attempt in 0 until 2) try {
                return Isolated(isolate(isFresh = attempt > 0))
            } catch (e: Exception) {
                Core.log("V8 не открылся: ${e.message}")
            }
        }
        return withContext(Dispatchers.Main) { Page(context).also { it.ready.await() } }
    }

    @SuppressLint("RequiresFeature") // Проверяется здесь же, списком
    private suspend fun isolate(isFresh: Boolean): JavaScriptIsolate = lock.withLock {
        if (isFresh) { runCatching { sandbox?.close() }; sandbox = null }
        val ready = sandbox ?: JavaScriptSandbox.createConnectedInstanceAsync(context).await().also { sandbox = it }
        val needed = listOf(JavaScriptSandbox.JS_FEATURE_PROMISE_RETURN, JavaScriptSandbox.JS_FEATURE_PROVIDE_CONSUME_ARRAY_BUFFER, JavaScriptSandbox.JS_FEATURE_EVALUATE_WITHOUT_TRANSACTION_LIMIT)
        check(needed.all(ready::isFeatureSupported)) { "системный WebView старый" }
        ready.createIsolate(IsolateStartupParameters().apply { maxEvaluationReturnSizeBytes = 64 shl 20 })
    }

    @SuppressLint("RequiresFeature") // Проверено перед созданием, в isolate()
    private class Isolated(private val isolate: JavaScriptIsolate) : JsSession {
        private var number = 0

        /** Текст идёт как UTF-16: в «голом» V8 нет TextDecoder, а так его собирает сам язык */
        override suspend fun set(name: String, value: String) {
            val data = "data${number++}"
            isolate.provideNamedData(data, value.toByteArray(Charsets.UTF_16LE))
            isolate.evaluateJavaScriptAsync(
                """android.consumeNamedDataAsArrayBuffer("$data").then((buffer) => {
                  const codes = new Uint16Array(buffer); const parts = [];
                  for (let i = 0; i < codes.length; i += 8192) parts.push(String.fromCharCode.apply(null, codes.subarray(i, i + 8192)));
                  globalThis["$name"] = parts.join(""); return "ok"; })""",
            ).await()
        }

        override suspend fun eval(code: String): String? = isolate.evaluateJavaScriptAsync(code).await()
        override fun close() { runCatching { isolate.close() } }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private class Page(context: Context) : JsSession {
        val ready = CompletableDeferred<Unit>()
        private val view = WebView(context).apply {
            settings.javaScriptEnabled = true
            // Страница пустая и без адреса: доступа к файлам и сети у кода нет
            settings.allowFileAccess = false
            settings.allowContentAccess = false
            settings.blockNetworkLoads = true
            webViewClient = object : WebViewClient() {
                override fun onPageFinished(view: WebView, url: String) { ready.complete(Unit) }
            }
            loadDataWithBaseURL(null, "<html></html>", "text/html", "utf-8", null)
        }

        override suspend fun set(name: String, value: String) {
            run("globalThis[${JsonPrimitive(name)}] = ${JsonPrimitive(value)}; 'ok'")
        }

        override suspend fun eval(code: String): String? = parseJson(run(code)).str

        private suspend fun run(code: String): String = withContext(Dispatchers.Main) {
            suspendCancellableCoroutine { done -> view.evaluateJavascript(code) { done.resume(it ?: "null") } }
        }

        override fun close() { view.post { view.destroy() } }
    }
}
