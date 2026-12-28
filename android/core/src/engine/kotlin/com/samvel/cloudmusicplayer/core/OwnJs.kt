package com.samvel.cloudmusicplayer.core

import com.dokar.quickjs.QuickJs
import java.util.concurrent.Executors
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonPrimitive

/**
 * JavaScript внутри приложения — QuickJS. Раньше его исполнял системный WebView, и на автомагнитолах, где он старый или
 * его нет вовсе, не включалась ни одна песня. Этот одинаков везде: на телефоне, в машине и в проверках на компьютере.
 *
 * Файл общий: приложение собирает его с библиотекой для Android, проверки `core` — с такой же для компьютера
 */
class OwnJs : JsEngine {
    override suspend fun open(): JsSession = Session().also { session ->
        try {
            session.start()
        } catch (e: Throwable) {
            session.close()
            // Библиотека не загрузилась — это Error, а ждут обычную ошибку
            throw if (e is LinkageError) IllegalStateException("JavaScript не запустился: ${e.message}", e) else e
        }
    }

    private class Session : JsSession {
        /** Свой поток: программа плеера разбирается рекурсивно, и обычного стека ей мало */
        private val executor = Executors.newSingleThreadExecutor { work -> Thread(null, work, "JavaScript", STACK) }
        private val thread = executor.asCoroutineDispatcher()
        private var js: QuickJs? = null
        @Volatile private var isClosed = false

        suspend fun start() = work { js = QuickJs.create(thread).apply { maxStackSize = STACK - SPARE } }

        override suspend fun set(name: String, value: String) {
            eval("globalThis[${JsonPrimitive(name)}] = ${JsonPrimitive(value)}; 'ok'")
        }

        override suspend fun eval(code: String): String? = work { (js ?: error("JavaScript закрыт")).evaluate<Any?>(code)?.toString() }

        private suspend fun <T> work(block: suspend () -> T): T {
            if (isClosed) error("JavaScript закрыт")
            return try {
                withContext(thread) { block() }
            } catch (e: Exception) {
                currentCoroutineContext().ensureActive()
                // Закрыли, пока считали: для того, кто ждёт ответа, это ошибка, а не отмена его работы
                throw if (isClosed || e is CancellationException) IllegalStateException("JavaScript закрыт", e) else e
            }
        }

        override fun close() {
            if (isClosed) return
            isClosed = true
            runCatching { js?.interruptEvaluation() }
            executor.execute { runCatching { js?.close() }; js = null }
            executor.shutdown()
        }
    }

    private companion object {
        /** Полному разбору программы плеера хватает и половины мегабайта — здесь с большим запасом */
        const val STACK = 8L shl 20
        /** Запас для самой библиотеки: предел JavaScript должен наступить раньше, чем кончится стек */
        const val SPARE = 2L shl 20
    }
}
