package com.samvel.cloudmusicplayer.phone

import android.content.Context
import android.util.Log
import com.samvel.cloudmusicplayer.BuildConfig
import com.samvel.cloudmusicplayer.core.AIProvider
import com.samvel.cloudmusicplayer.core.Account
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Files
import com.samvel.cloudmusicplayer.core.Prefs
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** Настройки. Ключи ИИ и вход в аккаунт лежат отдельно: этот файл не попадает в резервные копии (`backup.xml`) */
class PhonePrefs(context: Context) : Prefs {
    private val settings = context.getSharedPreferences("settings", Context.MODE_PRIVATE)
    private val keys = context.getSharedPreferences("keys", Context.MODE_PRIVATE)
    private val secret = AIProvider.entries.map { it.keyName }.toSet() + Account.secrets

    private fun store(key: String) = if (key in secret) keys else settings
    override fun get(key: String): String? = store(key).getString(key, null)
    override fun put(key: String, value: String?) {
        store(key).edit().apply { if (value == null) remove(key) else putString(key, value) }.apply()
    }
}

class PhoneFiles(private val context: Context) : Files {
    private fun file(name: String, cache: Boolean) = File(if (cache) context.cacheDir else context.filesDir, name)

    override fun read(name: String, cache: Boolean): String? = runCatching { file(name, cache).takeIf { it.exists() }?.readText() }.getOrNull()

    /** Сначала рядом, потом на место: приложение могут закрыть посреди записи */
    @Synchronized
    override fun write(name: String, text: String, cache: Boolean) {
        val target = file(name, cache)
        val draft = File(target.path + ".new")
        runCatching {
            draft.writeText(text)
            if (!draft.renameTo(target)) { target.delete(); draft.renameTo(target) }
        }.onFailure { Core.log("Не записался $name: ${it.message}") }
    }

    override fun delete(name: String, cache: Boolean) { file(name, cache).delete() }
}

/** Последние события приложения: Настройки → Журнал. Никуда не отправляется */
object Journal {
    private val lines = ArrayDeque<String>()
    private val time = SimpleDateFormat("HH:mm:ss", Locale.ROOT)

    @Synchronized
    fun add(text: String) {
        lines.addLast("${time.format(Date())}  $text")
        while (lines.size > 400) lines.removeFirst()
        if (BuildConfig.DEBUG || isLoud) Log.i("CloudPlayer", text)
    }

    /** Проверка на эмуляторе читает журнал снаружи */
    var isLoud = false

    @get:Synchronized
    val text: String get() = lines.joinToString("\n")
}
