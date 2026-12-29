package com.samvel.cloudmusicplayer

import com.samvel.cloudmusicplayer.player.Output
import com.samvel.cloudmusicplayer.player.Time
import java.util.PriorityQueue
import javax.sound.sampled.LineUnavailableException
import kotlin.coroutines.CoroutineContext
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.Delay
import kotlinx.coroutines.DisposableHandle
import kotlinx.coroutines.InternalCoroutinesApi
import kotlinx.coroutines.MainCoroutineDispatcher
import kotlinx.coroutines.Runnable

/** Главный поток проверок: часы в нём стоят, пока их не подвинут, поэтому песню в сто секунд слышно за несколько */
@OptIn(InternalCoroutinesApi::class)
internal class Stage : MainCoroutineDispatcher(), Delay {
    private class Work(val at: Long, val order: Long, val run: Runnable)

    private val home = Thread.currentThread()
    private val works = PriorityQueue<Work>(compareBy({ it.at }, { it.order }))
    private var count = 0L
    @Volatile var now = System.nanoTime() / 1_000_000
        private set

    override val immediate: MainCoroutineDispatcher = object : MainCoroutineDispatcher(), Delay by this@Stage {
        override val immediate get() = this
        override fun isDispatchNeeded(context: CoroutineContext) = Thread.currentThread() !== home
        override fun dispatch(context: CoroutineContext, block: Runnable) = this@Stage.dispatch(context, block)
    }

    override fun dispatch(context: CoroutineContext, block: Runnable) { put(0, block) }

    override fun scheduleResumeAfterDelay(timeMillis: Long, continuation: CancellableContinuation<Unit>) {
        val work = put(timeMillis) { with(continuation) { resumeUndispatched(Unit) } }
        continuation.invokeOnCancellation { drop(work) }
    }

    override fun invokeOnTimeout(timeMillis: Long, block: Runnable, context: CoroutineContext): DisposableHandle {
        val work = put(timeMillis, block)
        return DisposableHandle { drop(work) }
    }

    private fun put(delay: Long, run: Runnable): Work = synchronized(works) { Work(now + delay.coerceIn(0, 1L shl 40), count++, run).also(works::add) }
    private fun drop(work: Work) { synchronized(works) { works.remove(work) } }

    fun idle(milliseconds: Long) {
        val until = now + milliseconds
        while (true) {
            val work = synchronized(works) { works.peek()?.takeIf { it.at <= until }?.also { works.remove() } } ?: break
            if (work.at > now) now = work.at
            work.run.run()
        }
        now = until
    }
}

/** Колонки без звука: «играют» ровно столько, сколько времени прошло в проверке */
internal class Silence : Output {
    private var since = -1L
    private var before = 0L
    private var written = 0L
    private var isOpen = false
    private var level = 1f

    @Synchronized override fun open() { if (isMissing) throw LineUnavailableException("нет колонок"); isOpen = true; before = 0; written = 0; since = -1 }
    @Synchronized override fun start() { if (since < 0) since = Time.now }
    @Synchronized override fun stop() { before = played; since = -1 }
    @Synchronized override fun flush() { before = 0; written = 0; if (since >= 0) since = Time.now }
    @Synchronized override fun close() { isOpen = false }
    override val space: Int @Synchronized get() = SIZE - ((written - played) * 4).toInt()
    override val played: Long @Synchronized get() {
        val now = minOf(written, before + if (since < 0) 0 else (Time.now - since) * 48)
        // Наушники выдернули: счёт замирает
        if (isMissing) { before = now; since = -1 }
        return now
    }

    @Synchronized override fun write(data: ByteArray, size: Int) {
        check(isOpen) { "Колонки закрыты" }
        // Звук кончился, колонки молчали — время молчания песней не считается
        if (since >= 0 && played == written) { before = written; since = Time.now }
        written += size / 4
        loudest = maxOf(loudest, ((0 until size step 2).maxOf { kotlin.math.abs((data[it].toInt() and 0xFF) or (data[it + 1].toInt() shl 8)) } * level).toInt())
    }

    override val isLost get() = isDirect && isMissing
    @Synchronized override fun volume(level: Float): Boolean { if (isDirect) this.level = level; return isDirect }

    companion object {
        private const val SIZE = 48 * 200 * 4
        /** Самый громкий отсчёт с последнего сброса: видно, что играла не тишина */
        @Volatile var loudest = 0
        /** Колонок нет */
        @Volatile var isMissing = false
        /** Как у Windows напрямую: громкость меняют сами и говорят, что их отключили. false — как через Java */
        @Volatile var isDirect = true
    }
}
