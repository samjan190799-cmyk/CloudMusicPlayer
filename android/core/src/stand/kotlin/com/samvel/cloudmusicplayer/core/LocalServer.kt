package com.samvel.cloudmusicplayer.core

import java.io.File
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.JsonElement

/** Для проверок: сервер аккаунтов из папки `server`, запущенный рядом. Всё держит в памяти */
class LocalServer private constructor(private val process: Process, val address: String) {
    /** Запрос от устройства, которого в проверке нет: второго телефона или магнитолы */
    fun ask(request: String, body: String = "{}", token: String? = null): JsonElement? =
        runBlocking { Http.post("$address/api/v1/$request", body, if (token != null) mapOf("Authorization" to "Bearer $token") else emptyMap()) }.json

    /** Человек входит через Apple на iPhone: его пропуск */
    fun enterWithApple(who: String): String {
        val nonce = UUID.randomUUID().toString()
        val mark = MessageDigest.getInstance("SHA-256").digest(nonce.toByteArray()).joinToString("") { "%02x".format(it) }
        val proof = runBlocking { Http.get("$address/dev/apple?who=$who&nonce=$mark") }.body
        val iPhone = """{"name":"iPhone","kind":"iphone","key":"проверка: $who"}"""
        return ask("apple", """{"token":"$proof","nonce":"$nonce","creates":true,"device":$iPhone}""")["token"].str!!
    }

    /** Медиатеки на сервере пропали, а аккаунты остались */
    fun lose() { runBlocking { Http.get("$address/dev/lose") } }

    fun stop() { process.destroy(); process.waitFor(5, TimeUnit.SECONDS) }

    companion object {
        /** null — на компьютере нет Node.js 22.18 или новее: он понимает TypeScript без сборки */
        fun start(): LocalServer? {
            val process = runCatching { ProcessBuilder("node", "dev.mts", "0").directory(File("../../server")).redirectError(File("/dev/null")).start() }.getOrNull()
            val address = process?.inputStream?.bufferedReader()?.readLine()?.substringAfter("Сервер: ", "")?.ifEmpty { null }
            if (address != null) return LocalServer(process, address)
            process?.destroy()
            println("Проверка с сервером пропущена: нужен Node.js 22.18 или новее")
            return null
        }
    }
}
