package com.samvel.cloudmusicplayer.phone

import com.samvel.cloudmusicplayer.core.Core
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.ProxySelector
import java.net.SocketAddress
import java.net.URI

/**
 * Прокси из параметров Windows. Его включают многие VPN и сети на работе, браузер ходит через него, а Java о нём не знает:
 * сайты открываются, а программа молчит. Настройки читаем перед каждым соединением — VPN включили, и мы уже через него.
 * Прокси не ответил (VPN закрыли, а настройка осталась) — идём напрямую
 */
internal class SystemProxy(private val settings: () -> Settings?, private val ask: (script: String, site: String) -> String?) : ProxySelector() {
    /** `script` — адрес сценария, который сам решает для каждого сайта; `proxy` — «адрес:порт» или «http=…;https=…;socks=…»; `direct` — сайты без прокси */
    class Settings(val script: String?, val proxy: String?, val direct: String?)

    override fun select(uri: URI): List<Proxy> = runCatching { find(uri.scheme.lowercase(), uri.host.trim('[', ']').lowercase()) }.getOrDefault(emptyList()) + Proxy.NO_PROXY
    override fun connectFailed(uri: URI?, address: SocketAddress?, error: IOException?) = Unit

    private fun find(scheme: String, host: String): List<Proxy> {
        if (host == "localhost" || host == "::1" || host.startsWith("127.")) return emptyList()
        val now = settings() ?: return emptyList()
        note(now)
        if (!now.script.isNullOrBlank()) ask(now.script, "$scheme://$host/")?.let { return read(it, scheme) }
        if (now.proxy.isNullOrBlank() || words(now.direct).any { fits(it, host) }) return emptyList()
        return read(now.proxy, scheme)
    }

    /** Какой прокси включён, видно в журнале: по его фото понятно, через что программа ходит в сеть */
    private fun note(now: Settings) {
        val text = listOfNotNull(now.script?.let { "сценарий $it" }, now.proxy).joinToString(", ")
        if (text == last) return
        last = text
        Core.log("Сеть: прокси из параметров Windows — ${text.ifEmpty { "выключен" }}")
    }
    @Volatile private var last = ""

    companion object {
        private fun words(text: String?) = text.orEmpty().split(';', ' ', '\t', '\n', '\r').filter { it.isNotBlank() }

        /** `<local>` — имена без точки, `*` — что угодно: «*.bank.ru», «192.168.*» */
        internal fun fits(rule: String, host: String): Boolean {
            if (rule.equals("<local>", ignoreCase = true)) return '.' !in host && ':' !in host
            val name = rule.lowercase().substringAfter("://").removeSuffix("/")
            return Regex(name.split('*').joinToString(".*") { Regex.escape(it) }).matches(host)
        }

        internal fun read(list: String, scheme: String): List<Proxy> {
            val all = words(list).map { it.substringBefore('=', "").lowercase() to it.substringAfter('=') }
            val own = all.filter { it.first == scheme || it.first.isEmpty() }.ifEmpty { all.filter { it.first == "socks" } }
            return own.mapNotNull { (kind, text) -> proxy(text, kind) }
        }

        private fun proxy(text: String, kind: String): Proxy? {
            val isSocks = kind == "socks" || text.startsWith("socks", ignoreCase = true)
            val place = text.substringAfter("://").removeSuffix("/")
            val port = place.substringAfterLast(']').substringAfterLast(':', "")
            val host = place.removeSuffix(":$port").trim('[', ']')
            if (host.isEmpty()) return null
            return Proxy(if (isSocks) Proxy.Type.SOCKS else Proxy.Type.HTTP, InetSocketAddress.createUnresolved(host, port.toIntOrNull() ?: if (isSocks) 1080 else 80))
        }
    }
}
