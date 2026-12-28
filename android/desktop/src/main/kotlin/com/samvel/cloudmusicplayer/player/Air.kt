package com.samvel.cloudmusicplayer.player

import com.samvel.cloudmusicplayer.core.Http
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer
import java.nio.charset.Charset
import java.nio.charset.CodingErrorAction
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec
import okhttp3.Call
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Request
import okhttp3.Response

/** Станция ответила не звуком, а кодом ошибки */
internal class AirRefused(val status: Int) : IOException("HTTP $status")

/**
 * Эфир станции: сплошной поток или куски по списку (HLS) — наружу всегда идёт сплошной звук.
 * `titled` — что сейчас звучит, `check` прерывает ожидание исключением
 */
internal class Air(private val address: String, private val isHls: Boolean, private val titled: (String) -> Unit, private val check: () -> Unit) {
    @Volatile private var call: Call? = null
    /** Чем станция называет свой звук */
    var type = ""
        private set
    lateinit var stream: InputStream
        private set

    fun open() { stream = open(address, isHls) }

    /** Можно звать из любого потока: чтение тут же закончится ошибкой */
    fun close() { call?.cancel() }

    private fun get(url: String, headers: Map<String, String> = emptyMap()): Response {
        check()
        val request = Http.client.newCall(Request.Builder().url(url).header("User-Agent", "CloudPlayer/1.0").apply { for ((name, value) in headers) header(name, value) }.build())
        call = request
        val response = request.execute()
        if (!response.isSuccessful) { response.close(); throw AirRefused(response.code) }
        return response
    }

    private fun open(address: String, isHls: Boolean, depth: Int = 0): InputStream {
        if (isHls || address.substringBefore('?').endsWith(".m3u8", ignoreCase = true)) return Pieces(address)
        val response = get(address, mapOf("Icy-MetaData" to "1"))
        type = response.header("Content-Type").orEmpty().substringBefore(';').trim().lowercase()
        // Вместо звука — список: внутри него адрес самого потока
        if ("mpegurl" in type || "scpls" in type) {
            val text = response.use { it.body.string().take(65_536) }
            if ("#EXT-X-" in text) return Pieces(address)
            val link = Regex("""https?://\S+""").find(text)?.value
            if (link == null || depth > 3) throw IOException("в списке станции нет адреса")
            return open(link, false, depth + 1)
        }
        val source = response.body.byteStream()
        val step = response.header("icy-metaint")?.trim()?.toIntOrNull() ?: 0
        return if (step > 0) Titles(source, step) else source
    }

    /** Название песни станция вставляет прямо в звук: через каждые `step` байт */
    private inner class Titles(private val source: InputStream, private val step: Int) : InputStream() {
        private var left = step
        private var last = ""

        override fun read(): Int { val one = ByteArray(1); return if (read(one, 0, 1) < 0) -1 else one[0].toInt() and 0xFF }

        override fun read(target: ByteArray, offset: Int, length: Int): Int {
            if (left == 0) { if (!note()) return -1; left = step }
            val count = source.read(target, offset, minOf(length, left))
            if (count > 0) left -= count
            return count
        }

        private fun note(): Boolean {
            val size = source.read()
            if (size < 0) return false
            if (size == 0) return true
            val bytes = source.readNBytes(size * 16)
            if (bytes.size < size * 16) return false
            val text = decode(bytes.dropLastWhile { it == 0.toByte() }.toByteArray())
            val title = Regex("""StreamTitle='(.*?)';""", RegexOption.DOT_MATCHES_ALL).find("$text;")?.groupValues?.get(1)?.trim('\'') ?: return true
            if (title != last) { last = title; titled(title) }
            return true
        }
    }

    // MARK: Эфир кусками

    private class Piece(val number: Long, val url: String, val range: String?, val key: Key?, val start: String?)
    private class Key(val url: String, val vector: ByteArray?)
    private class Page(val pieces: List<Piece>, val step: Long, val isOver: Boolean)

