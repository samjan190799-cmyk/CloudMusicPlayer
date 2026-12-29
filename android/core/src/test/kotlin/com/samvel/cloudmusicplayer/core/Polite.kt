package com.samvel.cloudmusicplayer.core

import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** Паузы между вопросами: YouTube — реже раза в 1,3 с, остальные — подряд */
object Polite {
    private val lock = Mutex()
    private var last = 0L

    fun install() {
        Http.gate = { url, _ ->
            if ("youtube" in url.host) lock.withLock {
                delay((last + 1_300 - System.currentTimeMillis()).coerceAtLeast(0))
                last = System.currentTimeMillis()
            }
            null
        }
    }
}
