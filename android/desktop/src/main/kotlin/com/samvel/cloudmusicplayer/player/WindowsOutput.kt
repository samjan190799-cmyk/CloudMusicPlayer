package com.samvel.cloudmusicplayer.player

import com.samvel.cloudmusicplayer.core.Core

/** Функции из `desktop/windows/sound.c`. Библиотеку загружает `phone/Windows.kt` */
internal object WindowsSound {
    @JvmStatic external fun open(rate: Int, milliseconds: Int): Long
    @JvmStatic external fun close(handle: Long)
    @JvmStatic external fun start(handle: Long)
    @JvmStatic external fun stop(handle: Long)
    @JvmStatic external fun clear(handle: Long)
    @JvmStatic external fun size(handle: Long): Int
    @JvmStatic external fun left(handle: Long): Int
    @JvmStatic external fun write(handle: Long, data: ByteArray, size: Int): Boolean
    @JvmStatic external fun volume(handle: Long, level: Float)
}

/**
 * Звук Windows напрямую. Запас — почти полсекунды: компьютер задумался, а музыка идёт дальше.
 * На другие колонки или наушники Windows переводит звук сама, когда человек их выбирает
 */
internal class WindowsOutput : Output {
    private var sound = 0L
    private var size = 0
    private var written = 0L
    /** Сколько ещё не прозвучало; колонки пропали — последнее, что о них известно */
    private var left = 0
    @Volatile override var isLost = false
        private set

    @Synchronized override fun open() {
        sound = WindowsSound.open(Sound.RATE, BUFFER_MS)
        size = WindowsSound.size(sound)
        written = 0
        left = 0
        isLost = false
    }

    @Synchronized override fun start() { if (sound != 0L) WindowsSound.start(sound) }
    @Synchronized override fun stop() { if (sound != 0L) WindowsSound.stop(sound) }
    @Synchronized override fun flush() { if (sound != 0L) WindowsSound.clear(sound); written = 0; left = 0 }
    override val space: Int @Synchronized get() { look(); return if (isLost || sound == 0L) 0 else (size - left) * Sound.FRAME }
    override val played: Long @Synchronized get() { look(); return written - left }

    @Synchronized override fun write(data: ByteArray, size: Int) {
        if (sound == 0L || !WindowsSound.write(sound, data, size)) { isLost = true; return }
        written += size / Sound.FRAME
        left += size / Sound.FRAME
    }

    @Synchronized override fun volume(level: Float): Boolean { if (sound != 0L) WindowsSound.volume(sound, level.coerceIn(0f, 1f)); return true }
    @Synchronized override fun close() { if (sound != 0L) WindowsSound.close(sound); sound = 0 }

    private fun look() {
        if (sound == 0L || isLost) return
        val now = WindowsSound.left(sound)
        if (now < 0) isLost = true else left = now
    }

    private companion object { const val BUFFER_MS = 400 }
}

/** Звук Windows — напрямую, а если так колонки не открылись, — через Java */
internal class AnyOutput(private val first: Output, private val second: Output) : Output {
    @Volatile private var now = first

    override fun open() {
        now = first
        try { first.open() } catch (e: Throwable) {
            Core.log("Звук: напрямую колонки не открылись — ${e.message ?: e.javaClass.simpleName}")
            second.open()
            now = second
        }
    }

    override fun start() = now.start()
    override fun stop() = now.stop()
    override fun flush() = now.flush()
    override val space get() = now.space
    override fun write(data: ByteArray, size: Int) = now.write(data, size)
    override val played get() = now.played
    override val isLost get() = now.isLost
    override fun volume(level: Float) = now.volume(level)
    override fun close() = now.close()
}
