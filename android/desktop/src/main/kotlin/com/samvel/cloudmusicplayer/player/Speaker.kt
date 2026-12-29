package com.samvel.cloudmusicplayer.player

import com.samvel.cloudmusicplayer.core.Core
import java.nio.ByteBuffer
import java.nio.ByteOrder
import javax.sound.sampled.AudioFormat
import javax.sound.sampled.AudioSystem
import javax.sound.sampled.SourceDataLine
import kotlin.concurrent.thread

/** Куда уходит звук: в колонки, а в проверках — никуда, но с той же скоростью */
internal interface Output {
    fun open()
    fun start()
    /** Замолчать, не забывая того, что ещё не прозвучало */
    fun stop()
    fun flush()
    /** Сколько байт примет сразу */
    val space: Int
    fun write(data: ByteArray, size: Int)
    /** Сколько отсчётов прозвучало после открытия или `flush` */
    val played: Long
    /** Колонки пропали: их надо открывать заново */
    val isLost: Boolean get() = false
    /** Громкость сразу для всего, даже для отданного раньше: 0…1. false — колонки её менять не умеют */
    fun volume(level: Float): Boolean = false
    fun close()
}

/** Звук через Java — для проверок на Linux и запасной для Windows: после заминки он там молчит до секунды */
internal class LineOutput : Output {
    @Volatile private var line: SourceDataLine? = null
    @Volatile private var base = 0L

    override fun open() {
        val format = AudioFormat(Sound.RATE.toFloat(), 16, 2, true, false)
        line = AudioSystem.getSourceDataLine(format).apply { open(format, Sound.RATE * Sound.FRAME * BUFFER_MS / 1000) }
        base = 0
    }

    override fun start() { line?.start() }
    override fun stop() { line?.stop() }
    override fun flush() { line?.run { flush(); base = longFramePosition } }
    override val space get() = line?.available() ?: 0
    override fun write(data: ByteArray, size: Int) { line?.write(data, 0, size) }
    override val played get() = line?.let { it.longFramePosition - base } ?: 0
    override fun close() { line?.close(); line = null }

    private companion object { const val BUFFER_MS = 200 }
}

/** Отдаёт звук колонкам: без щели между песнями, с выбранной скоростью, эквалайзером и громкостью. Всё это — в своём потоке */
internal class Speaker(private val output: Output, /** Зовётся из потока звука */ private val report: (Event) -> Unit) {
    sealed interface Event {
        /** Заиграла следующая песня — без остановки */
        class Moved(val from: Track, val to: Track) : Event
        /** Звук кончился раньше, чем пришёл новый: связь не успевает */
        class Starved(val track: Track) : Event
        /** Песня прозвучала до конца */
        class Ended(val track: Track) : Event
        /** Прозвучало всё, что успело прийти до ошибки */
        class Failed(val track: Track, val error: Throwable) : Event
        class Titled(val track: Track, val title: String) : Event
        /** Колонок нет, или система не дала их открыть */
        class Broken(val error: Throwable) : Event
    }

    /** Кусочек, уже отданный колонкам: по этим отметкам видно, что слышно сейчас */
    private class Mark(val at: Long, val frames: Int, val track: Track, val turn: Int, val time: Long, val speed: Float)

    private val lock = Object()
    private var track: Track? = null
    private var next: Track? = null
    private var isOn = false
    private var mustFlush = false
    private var isClosed = false
    private val marks = ArrayDeque<Mark>()
    /** Место, на котором остановились, когда отметок уже нет */
    private var held: Triple<Track, Int, Long>? = null
    @Volatile private var isOpen = false
    private var isStarted = false
    private var written = 0L
    /** О какой песне приложение думает, что она звучит */
    private var known: Track? = null

    @Volatile var speed = 1f
    @Volatile var volume = 1f
    private val stretcher = Stretcher()
    private val shaper = SoundShaper()
    /** Во сколько раз тише последний отданный отсчёт */
    private var gain = 0f
    /** Громкость, которая сейчас у колонок, и меняют ли они её сами */
    private var level = 0f
    private var isTheirs = false
    private var late = 0L
    private val shaped = ByteBuffer.allocate(MAX).order(ByteOrder.LITTLE_ENDIAN)

    init { thread(name = "Звук", isDaemon = true, priority = Thread.MAX_PRIORITY) { work() } }