    private inner class Pieces(address: String) : InputStream() {
        private var page: String = choose(address)
        private var list: Page? = null
        private var current = ByteArray(0)
        private var place = 0
        private var next = -1L
        private var header: String? = null
        private val keys = HashMap<String, ByteArray>()
        private var last = ""
        private val lock = Object()

        override fun read(): Int { val one = ByteArray(1); return if (read(one, 0, 1) < 0) -1 else one[0].toInt() and 0xFF }

        override fun read(target: ByteArray, offset: Int, length: Int): Int {
            while (place >= current.size) { current = piece() ?: return -1; place = 0 }
            val count = minOf(length, current.size - place)
            System.arraycopy(current, place, target, offset, count)
            place += count
            return count
        }

        /** Список списков — берём лучший по качеству, но без излишеств */
        private fun choose(address: String): String {
            val text = text(address)
            if ("#EXT-X-STREAM-INF" !in text) return address
            val lines = text.lines().map { it.trim() }
            class Choice(val rate: Int, val group: String?, val url: String)
            val all = lines.withIndex().filter { it.value.startsWith("#EXT-X-STREAM-INF") }.mapNotNull { (index, line) ->
                val url = lines.drop(index + 1).firstOrNull { it.isNotEmpty() && !it.startsWith("#") } ?: return@mapNotNull null
                Choice(value(line, "BANDWIDTH")?.toIntOrNull() ?: 0, value(line, "AUDIO"), url)
            }
            val best = all.filter { it.rate <= 400_000 }.maxByOrNull { it.rate } ?: all.minByOrNull { it.rate } ?: throw IOException("список станции пуст")
            // Звук может лежать отдельной дорожкой
            val separate = best.group?.let { group ->
                lines.filter { it.startsWith("#EXT-X-MEDIA:") && value(it, "TYPE") == "AUDIO" && value(it, "GROUP-ID") == group && value(it, "URI") != null }
                    .sortedByDescending { value(it, "DEFAULT") == "YES" }.firstOrNull()?.let { value(it, "URI") }
            }
            return resolve(address, separate ?: best.url)
        }

        private fun text(url: String): String = get(url).use { response ->
            // Список мог переехать: адреса кусков считаются от нового места
            val text = response.body.string()
            if (!text.trimStart('\uFEFF').startsWith("#EXTM3U")) throw IOException("станция прислала не список")
            text
        }

        private fun load(): Page {
            var number = 0L
            var step = 4_000L
            var key: Key? = null
            var start: String? = null
            var range: String? = null
            var after = 0L
            val pieces = mutableListOf<Piece>()
            val lines = text(page).lines().map { it.trim() }
            for (line in lines) when {
                line.startsWith("#EXT-X-MEDIA-SEQUENCE:") -> number = line.substringAfter(':').trim().toLongOrNull() ?: 0
                line.startsWith("#EXT-X-TARGETDURATION:") -> step = ((line.substringAfter(':').trim().toDoubleOrNull() ?: 4.0) * 1000).toLong().coerceIn(1_000, 30_000)
                line.startsWith("#EXT-X-KEY:") -> key = if (value(line, "METHOD") == "AES-128") value(line, "URI")?.let { Key(resolve(page, it), value(line, "IV")?.let(::bytes)) } else null
                line.startsWith("#EXT-X-MAP:") -> start = value(line, "URI")?.let { resolve(page, it) }
                line.startsWith("#EXT-X-BYTERANGE:") -> {
                    val (size, from) = line.substringAfter(':').split('@').let { it[0].trim().toLong() to (it.getOrNull(1)?.trim()?.toLong() ?: after) }
                    after = from + size
                    range = "bytes=$from-${after - 1}"
                }
                line.isNotEmpty() && !line.startsWith("#") -> { pieces += Piece(number++, resolve(page, line), range, key, start); range = null }
            }
            return Page(pieces, step, lines.any { it == "#EXT-X-ENDLIST" })
        }

        /** Следующий кусок. null — эфир кончился */
        private fun piece(): ByteArray? {
            val began = Time.now
            var refused = 0
            while (true) {
                val isFresh = list == null
                val now = list ?: load().also { list = it }
                val first = now.pieces.firstOrNull()?.number
                val last = now.pieces.lastOrNull()?.number
                if (first != null && last != null) {
                    // Начинаем за три куска до края: чуть отстаём от эфира, зато есть запас
                    val edge = (last - 2).coerceAtLeast(first)
                    if (next < 0) next = if (now.isOver) first else edge
                    // Отстали настолько, что нужного куска уже нет, или станция начала счёт заново
                    if (next < first || next > last + 3) next = edge
                }
                val found = now.pieces.firstOrNull { it.number >= next }
                if (found != null) {
                    next = found.number + 1
                    try { return fetch(found) } catch (e: AirRefused) { if (++refused > 2) throw e }
                } else {
                    if (now.isOver) return null
                    if (Time.now - began > maxOf(15_000, now.step * 3)) throw IOException("станция перестала присылать новые куски")
                    if (isFresh) synchronized(lock) { Time.wait(lock, now.step / 2, check) }
                }
                list = null
            }
        }

        private fun fetch(piece: Piece): ByteArray {
            var bytes = get(piece.url, piece.range?.let { mapOf("Range" to it) }.orEmpty()).use { type = type.ifEmpty { it.header("Content-Type").orEmpty() }; it.body.bytes() }
            if (piece.key != null) {
                val key = keys.getOrPut(piece.key.url) { get(piece.key.url).use { it.body.bytes() } }
                val vector = piece.key.vector ?: ByteBuffer.allocate(16).putLong(8, piece.number).array()
                bytes = Cipher.getInstance("AES/CBC/PKCS5Padding").run { init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), IvParameterSpec(vector)); doFinal(bytes) }
            }
            if (bytes.size > 188 && bytes[0] == 0x47.toByte() && bytes[188] == 0x47.toByte()) return Ts.sound(bytes, ::note)
            // Перед звуком — метка со временем, а иногда и с названием песни
            val size = Id3.size(bytes)
            if (size > 0) { Id3.title(bytes)?.let(::note); return bytes.copyOfRange(size, bytes.size) }
            if (piece.start != null && piece.start != header) { header = piece.start; bytes = get(piece.start).use { it.body.bytes() } + bytes }
            return bytes
        }

        private fun note(title: String) { if (title != last) { last = title; titled(title) } }
        private fun resolve(base: String, link: String): String = base.toHttpUrl().resolve(link)?.toString() ?: throw IOException("непонятный адрес куска")
        private fun value(line: String, name: String): String? = Regex("""(?:^|[:,])$name=("([^"]*)"|[^,]*)""").find(line)?.let { it.groupValues[2].ifEmpty { it.groupValues[1].trim('"') } }?.ifEmpty { null }
        private fun bytes(text: String): ByteArray = text.removePrefix("0x").removePrefix("0X").padStart(32, '0').chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    }

    companion object {
        /** Русские станции шлют названия и в UTF-8, и в старой кодировке Windows */
        fun decode(bytes: ByteArray): String = try {
            Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT).onUnmappableCharacter(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(bytes)).toString()
        } catch (_: java.nio.charset.CharacterCodingException) {
            String(bytes, Charset.forName("windows-1251"))
        }
    }
}

