package com.samvel.cloudmusicplayer.player

import com.sedmelluq.discord.lavaplayer.container.adts.AdtsStreamProvider
import com.sedmelluq.discord.lavaplayer.container.matroska.MatroskaAacTrackConsumer
import com.sedmelluq.discord.lavaplayer.container.matroska.MatroskaContainerProbe
import com.sedmelluq.discord.lavaplayer.container.matroska.MatroskaOpusTrackConsumer
import com.sedmelluq.discord.lavaplayer.container.matroska.MatroskaStreamingFile
import com.sedmelluq.discord.lavaplayer.container.matroska.MatroskaVorbisTrackConsumer
import com.sedmelluq.discord.lavaplayer.container.matroska.format.MatroskaFileTrack
import com.sedmelluq.discord.lavaplayer.container.mp3.Mp3TrackProvider
import com.sedmelluq.discord.lavaplayer.container.mpeg.MpegAacTrackConsumer
import com.sedmelluq.discord.lavaplayer.container.mpeg.MpegFileLoader
import com.sedmelluq.discord.lavaplayer.container.mpeg.MpegTrackConsumer
import com.sedmelluq.discord.lavaplayer.container.mpeg.MpegTrackInfo
import com.sedmelluq.discord.lavaplayer.container.ogg.OggPacketInputStream
import com.sedmelluq.discord.lavaplayer.container.ogg.OggTrackLoader
import com.sedmelluq.discord.lavaplayer.container.wav.WavFileLoader
import com.sedmelluq.discord.lavaplayer.container.wav.WavTrackProvider
import com.sedmelluq.discord.lavaplayer.format.Pcm16AudioDataFormat
import com.sedmelluq.discord.lavaplayer.natives.mp3.Mp3Decoder
import com.sedmelluq.discord.lavaplayer.player.AudioConfiguration
import com.sedmelluq.discord.lavaplayer.player.AudioPlayerOptions
import com.sedmelluq.discord.lavaplayer.tools.io.NonSeekableInputStream
import com.sedmelluq.discord.lavaplayer.tools.io.SeekableInputStream
import com.sedmelluq.discord.lavaplayer.track.info.AudioTrackInfoProvider
import com.sedmelluq.discord.lavaplayer.track.playback.AudioFrame
import com.sedmelluq.discord.lavaplayer.track.playback.AudioFrameBuffer
import com.sedmelluq.discord.lavaplayer.track.playback.AudioFrameRebuilder
import com.sedmelluq.discord.lavaplayer.track.playback.AudioProcessingContext
import com.sedmelluq.discord.lavaplayer.track.playback.MutableAudioFrame
import java.io.ByteArrayInputStream
import java.io.EOFException
import java.io.InputStream
import java.io.SequenceInputStream
import java.nio.ByteBuffer
import java.nio.channels.ReadableByteChannel
import java.util.concurrent.TimeUnit

/** Весь звук внутри программы одинаковый: 48 кГц, стерео, 16 бит, кусочками по 20 мс */
internal object Sound {
    const val RATE = 48_000
    const val PIECE_MS = 20
    const val FRAMES = RATE / 1000 * PIECE_MS
    /** Байт в одном отсчёте обоих каналов */
    const val FRAME = 4
}

/** Формат звука, которого мы не знаем */
internal class UnknownSound(message: String) : Exception(message)

/** Разбирает файл или поток и отдаёт готовый звук. Раскодируют библиотеки внутри LavaPlayer: fdk-aac, Opus, Vorbis, mpg123 */
internal abstract class Decoder {
    /** Длина песни, мс. null — неизвестна */
    open val duration: Long? = null
    open val canSeek = false
    /** Раскодировать до конца. Перемотка и закрытие прерывают работу исключением из того, куда уходит звук, или из чтения */
    abstract fun run()
    open fun seek(milliseconds: Long) = Unit
    abstract fun close()