    // MARK: Команды — из главного потока

    /** Играть с этого места: всё, что было отдано колонкам раньше, забыть */
    fun play(track: Track?) = synchronized(lock) {
        this.track = track
        known = track
        next = null
        mustFlush = true
        held = null
        marks.clear()
        lock.notifyAll()
    }

    /** Что играть следом без щели. false — играет уже не `current`: вот-вот придёт `Moved` */
    fun follow(current: Track?, track: Track?): Boolean = synchronized(lock) {
        if (this.track !== current) return false
        next = track
        lock.notifyAll()
        true
    }

    fun turn(isOn: Boolean) = synchronized(lock) { this.isOn = isOn; lock.notifyAll() }
    fun close() = synchronized(lock) { isClosed = true; lock.notifyAll() }

    /** Какое место песни слышно, мс. null — она ещё не зазвучала */
    fun position(track: Track): Long? = synchronized(lock) {
        val mark = audible() ?: return held?.takeIf { it.first === track && it.second == track.turn }?.third
        if (mark.track !== track || mark.turn != track.turn) null else mark.time + place(mark)
    }

    // MARK: Поток звука

    private fun audible(): Mark? {
        if (marks.isEmpty()) return null
        val played = if (isOpen) output.played else 0
        while (marks.size > 1 && marks[1].at <= played) marks.removeFirst()
        return marks.first()
    }

    /** Сколько отметка уже звучит, мс */
    private fun place(mark: Mark): Long = ((output.played - mark.at).coerceIn(0, mark.frames.toLong()) * 1000 * mark.speed / Sound.RATE).toLong()

    /** Запомнить место: отметки сейчас пропадут */
    private fun hold() { if (isOpen) audible()?.let { held = Triple(it.track, it.turn, it.time + place(it)) }; marks.clear() }

    private fun forget() {
        written = 0
        isStarted = false
        gain = 0f
        level = volume * Volume.gain
        if (isOpen) isTheirs = output.volume(level)
        stretcher.reset()
        shaper.start(Sound.RATE, 2)
    }

    private fun shut() {
        hold()
        if (isOpen) { runCatching { output.stop() }; runCatching { output.close() } }
        isOpen = false
        forget()
    }

    private fun work() {
        var isReading = false
        while (true) {
            val current = synchronized(lock) {
                while (!(isOn && track != null) || mustFlush) {
                    if (isClosed) { shut(); return }
                    if (mustFlush) {
                        mustFlush = false
                        if (isOpen) { output.stop(); output.flush() }
                        forget()
                    } else {
                        pause()
                    }
                }
                track!!
            }
            if (!isOpen && !open()) continue
            val piece = current.take()
            if (piece != null) { isReading = true; play(current, piece); continue }
            if (isReading && current.isOver) { isReading = false; rest(current) }
            quiet(current)
        }
    }

    /** Громкость меняем понемногу: иначе слышен щелчок */
    private fun adjust() {
        val goal = volume * Volume.gain
        if (!isTheirs || goal == level) return
        level += (goal - level).coerceIn(-0.08f, 0.08f)
        output.volume(level)
    }

    /** Музыка стоит. Если надолго — колонки отдаём: незачем держать их открытыми */
    private fun pause() {
        if (isStarted) {
            // Затихаем за мгновение, а потом так же нарастаем: обрыв на полном звуке слышен как щелчок
            while (isTheirs && level > 0 && !mustFlush && !isClosed && !output.isLost) { level = (level - 0.25f).coerceAtLeast(0f); output.volume(level); lock.wait(8) }
            output.stop()
            isStarted = false
        }
        val since = Time.now
        while (!isClosed && !mustFlush && !(isOn && track != null)) {
            if (isOpen && Time.now - since > REST) shut()
            lock.wait(if (isOpen) 500 else 0)
        }
    }

    /** `isAgain` — колонки только что были: найти им замену Windows успевает не сразу, поэтому пробуем пару секунд */
    private fun open(isAgain: Boolean = false): Boolean {
        for (rest in (if (isAgain) 6 else 0) downTo 0) try {
            output.open()
            synchronized(lock) { isOpen = true; forget() }
            return true
        } catch (e: Exception) {
            if (rest > 0) { synchronized(lock) { lock.wait(300); if (isClosed || mustFlush || !isOn) return false }; continue }
            Core.log("Звук: колонки не открылись — ${e.message ?: e.javaClass.simpleName}")
            synchronized(lock) { shut(); isOn = false }
            report(Event.Broken(e))
        }
        return false
    }

