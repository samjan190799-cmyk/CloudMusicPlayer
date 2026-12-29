package com.samvel.cloudmusicplayer

import com.samvel.cloudmusicplayer.core.Stream
import com.samvel.cloudmusicplayer.core.YouTubeLinks
import com.samvel.cloudmusicplayer.phone.Machine
import java.io.BufferedOutputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread
import kotlin.math.PI
import kotlin.math.pow
import kotlin.math.sin

/** Вместо googlevideo: простые мелодии по сто секунд, у каждого ролика своя. Отдаёт так же — кусками, с Content-Range */
class SoundStand {
    private val server = ServerSocket(0, 50, InetAddress.getByName("127.0.0.1"))
    val requests = AtomicInteger()
    /** «Интернета нет»: ссылок не даём */
    @Volatile var isOffline = false
    /** YouTube отказал всей сети */
    @Volatile var isRefused = false
    /** Связь рвётся: на запрос нет ответа */
    @Volatile var isBroken = false
    /** Ссылка устарела: столько раз подряд ответим отказом */
    val refusals = AtomicInteger()
    /** Связь рвётся посреди песни: до этого байта отдаём, дальше — молчим */
    @Volatile var limit = Long.MAX_VALUE
    /** Адрес «прямого эфира»: то же самое, но без перемотки и размера */
    val live = "http://127.0.0.1:${server.localPort}/live"
    /** Эфир кусками по списку (HLS): тишина, но настоящая — в AAC, как у радиостанций */
    val pieces = "http://127.0.0.1:${server.localPort}/pieces/index.m3u8"
    /** Что у стенда просили */
    val asked: MutableList<String> = java.util.Collections.synchronizedList(mutableListOf())
    /** Время приложения: в проверках оно идёт быстрее настоящего */
    private val began = Machine.clock

    init { thread(isDaemon = true) { while (true) { val socket = server.accept(); thread(isDaemon = true) { runCatching { socket.use(::serve) } } } } }

    fun stream(videoId: String): Stream? {
        if (isOffline || isRefused) { YouTubeLinks.reasons[videoId] = if (isOffline) "нет связи" else "HTTP 403"; return null }
        return Stream("http://127.0.0.1:${server.localPort}/$videoId", "audio/wav", RATE * 16, SIZE, SECONDS, 2.0)
    }

    private fun serve(socket: Socket) {
        val lines = socket.getInputStream().bufferedReader().let { reader -> generateSequence { reader.readLine() }.takeWhile { it.isNotEmpty() }.toList() }
        val id = lines.firstOrNull()?.split(' ')?.getOrNull(1)?.trim('/') ?: return
        val range = lines.firstOrNull { it.startsWith("Range:", ignoreCase = true) }?.substringAfter('=')?.trim()
        val from = range?.substringBefore('-')?.toLongOrNull() ?: 0
        val to = (range?.substringAfter('-')?.toLongOrNull() ?: (SIZE - 1)).coerceAtMost(SIZE - 1)
        requests.incrementAndGet()
        asked += id
        if (isBroken) return
        if (id.startsWith("pieces/")) { piece(socket, id); return }
        if (id.startsWith("live")) { air(socket); return }
        if (refusals.getAndUpdate { (it - 1).coerceAtLeast(0) } > 0) { socket.getOutputStream().write("HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".toByteArray()); return }
        if (to >= limit) return
        val bytes = bytes(id, from, to)
        BufferedOutputStream(socket.getOutputStream()).run {
            write("HTTP/1.1 206 Partial Content\r\nContent-Type: audio/wav\r\nContent-Length: ${bytes.size}\r\nContent-Range: bytes $from-$to/$SIZE\r\nConnection: close\r\n\r\n".toByteArray())
            write(bytes)
            flush()
        }
    }

    private fun air(socket: Socket) {
        val output = socket.getOutputStream()
        output.write("HTTP/1.1 200 OK\r\nContent-Type: audio/wav\r\nConnection: close\r\n\r\n".toByteArray())
        for (start in 0 until SIZE step 32_768) { if (isBroken) return; output.write(bytes("live", start, (start + 32_767).coerceAtMost(SIZE - 1))); output.flush(); Thread.sleep(20) }
    }

    /** Список всегда говорит о последних пяти кусках по четыре секунды */
    private fun piece(socket: Socket, id: String) {
        val number = (Machine.clock - began) / 4_000
        val isList = id.endsWith(".m3u8")
        val list = "#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:4\n#EXT-X-MEDIA-SEQUENCE:$number\n" + (0..4).joinToString("") { "#EXTINF:3.994,\n${number + it}.aac\n" }
        val answer = if (isList) list.toByteArray() else ByteArray(172 * SILENCE.size) { SILENCE[it % SILENCE.size] }
        socket.getOutputStream().run {
            write("HTTP/1.1 200 OK\r\nContent-Type: ${if (isList) "application/vnd.apple.mpegurl" else "audio/aac"}\r\nContent-Length: ${answer.size}\r\nConnection: close\r\n\r\n".toByteArray())
            write(answer)
            flush()
        }
    }

    private fun bytes(id: String, from: Long, to: Long): ByteArray {
        val key = id.hashCode() and 0xFFFF
        val header = header()
        return ByteArray((to - from + 1).toInt()) { index ->
            val place = from + index
            if (place < header.size) return@ByteArray header[place.toInt()]
            val sample = (place - header.size) / 2
            val value = tone(key, sample)
            (if ((place - header.size) % 2 == 0L) value and 0xFF else value shr 8).toByte()
        }
    }

    private fun tone(key: Int, sample: Long): Int {
        val time = sample.toDouble() / RATE
        val note = (time * 3).toInt()
        val step = scale[(key + note * 7 + note * note) % scale.size]
        val fade = 1 - (time * 3 - note) * 0.7
        return (sin(2 * PI * 220 * 2.0.pow(step / 12.0) * time) * 6000 * fade).toInt()
    }

    private fun header(): ByteArray = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).run {
        put("RIFF".toByteArray()); putInt((SIZE - 8).toInt()); put("WAVEfmt ".toByteArray()); putInt(16); putShort(1); putShort(1)
        putInt(RATE); putInt(RATE * 2); putShort(2); putShort(16); put("data".toByteArray()); putInt((SIZE - 44).toInt())
        array()
    }

    companion object {
        const val SECONDS = 100
        private const val RATE = 22_050
        const val SIZE = 44L + SECONDS * RATE * 2
        private val scale = intArrayOf(0, 2, 4, 7, 9, 12, 14, 16)
        /** 1024 отсчёта тишины: AAC, 44 100 Гц, один канал, с заголовком ADTS */
        private val SILENCE = intArrayOf(0xFF, 0xF1, 0x50, 0x40, 0x01, 0xBF, 0xFC, 0x00, 0xC8, 0x00, 0x80, 0x23, 0x80).map { it.toByte() }.toByteArray()
    }
}