    companion object {
        /** Песня: файл с известным размером, в нём можно искать место */
        fun song(bytes: SongBytes, check: () -> Unit, put: (ByteArray, Long) -> Unit): Decoder {
            val head = ByteArray(16)
            var size = 0
            while (size < head.size) { val count = bytes.read(size.toLong(), head, size, head.size - size, check); if (count <= 0) break; size += count }
            val stream = SongStream(bytes, check)
            val context = context(put)
            return when (kind(head, size)) {
                Kind.Mp4 -> Mp4(stream, context)
                Kind.WebM -> WebM(stream, context)
                Kind.Wav -> Wav(stream, context)
                Kind.Ogg -> Ogg(stream, context)
                else -> Mp3(stream, context)
            }
        }

        /** Эфир: сплошной поток, часто с середины. `type` — чем его называет станция */
        fun air(stream: InputStream, type: String, put: (ByteArray, Long) -> Unit): Decoder {
            var head = ByteArray(0)
            val buffer = ByteArray(4096)
            while (true) {
                val count = stream.read(buffer)
                if (count > 0) head += buffer.copyOf(count)
                val found = recognize(head, isAll = count < 0 || head.size > 65_536)
                if (found != null) {
                    val whole = NonSeekableInputStream(SequenceInputStream(ByteArrayInputStream(head, found.second, head.size - found.second), stream))
                    val context = context(put)
                    return when (found.first) {
                        Kind.Mp4 -> Mp4(whole, context)
                        Kind.WebM -> WebM(whole, context)
                        Kind.Wav -> Wav(whole, context)
                        Kind.Ogg -> Ogg(whole, context)
                        Kind.Adts -> Adts(whole, context)
                        Kind.Mp3 -> Mp3(whole, context)
                    }
                }
                if (count < 0 || head.size > 65_536) throw UnknownSound("вид звука не распознан${type.ifEmpty { null }?.let { ": $it" } ?: ""}")
            }
        }

        private fun context(put: (ByteArray, Long) -> Unit): AudioProcessingContext {
            val configuration = AudioConfiguration().apply { resamplingQuality = AudioConfiguration.ResamplingQuality.MEDIUM }
            return AudioProcessingContext(configuration, Sink(put), AudioPlayerOptions(), Pcm16AudioDataFormat(2, Sound.RATE, Sound.FRAMES, false))
        }

        internal enum class Kind { Mp4, WebM, Wav, Ogg, Adts, Mp3 }

        private fun kind(head: ByteArray, size: Int): Kind? {
            fun text(from: Int) = if (size >= from + 4) String(head, from, 4, Charsets.ISO_8859_1) else ""
            return when {
                text(4) in listOf("ftyp", "styp", "moov") -> Kind.Mp4
                size >= 4 && head[0] == 0x1A.toByte() && head[1] == 0x45.toByte() && head[2] == 0xDF.toByte() && head[3] == 0xA3.toByte() -> Kind.WebM
                text(0) == "RIFF" -> Kind.Wav
                text(0) == "OggS" -> Kind.Ogg
                else -> null
            }
        }

        /** Вид потока и сколько байт в его начале лишние: эфир начинается с середины кадра. null — пока непонятно */
        internal fun recognize(head: ByteArray, isAll: Boolean): Pair<Kind, Int>? {
            if (head.size < 16) return null
            kind(head, head.size)?.let { return it to 0 }
            val start = Id3.size(head)
            for (from in start until head.size - 8) {
                if (head[from] != 0xFF.toByte()) continue
                if (isChain(head, from, ::adts)) return Kind.Adts to from
                if (isChain(head, from, ::mp3)) return Kind.Mp3 to from
            }
            // Кадры подряд не нашлись, а данных больше нет — берём первый похожий
            if (isAll) for (from in start until head.size - 8) if (adts(head, from) > 0) return Kind.Adts to from else if (mp3(head, from) > 0) return Kind.Mp3 to from
            return null
        }

        /** Три кадра подряд — уже не совпадение */
        private fun isChain(head: ByteArray, from: Int, length: (ByteArray, Int) -> Int): Boolean {
            var place = from
            repeat(3) { val size = if (place + 8 <= head.size) length(head, place) else 0; if (size <= 0) return false; place += size }
            return true
        }

        private fun adts(bytes: ByteArray, at: Int): Int {
            if (bytes[at] != 0xFF.toByte() || (bytes[at + 1].toInt() and 0xF6) != 0xF0 || (bytes[at + 2].toInt() and 0x3C) > 0x30) return 0
            return ((bytes[at + 3].toInt() and 3) shl 11) or ((bytes[at + 4].toInt() and 0xFF) shl 3) or ((bytes[at + 5].toInt() and 0xFF) shr 5)
        }

        private fun mp3(bytes: ByteArray, at: Int): Int =
            if (Mp3Decoder.hasFrameSync(bytes, at) && !Mp3Decoder.isUnsupportedVersion(bytes, at) && Mp3Decoder.isValidFrame(bytes, at)) Mp3Decoder.getFrameSize(bytes, at) else 0
    }
}

