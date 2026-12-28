package com.samvel.cloudmusicplayer.phone

import com.samvel.cloudmusicplayer.core.Account
import com.samvel.cloudmusicplayer.core.Core
import java.security.MessageDigest
import java.util.UUID

/** Как этот компьютер назвать в списке «Устройства» */
object ThisDevice {
    const val isCar = false
    const val isWide = false

    fun describe() = Account.Me(name, "computer", key)

    /** Имя, которое человек дал компьютеру. «DESKTOP-ILTRGCR» Windows придумывает сама — оставляем от него только хвост: по нему различаются два компьютера */
    private val name: String by lazy {
        val own = System.getenv("COMPUTERNAME")?.trim().orEmpty()
        val auto = Regex("(DESKTOP|LAPTOP|WIN)-([A-Z0-9]+)").matchEntire(own.uppercase())
        when {
            own.isEmpty() -> "Компьютер"
            auto != null -> (if (auto.groupValues[1] == "LAPTOP") "Ноутбук " else "Компьютер ") + auto.groupValues[2]
            else -> own
        }
    }

    /** Номер этой Windows: после переустановки программы он тот же, и компьютер не появится в списке второй раз. Сам номер никуда не уходит — на сервер отправляется его отпечаток */
    private val key: String by lazy {
        val id = Windows.number() ?: Core.prefs.get("deviceNumber") ?: UUID.randomUUID().toString().also { Core.prefs.put("deviceNumber", it) }
        MessageDigest.getInstance("SHA-256").digest("cloudplayer:$id".toByteArray()).joinToString("") { "%02x".format(it) }
    }
}
