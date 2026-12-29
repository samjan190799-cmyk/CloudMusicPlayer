package com.samvel.cloudmusicplayer

import com.samvel.cloudmusicplayer.phone.SystemProxy
import com.samvel.cloudmusicplayer.phone.Windows
import java.net.InetAddress
import java.net.ProxySelector
import java.net.ServerSocket
import java.net.URI
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import okhttp3.OkHttpClient
import okhttp3.Request
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Test

/** Прокси из параметров Windows: как мы их понимаем и правда ли запросы идут через него */
class ProxyTest {
    private fun way(site: String, proxy: String? = null, direct: String? = null, script: String? = null, answer: String? = null): String =
        SystemProxy({ SystemProxy.Settings(script, proxy, direct) }, { _, _ -> answer }).select(URI(site)).joinToString(", ") { if (it.address() == null) "напрямую" else "${it.type()} ${it.address()}".replace("/<unresolved>", "") }

    @Test
    fun settings() {
        val site = "https://www.youtube.com/youtubei"
        assertEquals("Прокси нет", "напрямую", way(site))
        assertEquals("Один на всё, а не ответит — напрямую", "HTTP 127.0.0.1:10809, напрямую", way(site, "127.0.0.1:10809"))
        assertEquals("Записан с http://", "HTTP proxy.work:8080, напрямую", way(site, "http://proxy.work:8080/"))
        assertEquals("Для каждого протокола свой", "HTTP b:2, напрямую", way(site, "http=a:1;https=b:2;socks=c:3"))
        assertEquals("Только SOCKS", "SOCKS 127.0.0.1:10808, напрямую", way(site, "socks=127.0.0.1:10808"))
        assertEquals("Порт не написан", "HTTP proxy.work:80, напрямую", way(site, "proxy.work"))
        assertEquals("Адрес IPv6", "HTTP ::1:8080, напрямую", way(site, "[::1]:8080"))
        assertEquals("Сайт из исключений", "напрямую", way(site, "a:1", "localhost;127.*;*.youtube.com"))
        assertEquals("Остальные — через прокси", "HTTP a:1, напрямую", way("https://itunes.apple.com/search", "a:1", "localhost;127.*;*.youtube.com;<local>"))
        assertEquals("Точка в исключении — это точка", "HTTP a:1, напрямую", way("https://wwwxyoutube.com", "a:1", "www.youtube.com;*.youtube.com"))
        assertEquals("Имя без точки", "напрямую", way("http://router/", "a:1", "<local>"))
        assertEquals("Своя же программа", "напрямую", way("http://127.0.0.1:5000/", "a:1"))
        assertEquals("Сценарий выбрал прокси", "HTTP c:3, HTTP d:4, напрямую", way(site, "a:1", script = "http://x/proxy.pac", answer = "c:3;d:4"))
        assertEquals("Сценарий сказал «напрямую»", "напрямую", way(site, "a:1", script = "http://x/proxy.pac", answer = ""))
        assertEquals("Сценарий не открылся", "HTTP a:1, напрямую", way(site, "a:1", script = "http://x/proxy.pac"))
        println("OK    Прокси: 15 видов настроек поняты верно")
    }

    /** Отвечает на любой запрос своим именем. Через прокси просят полный адрес сайта, напрямую — только путь */
    private class Site(private val name: String, private val page: (String) -> String? = { null }) : AutoCloseable {
        private val door = ServerSocket(0, 50, InetAddress.getLoopbackAddress())
        val port = door.localPort
        val asked = CopyOnWriteArrayList<String>()
        init {
            thread(isDaemon = true) {
                while (true) runCatching { door.accept() }.getOrElse { return@thread }.use { guest ->
                    val lines = guest.getInputStream().bufferedReader()
                    val first = lines.readLine() ?: return@use
                    while (!lines.readLine().isNullOrEmpty()) Unit
                    val path = first.split(' ')[1].also(asked::add)
                    val text = (page(path) ?: name).toByteArray()
                    guest.getOutputStream().run { write("HTTP/1.1 200 OK\r\nContent-Type: application/x-ns-proxy-autoconfig\r\nContent-Length: ${text.size}\r\nConnection: close\r\n\r\n".toByteArray() + text); flush() }
                }
            }
        }
        override fun close() = door.close()
    }

