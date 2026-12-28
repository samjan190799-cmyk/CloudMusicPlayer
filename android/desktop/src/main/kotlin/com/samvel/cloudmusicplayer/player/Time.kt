package com.samvel.cloudmusicplayer.player

import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/** Часы программы. Настоящие — всегда, кроме проверок: там песню в сто секунд слушают за одну */
internal object Time {
    @Volatile var clock: () -> Long = { System.nanoTime() / 1_000_000 }
    @Volatile var dispatcher: CoroutineDispatcher = Dispatchers.Default
    val now: Long get() = clock()

    suspend fun sleep(milliseconds: Long) = withContext(dispatcher) { delay(milliseconds) }

    /** Подождать без корутин. `lock` уже захвачен; `check` прерывает ожидание исключением */
    fun wait(lock: Any, milliseconds: Long, check: () -> Unit) {
        val until = now + milliseconds
        while (true) { check(); val left = until - now; if (left <= 0) return; (lock as Object).wait(left.coerceAtMost(20)) }
    }
}