    /** Кусочки кончились: ждём новых, переходим к следующей песне или сообщаем, что звука больше нет */
    private fun quiet(current: Track) {
        val event = synchronized(lock) {
            if (mustFlush || isClosed || !isOn || track !== current || !current.isEmpty) return
            val error = current.error
            val following = next
            if (current.isOver && following != null && !following.isEmpty) { track = following; next = null; return }
            // Отданное колонкам ещё звучит, а если его мало для начала — пора начинать и с этим
            if (output.played < written && !output.isLost) {
                if (!isStarted) { output.start(); isStarted = true }
                tell()
                adjust()
                lock.wait(5)
                return
            }
            tell()
            isOn = false
            if (isStarted) { output.stop(); isStarted = false }
            if (error != null) Event.Failed(current, error) else if (current.isOver) Event.Ended(current) else Event.Starved(current)
        }
        report(event)
    }

    /** Слышно уже другую песню — говорим об этом приложению */
    private fun tell() {
        val heard = audible()?.track ?: return
        val from = known ?: return
        if (heard === from) return
        known = heard
        report(Event.Moved(from, heard))
    }

    private fun play(current: Track, piece: Piece) {
        piece.title?.let { report(Event.Titled(current, it)) }
        val now = speed
        val (data, size) = stretcher.work(piece.data, now)
        send(current, piece.turn, piece.time, now, data, size)
    }

    /** Песня кончилась, а ускорение держит её последние мгновения у себя */
    private fun rest(current: Track) {
        if (!current.isOver) return
        val (data, size) = stretcher.finish()
        val last = synchronized(lock) { marks.lastOrNull() } ?: return
        send(current, last.turn, last.time, last.speed, data, size)
    }

    private fun send(current: Track, turn: Int, time: Long, speed: Float, data: ByteArray, size: Int) {
        if (size == 0) return
        shaped.clear()
        shaper.work(ByteBuffer.wrap(data, 0, size).order(ByteOrder.LITTLE_ENDIAN), shaped)
        // После перемотки звук нарастает: иначе слышен щелчок. А громкость, если её не умеют менять колонки, меняем здесь
        val goal = if (isTheirs) 1f else volume * Volume.gain
        val frames = size / Sound.FRAME
        val step = (goal - gain) / frames
        for (frame in 0 until frames) {
            val factor = gain + step * (frame + 1)
            if (factor != 1f) for (channel in 0..1) { val at = frame * Sound.FRAME + channel * 2; shaped.putShort(at, (shaped.getShort(at) * factor).toInt().toShort()) }
        }
        gain = goal
        var seen = -1L
        var moved = Time.now
        synchronized(lock) {
            while (true) {
                if (!isOn) pause()
                if (mustFlush || isClosed || track !== current) return
                if (!isOpen || output.space >= size) break
                if (!isStarted) { output.start(); isStarted = true }
                tell()
                adjust()
                lock.wait(5)
                val played = output.played
                if (played != seen) { seen = played; moved = Time.now }
                // Колонки перестали брать звук: наушники отключили, устройство пропало
                if (output.isLost || Time.now - moved > 2_000) { Core.log("Звук: колонки пропали — открываем заново"); shut() }
            }
        }
        if (!isOpen && !open(isAgain = true)) return
        // Запас кончился, а колонки ждали: в этом месте слышна щель. Пишем о ней в журнал, но не чаще раза в 10 секунд
        if (isStarted && output.played >= written && Time.now - late > 10_000) { late = Time.now; Core.log("Звук: компьютер не успел с порцией звука") }
        output.write(shaped.array(), size)
        synchronized(lock) {
            if (mustFlush) return
            marks += Mark(written, frames, current, turn, time, speed)
            written += frames
            if (!isStarted && written - output.played >= PREFILL) { output.start(); isStarted = true }
            tell()
        }
    }

    private companion object {
        /** Самый длинный кусок: ускорение отдаёт звук порциями покрупнее */
        const val MAX = 64 * 1024
        const val PREFILL = Sound.RATE * 60L / 1000
        const val REST = 10_000L
    }
}