private class Mp4(stream: SeekableInputStream, context: AudioProcessingContext) : Decoder() {
    private val file = MpegFileLoader(stream).apply { parseHeaders() }
    private val track = file.trackList.firstOrNull { it.handler == "soun" && it.codecName == "mp4a" } ?: throw UnknownSound("в файле нет дорожки AAC: ${file.trackList.joinToString { "${it.codecName}" }}")
    private val consumer = Skipping(MpegAacTrackConsumer(context, track)).apply { initialise() }
    private val reader = file.loadReader(consumer) ?: run { consumer.close(); throw UnknownSound("незнакомый вид MP4") }
    override val duration = reader.duration.takeIf { it in 1 until Long.MAX_VALUE }
    override val canSeek get() = duration != null
    override fun run() = reader.provideFrames()
    override fun seek(milliseconds: Long) = reader.seekToTimecode(milliseconds)
    override fun close() = consumer.close()
}

/**
 * После перемотки библиотека раскодирует кусок файла с начала, а он у YouTube длиной в десять секунд. Кадры до нужного места
 * пропускаем не раскодируя — кроме последних: с них декодер разгоняется
 */
private class Skipping(private val inner: MpegAacTrackConsumer) : MpegTrackConsumer by inner {
    private val milliseconds = 1024_000.0 / rate(inner.track)
    private var left = 0
    private var scrap = ByteBuffer.allocate(4096)

    override fun seekPerformed(requestedTimecode: Long, providedTimecode: Long) {
        left = ((requestedTimecode - providedTimecode) / milliseconds).toInt().minus(4).coerceAtLeast(0)
        inner.seekPerformed(requestedTimecode, providedTimecode + (left * milliseconds).toLong())
    }

    override fun consume(channel: ReadableByteChannel, length: Int) {
        if (left <= 0) return inner.consume(channel, length)
        left -= 1
        if (scrap.capacity() < length) scrap = ByteBuffer.allocate(length)
        scrap.clear().limit(length)
        while (scrap.hasRemaining()) if (channel.read(scrap) < 0) throw EOFException()
    }

    private companion object {
        val RATES = intArrayOf(96_000, 88_200, 64_000, 48_000, 44_100, 32_000, 24_000, 22_050, 16_000, 12_000, 11_025, 8_000, 7_350)

        /** Частота, по которой считаются кадры. У HE-AAC она вдвое ниже слышимой, поэтому верим описанию декодера, а не дорожки */
        fun rate(track: MpegTrackInfo): Int {
            val about = track.decoderConfig?.takeIf { it.size >= 2 } ?: return track.sampleRate
            return RATES.getOrNull((about[0].toInt() and 7 shl 1) or (about[1].toInt() and 0xFF shr 7)) ?: track.sampleRate
        }
    }
}

private class WebM(stream: SeekableInputStream, context: AudioProcessingContext) : Decoder() {
    private val file = MatroskaStreamingFile(stream).apply { readFile() }
    private val consumer = file.trackList.filter { it.type == MatroskaFileTrack.Type.AUDIO }.firstNotNullOfOrNull {
        when (it.codecId) {
            MatroskaContainerProbe.OPUS_CODEC -> MatroskaOpusTrackConsumer(context, it)
            MatroskaContainerProbe.VORBIS_CODEC -> MatroskaVorbisTrackConsumer(context, it)
            MatroskaContainerProbe.AAC_CODEC -> MatroskaAacTrackConsumer(context, it)
            else -> null
        }
    }?.apply { initialise() } ?: throw UnknownSound("в файле нет знакомой дорожки: ${file.trackList.joinToString { it.codecId }}")
    override val duration = file.duration.toLong().takeIf { it > 0 }
    override val canSeek get() = duration != null
    override fun run() = file.provideFrames(consumer)
    override fun seek(milliseconds: Long) = file.seekToTimecode(consumer.track.index, milliseconds)
    override fun close() = consumer.close()
}