    private fun client(proxies: ProxySelector) = OkHttpClient.Builder().proxySelector(proxies).dns { listOf(InetAddress.getLoopbackAddress()) }.callTimeout(10, TimeUnit.SECONDS).build()
    private fun OkHttpClient.read(address: String) = newCall(Request.Builder().url(address).build()).execute().use { it.body.string() }

    @Test
    fun requests() = Site("прокси").use { proxy ->
        Site("сайт").use { site ->
            var now: String? = "127.0.0.1:${proxy.port}"
            val client = client(SystemProxy({ SystemProxy.Settings(null, now, null) }, { _, _ -> null }))
            val address = "http://music.test:${site.port}/song"
            assertEquals("Через прокси", "прокси", client.read(address))
            assertEquals("Прокси просят полный адрес", address, proxy.asked.single())
            now = null
            assertEquals("Выключили — сразу напрямую", "сайт", client.read(address))
            now = "127.0.0.1:${ServerSocket(0).use { it.localPort }}"
            assertEquals("Прокси не отвечает — напрямую", "сайт", client.read(address))
            println("OK    Прокси: запрос идёт через него, а без него и мимо закрытого — напрямую")
        }
    }

    /** Настоящие параметры Windows: записываем их, как это делают VPN, и возвращаем прежние */
    @Test
    fun windows() {
        assumeTrue(Windows.isHere)
        val place = "HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings"
        fun reg(vararg words: String): String = ProcessBuilder("reg", *words).redirectErrorStream(true).start().run { inputStream.reader().readText().also { waitFor() } }
        fun old(name: String): String? = Regex("REG_\\w+\\s+(.*)").find(reg("query", place, "/v", name))?.groupValues?.get(1)?.trim()
        fun put(name: String, value: String?, kind: String = "REG_SZ") = if (value == null) reg("delete", place, "/v", name, "/f") else reg("add", place, "/v", name, "/t", kind, "/d", value, "/f")
        val before = listOf("ProxyEnable", "ProxyServer", "ProxyOverride", "AutoConfigURL").associateWith(::old)
        val usual = ProxySelector.getDefault()
        try {
            Site("прокси") .use { proxy ->
                Site("сценарий") { "function FindProxyForURL(url, host) { return host == 'music.test' ? 'PROXY 127.0.0.1:${proxy.port}' : 'DIRECT'; }" }.use { script ->
                    put("ProxyServer", "127.0.0.1:${proxy.port}"); put("ProxyOverride", "*.direct.test;<local>"); put("ProxyEnable", "1", "REG_DWORD"); put("AutoConfigURL", null)
                    Windows.followProxy()
                    val client = client(ProxySelector.getDefault())
                    assertEquals("Прокси из параметров Windows", "прокси", client.read("http://music.test/song"))
                    assertEquals("Исключение", "напрямую", ProxySelector.getDefault().select(URI("https://a.direct.test/")).joinToString { if (it.address() == null) "напрямую" else "$it" })
                    put("ProxyEnable", "0", "REG_DWORD")
                    assertEquals("Выключили", 1, ProxySelector.getDefault().select(URI("https://music.test/")).size)
                    put("AutoConfigURL", "http://127.0.0.1:${script.port}/proxy.pac")
                    assertEquals("Сценарий", "прокси", client.read("http://music.test/by-script"))
                    assertEquals("Сценарий: напрямую", 1, ProxySelector.getDefault().select(URI("https://other.test/")).size)
                    println("OK    Прокси: параметры Windows и сценарий действуют")
                }
            }
        } finally {
            ProxySelector.setDefault(usual)
            before.forEach { (name, value) -> put(name, value?.removePrefix("0x"), if (name == "ProxyEnable") "REG_DWORD" else "REG_SZ") }
        }
    }
}
