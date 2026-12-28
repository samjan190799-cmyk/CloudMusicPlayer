package com.samvel.cloudmusicplayer.phone

import android.annotation.SuppressLint
import android.content.Context
import android.webkit.RenderProcessGoneDetail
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
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.guava.await
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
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
            // Когда памяти мало, система закрывает V8. Закрытый он выдаёт «мёртвый» исполнитель без ошибки, поэтому сначала спрашиваем: не ответил — открываем новый
            for (attempt in 0 until 2) try {
                return withTimeoutOrNull(15_000) { Isolated(isolate(isFresh = attempt > 0)).also { check(it.eval("'ok'") == "ok") } } ?: error("не отвечает")
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                Core.log("V8 не открылся: ${e.message}")
            }
        }
        return withContext(Dispatchers.Main) { Page(context).also { withTimeoutOrNull(20_000) { it.ready.await() } ?: error("страница не открылась") } }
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
        private val waiting = mutableListOf<CompletableDeferred<String>>()
        private var problem: IOException? = null
        private val view = WebView(context).apply {
            settings.javaScriptEnabled = true
            // Страница пустая и без адреса: доступа к файлам и сети у кода нет
            settings.allowFileAccess = false
            settings.allowContentAccess = false
            settings.blockNetworkLoads = true
            webViewClient = object : WebViewClient() {
                override fun onPageFinished(view: WebView, url: String) { ready.complete(Unit) }

                /** Телефону не хватило памяти, и он закрыл процесс страницы. Не ответить «знаем» — закроет и всё приложение */
                override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                    val gone = IOException("не хватило памяти")
                    problem = gone
                    ready.completeExceptionally(gone)
                    waiting.forEach { it.completeExceptionally(gone) }
                    view.destroy()
                    return true
                }
            }
            loadDataWithBaseURL(null, "<html></html>", "text/html", "utf-8", null)
        }

        override suspend fun set(name: String, value: String) {
            run("globalThis[${JsonPrimitive(name)}] = ${JsonPrimitive(value)}; 'ok'")
        }

        override suspend fun eval(code: String): String? = parseJson(run(code)).str

        private suspend fun run(code: String): String = withContext(Dispatchers.Main) {
            problem?.let { throw it }
            val answer = CompletableDeferred<String>()
            waiting += answer
            try {
                view.evaluateJavascript(code) { answer.complete(it ?: "null") }
                answer.await()
            } finally {
                waiting -= answer
            }
        }

        override fun close() { view.post { view.destroy() } }
    }
}