private class Wav(stream: SeekableInputStream, context: AudioProcessingContext) : Decoder() {
    private val loader = WavFileLoader(stream)
    private val info = loader.parseHeaders()
    private val track = WavTrackProvider(context, stream, info)
    override val canSeek = stream.canSeekHard()
    override val duration = info.duration.takeIf { canSeek }
    override fun run() = track.provideFrames()
    override fun seek(milliseconds: Long) = track.seekToTimecode(milliseconds)
    override fun close() = track.close()
}

private class Mp3(stream: SeekableInputStream, context: AudioProcessingContext) : Decoder() {
    private val track = Mp3TrackProvider(context, stream).apply { try { parseHeaders() } catch (e: Exception) { close(); throw e } }
    override val canSeek = track.isSeekable
    override val duration = track.duration.takeIf { canSeek && it in 1 until Long.MAX_VALUE }
    override fun run() = track.provideFrames()
    override fun seek(milliseconds: Long) = track.seekToTimecode(milliseconds)
    override fun close() = track.close()
}

private class Adts(stream: InputStream, context: AudioProcessingContext) : Decoder() {
    private val track = AdtsStreamProvider(stream, context)
    override fun run() = track.provideFrames()
    override fun close() = track.close()
}

/** Станции в Ogg (Opus, Vorbis, FLAC) начинают новую «песню» внутри того же потока */
private class Ogg(stream: SeekableInputStream, private val context: AudioProcessingContext) : Decoder() {
    private val packets = OggPacketInputStream(stream, false)

    override fun run() {
        while (true) {
            val handler = (OggTrackLoader.loadTrackBlueprint(packets) ?: return).loadTrackHandler(packets)
            try { handler.initialise(context, 0, 0); handler.provideFrames() } finally { handler.close() }
        }
    }

    override fun close() = Unit
}

/** Песня глазами библиотеки. Она читает по несколько байт, поэтому берём кусочками побольше */
private class SongStream(private val bytes: SongBytes, private val check: () -> Unit) : SeekableInputStream(bytes.size, 0) {
    private val buffer = ByteArray(32 * 1024)
    private var start = 0L
    private var count = 0
    private var place = 0L

    override fun getPosition() = place
    override fun canSeekHard() = true
    override fun seekHard(position: Long) { place = position }
    override fun getTrackInfoProviders() = emptyList<AudioTrackInfoProvider>()

    /** Сколько байт готово с этого места */
    private fun ready(): Int {
        if (place < start || place >= start + count) {
            count = 0
            start = place
            count = bytes.read(place, buffer, 0, buffer.size, check).coerceAtLeast(0)
        }
        return (start + count - place).toInt()
    }

    override fun read(): Int = if (ready() <= 0) -1 else buffer[(place++ - start).toInt()].toInt() and 0xFF

    override fun read(target: ByteArray, offset: Int, length: Int): Int {
        if (length == 0) return 0
        val size = minOf(ready(), length)
        if (size <= 0) return -1
        System.arraycopy(buffer, (place - start).toInt(), target, offset, size)
        place += size
        return size
    }

    override fun skip(distance: Long): Long { val size = distance.coerceIn(0, bytes.size - place); place += size; return size }
    override fun available(): Int = if (place in start until start + count) (start + count - place).toInt() else 0
}

/** Сюда библиотека складывает готовый звук. Всё остальное, что она умеет делать со своим буфером, нам не нужно */
private class Sink(private val put: (ByteArray, Long) -> Unit) : AudioFrameBuffer {
    override fun consume(frame: AudioFrame) {
        val data = ByteArray(frame.dataLength)
        frame.getData(data, 0)
        put(data, frame.timecode)
    }

    override fun rebuild(rebuilder: AudioFrameRebuilder) = Unit
    override fun getRemainingCapacity() = 1
    override fun getFullCapacity() = 1
    override fun waitForTermination() = Unit
    override fun setTerminateOnEmpty() = Unit
    override fun setClearOnInsert() = Unit
    override fun hasClearOnInsert() = false
    override fun clear() = Unit
    override fun lockBuffer() = Unit
    override fun hasReceivedFrames() = true
    override fun getLastInputTimecode(): Long? = null
    override fun provide(): AudioFrame? = null
    override fun provide(timeout: Long, unit: TimeUnit): AudioFrame? = null
    override fun provide(target: MutableAudioFrame) = false
    override fun provide(target: MutableAudioFrame, timeout: Long, unit: TimeUnit) = false
}