/** Метка ID3 перед звуком */
internal object Id3 {
    /** Сколько байт занимает; 0 — метки нет */
    fun size(bytes: ByteArray): Int {
        if (bytes.size < 10 || bytes[0] != 'I'.code.toByte() || bytes[1] != 'D'.code.toByte() || bytes[2] != '3'.code.toByte()) return 0
        val size = 10 + number(bytes, 6, 7) + if (bytes[5].toInt() and 0x10 != 0) 10 else 0
        // За первой меткой бывает и вторая
        return if (size >= bytes.size) bytes.size else size + size(bytes.copyOfRange(size, minOf(bytes.size, size + 65_536)))
    }

    private fun number(bytes: ByteArray, at: Int, bits: Int): Int = (0..3).fold(0) { sum, index -> (sum shl bits) or (bytes[at + index].toInt() and 0xFF) }

    /** «Исполнитель - Песня» */
    fun title(bytes: ByteArray): String? {
        val end = minOf(size(bytes), bytes.size)
        val bits = if (end > 3 && bytes[3].toInt() >= 4) 7 else 8
        val texts = HashMap<String, String>()
        var place = 10
        while (place + 10 < end) {
            val name = String(bytes, place, 4, Charsets.ISO_8859_1)
            val size = number(bytes, place + 4, bits)
            if (size <= 0 || place + 10 + size > end || !name.all { it.isLetterOrDigit() }) break
            if (name == "TIT2" || name == "TPE1") text(bytes.copyOfRange(place + 10, place + 10 + size))?.let { texts[name] = it }
            place += 10 + size
        }
        val title = texts["TIT2"] ?: return null
        return listOfNotNull(texts["TPE1"], title).joinToString(" - ")
    }

