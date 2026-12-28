package com.samvel.cloudmusicplayer.core

import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CoroutineExceptionHandler

/** Мелкие значения между запусками: на телефоне — SharedPreferences, в проверках — память */
interface Prefs {
    fun get(key: String): String?
    fun put(key: String, value: String?)

    fun long(key: String): Long? = get(key)?.toLongOrNull()
    fun int(key: String): Int? = get(key)?.toIntOrNull()
    fun bool(key: String, default: Boolean): Boolean = get(key)?.toBooleanStrictOrNull() ?: default
}

/** Файлы приложения. `cache` — то, что система вправе стереть */
interface Files {
    fun read(name: String, cache: Boolean = false): String?
    fun write(name: String, text: String, cache: Boolean = false)
    fun delete(name: String, cache: Boolean = false)
}

/** Исполнитель JavaScript — `OwnJs`, свой и на телефоне, и в проверках */
interface JsEngine {
    /** Открыть чистое окружение, где потом живут загруженные функции */
    suspend fun open(): JsSession
}

interface JsSession {
    /** Положить большой текст в глобальную переменную (без экранирования в коде) */
    suspend fun set(name: String, value: String)
    /** Выполнить код и вернуть его значение строкой */
    suspend fun eval(code: String): String?
    fun close()
}

/** Всё, что логике нужно от телефона. Заполняется один раз при запуске */
object Core {
    @Volatile var prefs: Prefs = MemoryPrefs()
    @Volatile var files: Files = MemoryFiles()
    @Volatile var js: JsEngine? = null
    @Volatile var logger: (String) -> Unit = { println(it) }

    /** Умеет ли устройство играть Opus. Не умеет — песни берём в AAC */
    @Volatile var hasOpus: () -> Boolean = { true }
    /** Когда вышла эта версия приложения */
    @Volatile var released = 0L

    fun log(text: String) = logger(text)
    fun now(): Long = System.currentTimeMillis()

    /**
     * Часы отстали: на магнитолах они сбрасываются вместе с питанием. С такой датой защищённые сайты не открываются — их
     * сертификаты «ещё не действуют». Две недели — запас: с небольшим опозданием сайты открываются
     */
    val isClockWrong: Boolean get() = now() < released - 14 * 86_400_000L

    /** Неожиданная ошибка в фоновой работе — строка в журнале, а не закрытое приложение. Нужна каждому `CoroutineScope` */
    val safety = CoroutineExceptionHandler { _, e ->
        log("$UNEXPECTED $e — ${e.stackTrace.firstOrNull { "cloudmusicplayer" in it.className } ?: e.stackTrace.firstOrNull()}")
    }
    const val UNEXPECTED = "Неожиданно:"
}

class MemoryPrefs : Prefs {
    private val values = ConcurrentHashMap<String, String>()
    override fun get(key: String): String? = values[key]
    override fun put(key: String, value: String?) {
        if (value == null) values.remove(key) else values[key] = value
    }
}

class MemoryFiles : Files {
    private val values = ConcurrentHashMap<String, String>()
    override fun read(name: String, cache: Boolean): String? = values[name]
    override fun write(name: String, text: String, cache: Boolean) { values[name] = text }
    override fun delete(name: String, cache: Boolean) { values.remove(name) }
}
