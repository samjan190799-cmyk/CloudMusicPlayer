package com.samvel.cloudmusicplayer.phone

import java.net.DatagramSocket
import java.net.InetSocketAddress
import kotlin.concurrent.thread
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first

/**
 * Есть ли интернет. Спрашиваем у системы дорогу наружу: `connect` у такого сокета ничего не отправляет, а без сети сразу
 * отвечает ошибкой. Значок сети Windows не годится: он пишет «без интернета» и там, где сайты открываются
 */
object Connection {
    /** Проверки отвечают за систему сами */
    @Volatile internal var look: () -> Boolean = ::hasNetwork
    private val online = MutableStateFlow(look())
    val isOnline: StateFlow<Boolean> = online.asStateFlow()

    init { thread(name = "Сеть", isDaemon = true) { while (true) { Thread.sleep(3_000); refresh() } } }

    internal fun refresh() { online.value = look() }

    suspend fun await() { isOnline.first { it } }

    private fun hasNetwork(): Boolean = System.getProperty("https.proxyHost") != null || hasWay("8.8.8.8") || hasWay("2001:4860:4860::8888")
    private fun hasWay(address: String): Boolean = runCatching { DatagramSocket().use { it.connect(InetSocketAddress(address, 53)); !it.localAddress.isAnyLocalAddress } }.getOrDefault(false)
}