    private fun text(bytes: ByteArray): String? {
        val body = bytes.copyOfRange(1, bytes.size)
        return when (bytes[0].toInt()) { 1 -> String(body, Charsets.UTF_16); 2 -> String(body, Charsets.UTF_16BE); else -> Air.decode(body) }.trim('\u0000', ' ', '\uFEFF').ifEmpty { null }
    }
}

/** Кусок эфира в MPEG-TS: достаём из него дорожку со звуком (AAC или MP3) */
internal object Ts {
    fun sound(bytes: ByteArray, titled: (String) -> Unit): ByteArray {
        var tables = -1
        var sound = -1
        var notes = -1
        val result = ByteArrayOutputStream(bytes.size)
        val note = ByteArrayOutputStream()
        fun at(index: Int) = bytes[index].toInt() and 0xFF
        for (start in 0..bytes.size - 188 step 188) {
            if (at(start) != 0x47) continue
            val isStart = at(start + 1) and 0x40 != 0
            val id = (at(start + 1) and 0x1F shl 8) or at(start + 2)
            val kind = at(start + 3) shr 4 and 3
            var place = start + 4
            if (kind and 2 != 0) place += 1 + at(place)
            val end = start + 188
            if (kind and 1 == 0 || place >= end) continue
            when (id) {
                0, tables -> if (isStart) {
                    place += 1 + at(place)
                    if (place + 12 > end) continue
                    val last = minOf(place + 3 + (at(place + 1) and 0x0F shl 8 or at(place + 2)) - 4, end)
                    if (id == 0) {
                        // Номер программы 0 — это не программа, а сведения о сети
                        for (item in place + 8 until last - 3 step 4) if (at(item) shl 8 or at(item + 1) != 0) { tables = at(item + 2) and 0x1F shl 8 or at(item + 3); break }
                    } else {
                        var item = place + 12 + (at(place + 10) and 0x0F shl 8 or at(place + 11))
                        while (item + 5 <= last) {
                            val stream = at(item + 1) and 0x1F shl 8 or at(item + 2)
                            when (at(item)) { 0x0F, 0x03, 0x04 -> if (sound < 0) sound = stream; 0x15 -> if (notes < 0) notes = stream }
                            item += 5 + (at(item + 3) and 0x0F shl 8 or at(item + 4))
                        }
                    }
                }
                sound, notes -> {
                    // Каждая посылка начинается со своего заголовка
                    if (isStart && place + 9 <= end && at(place) == 0 && at(place + 1) == 0 && at(place + 2) == 1) place += 9 + at(place + 8)
                    if (place < end) (if (id == sound) result else note).write(bytes, place, end - place)
                }
            }
        }
        if (note.size() > 0) Id3.title(note.toByteArray())?.let(titled)
        return result.toByteArray()
    }
}
