package com.samvel.cloudmusicplayer.phone

import com.samvel.cloudmusicplayer.core.AIProvider
import com.samvel.cloudmusicplayer.core.Account
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Files
import com.samvel.cloudmusicplayer.core.Prefs
import java.io.File
import java.io.IOException
import java.nio.file.StandardCopyOption.ATOMIC_MOVE
import java.nio.file.StandardCopyOption.REPLACE_EXISTING
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlinx.serialization.json.Json

/** Сначала рядом, потом на место: программу могут закрыть, а компьютер — выключить посреди записи */
internal fun File.replaceWith(bytes: ByteArray) {
    val draft = File("$path.new")
    draft.writeBytes(bytes)
    // Антивирус или поиск Windows на миг держат файл открытым — тогда пробуем ещё
    for (attempt in 1..10) try { java.nio.file.Files.move(draft.toPath(), toPath(), ATOMIC_MOVE, REPLACE_EXISTING); return } catch (e: IOException) { if (attempt == 10) throw e; Thread.sleep(20L * attempt) }
}

/** Настройки — в `settings.json`. Ключи ИИ и вход в аккаунт — отдельно, в `keys.bin`: Windows шифрует его, и другой человек или другой компьютер его не прочитает */
class ComputerPrefs(folder: File) : Prefs {
    private val settings = Store(File(folder, "settings.json"), { it }, { it })
    private val keys = Store(File(folder, "keys.bin"), Windows::lock, Windows::unlock)
    private val secret = AIProvider.entries.map { it.keyName }.toSet() + Account.secrets

    private fun store(key: String) = if (key in secret) keys else settings
    override fun get(key: String): String? = store(key).get(key)
    override fun put(key: String, value: String?) = store(key).put(key, value)

    /** Записать то, что ещё не записано: программа закрывается */
    fun flush() { settings.write(); keys.write() }

    private class Store(private val file: File, private val lock: (ByteArray) -> ByteArray, private val unlock: (ByteArray) -> ByteArray) {
        private val values: MutableMap<String, String> = runCatching { if (file.exists()) Json.decodeFromString<Map<String, String>>(String(unlock(file.readBytes()))).toMutableMap() else null }
            .onFailure { Core.log("Настройки: ${file.name} не прочитались — ${it.message}") }.getOrNull() ?: mutableMapOf()
        private var isChanged = false

        @Synchronized fun get(key: String): String? = values[key]

        @Synchronized fun put(key: String, value: String?) {
            if (values[key] == value) return
            if (value == null) values.remove(key) else values[key] = value
            if (isChanged) return
            isChanged = true
            // Настройки меняются пачками — пишем один раз на всех
            writer.schedule(::write, 300, TimeUnit.MILLISECONDS)
        }

        @Synchronized fun write() {
            if (!isChanged) return
            isChanged = false
            runCatching { file.replaceWith(lock(Json.encodeToString<Map<String, String>>(values.toSortedMap()).toByteArray())) }.onFailure { Core.log("Настройки: ${file.name} не записались — ${it.message}") }
        }
    }

    private companion object { val writer = Executors.newSingleThreadScheduledExecutor { Thread(it, "Настройки").apply { isDaemon = true } } }
}

class ComputerFiles(private val folder: File, private val cache: File) : Files {
    private fun file(name: String, cache: Boolean) = File(if (cache) this.cache else folder, name)
    override fun read(name: String, cache: Boolean): String? = runCatching { file(name, cache).takeIf { it.exists() }?.readText() }.getOrNull()

    @Synchronized
    override fun write(name: String, text: String, cache: Boolean) {
        runCatching { file(name, cache).apply { parentFile.mkdirs() }.replaceWith(text.toByteArray()) }.onFailure { Core.log("Не записался $name: ${it.message}") }
    }

    override fun delete(name: String, cache: Boolean) { file(name, cache).delete() }
}

/** Последние события программы: Настройки → Журнал. Никуда не отправляется */
object Journal {
    private val lines = ArrayDeque<String>()
    private val time = SimpleDateFormat("HH:mm:ss", Locale.ROOT)

    @Synchronized
    fun add(text: String) {
        lines.addLast("${time.format(Date())}  $text")
        while (lines.size > 400) lines.removeFirst()
        if (isLoud) println(lines.last())
    }

    /** Проверки читают журнал снаружи */
    val isLoud = System.getProperty("cloudplayer.loud") != null

    @get:Synchronized
    val text: String get() = lines.joinToString("\n")
}
