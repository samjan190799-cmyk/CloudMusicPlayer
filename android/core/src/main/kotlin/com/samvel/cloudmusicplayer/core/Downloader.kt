package com.samvel.cloudmusicplayer.core

import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.util.concurrent.atomic.AtomicLong
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import okhttp3.Request

/**
 * Скачивание файла кусками по 1 МБ: googlevideo режет скорость или отказывает на запрос файла целиком. Первый кусок
 * идёт один — по нему видно, жива ли ссылка и какого размера файл; остальные — по три сразу
 */
object Downloader {
    const val CHUNK = 1_048_576L
    private const val PARALLEL = 3

    /** Ссылка больше не работает — нужна новая */
    class Refused(status: Int) : IOException("HTTP $status")

    private class Piece(val bytes: ByteArray, val total: Long?, val isWhole: Boolean)

    /** `progress` — доля от 0 до 1. Сколько байт получилось; не вышло — исключение */
    suspend fun download(url: String, target: File, progress: (Float) -> Unit = {}): Long = withContext(Dispatchers.IO) {
        target.parentFile?.mkdirs()
        RandomAccessFile(target, "rw").use { file ->
            file.setLength(0)
            val first = piece(url, 0, CHUNK)
            write(file, 0, first.bytes)
            if (first.isWhole) { progress(1f); return@withContext first.bytes.size.toLong() }
            val total = first.total
            if (total == null) {
                // Размер сервер не назвал — по очереди, до неполного куска
                var offset = first.bytes.size.toLong()
                var last = offset
                while (last == CHUNK) {
                    val next = piece(url, offset, CHUNK)
                    write(file, offset, next.bytes)
                    last = next.bytes.size.toLong()
                    offset += last
                }
                progress(1f)
                return@withContext offset
            }
            val done = AtomicLong(first.bytes.size.toLong())
            progress(done.get().toFloat() / total)
            val gate = Semaphore(PARALLEL)
            coroutineScope {
                (first.bytes.size.toLong() until total step CHUNK).map { start ->
                    async {
                        gate.withPermit {
                            var offset = start
                            val end = minOf(start + CHUNK, total)
                            // Сервер отдал меньше, чем просили, — добираем остаток
                            while (offset < end) {
                                val bytes = piece(url, offset, end - offset).bytes
                                write(file, offset, bytes)
                                offset += bytes.size
                                progress(done.addAndGet(bytes.size.toLong()).toFloat() / total)
                            }
                        }
                    }
                }.awaitAll()
            }
            if (done.get() != total) throw IOException("скачалось ${done.get()} из $total")
            total
        }
    }

    /** Куски приходят вразнобой — каждый ложится на своё место в файле */
    private fun write(file: RandomAccessFile, offset: Long, bytes: ByteArray) {
        val buffer = ByteBuffer.wrap(bytes)
        while (buffer.hasRemaining()) file.channel.write(buffer, offset + buffer.position())
    }

    /** Один запрос с повторами: 3 попытки при отказе сервера, 5 — при обрывах связи */
    private suspend fun piece(url: String, offset: Long, length: Long): Piece {
        var failures = 0
        while (true) {
            try {
                val request = Request.Builder().url(url).header("Range", "bytes=$offset-${offset + length - 1}").build()
                Http.client.newCall(request).await().use { response ->
                    if (response.code == 200 && offset == 0L) return Piece(response.body.bytes(), null, true)
                    if (response.code == 416 && offset > 0) return Piece(ByteArray(0), null, false)
                    if (response.code == 206) {
                        val total = response.header("Content-Range")?.substringAfterLast('/')?.trim()?.toLongOrNull()
                        val bytes = response.body.bytes()
                        if (bytes.isNotEmpty()) return Piece(bytes, total, false)
                    }
                    if (++failures >= 3) throw Refused(response.code)
                }
            } catch (e: Refused) {
                throw e
            } catch (e: IOException) {
                if (++failures >= 5) throw e
            }
            delay(failures * 700L)
        }
    }
}
