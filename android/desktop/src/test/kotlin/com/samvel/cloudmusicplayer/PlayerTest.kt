package com.samvel.cloudmusicplayer

import com.samvel.cloudmusicplayer.phone.Connection
import com.samvel.cloudmusicplayer.phone.Words
import com.samvel.cloudmusicplayer.player.Engine
import com.samvel.cloudmusicplayer.player.Playback
import com.samvel.cloudmusicplayer.player.Time
import com.samvel.cloudmusicplayer.player.Volume
import java.nio.file.Files
import kotlin.concurrent.thread
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.setMain
import org.junit.Test

/** Программа запускается, как у человека, но в пустой папке, с ненастоящими колонками и часами, которые двигает проверка */
@OptIn(ExperimentalCoroutinesApi::class)
internal fun launchProgram(): Stage {
    System.setProperty("cloudplayer.home", Files.createTempDirectory("cloudplayer").toString())
    val stage = Stage()
    Dispatchers.setMain(stage)
    Time.clock = { stage.now }
    Time.dispatcher = stage
    Engine.output = ::Silence
    Connection.look = { true }
    Program.start()
    return stage
}

/**
 * Плеер компьютера: настоящие `SoundPlayer`, загрузка и раскодирование, только колонки ненастоящие. Проверки — в `common/test`.
 * `./gradlew :desktop:test --tests '*QueueTest'`
 */
abstract class PlayerTest : PlayerCases() {
    private val stage = launchProgram()

    override fun idle(milliseconds: Long) = stage.idle(milliseconds)
    override fun online(isOnline: Boolean) { Connection.look = { isOnline }; Connection.refresh() }
}

class QueueTest : PlayerTest() {
    @Test fun queue() = queueCase()
}

class SleepTest : PlayerTest() {
    @Test fun sleep() = sleepCase()
}

class AirTest : PlayerTest() {
    @Test fun air() = airCase()
}

/** Громкость и колонки: наушники выдернули — песня остаётся та же, а человек видит, что делать */
abstract class AnySpeakersTest(private val isDirect: Boolean) : PlayerTest() {
    @Test
    fun speakers() {
        Silence.isDirect = isDirect
        Playback.play(songs, 1)
        Playback.seek(20_000)
        check("Песня играет", isSounding())
        val full = loudness()
        Volume.set(0.5f)
        val half = loudness()
        check("Ползунок громкости на середине — отсчёты вчетверо меньше", full > 1_000 && half in full * 22 / 100..full * 28 / 100, "$full → $half")
        Volume.toggle()
        check("Звук выключили — тишина, а песня идёт", loudness() == 0 && isSounding())
        Volume.toggle()
        Volume.set(1f)
        val again = loudness()
        check("Вернули громкость", again in full * 85 / 100..full * 115 / 100, "$full → $again")

        if (isDirect) {
            Silence.isMissing = true
            val before = Playback.position
            thread { Thread.sleep(500); Silence.isMissing = false }
            check("Наушники сняли, остались динамики — песня играет дальше", live(60.0) { Playback.position > before + 3_000 } && state.song == songs[1] && state.isPlaying && state.problem == null)
        }

        Playback.seek(30_000)
        check("Перемотали — играет", isSounding())
        Silence.isMissing = true
        check("Колонок не стало — стоим на той же песне и говорим, что делать", live(30.0) { state.problem == Words.NO_SPEAKERS } && state.song == songs[1] && !state.isPlaying, "$now, ${state.problem}")
        val place = Playback.position
        check("Место песни не потерялось", place in 30_000..45_000)
        Playback.toggle()
        check("Нажали ▶ без колонок — та же песня и та же подсказка", live(15.0) { state.problem == Words.NO_SPEAKERS } && state.song == songs[1], "$now, ${state.problem}")
        Silence.isMissing = false
        Playback.toggle()
        check("Подключили и нажали ▶ — играет дальше", isSounding() && state.song == songs[1] && Playback.position >= place - 500 && state.problem == null)
        end()
    }

    /** Самый громкий отсчёт за секунду, когда перемены уже дошли до колонок */
    private fun loudness(): Int { live(2.0); Silence.loudest = 0; live(1.0); return Silence.loudest }
}

/** Колонки Windows напрямую */
class SpeakersTest : AnySpeakersTest(isDirect = true)

/** Через Java: о пропаже колонок она не говорит, а громкость меняет сама программа */
class JavaSpeakersTest : AnySpeakersTest(isDirect = false)

class DownloadTest : PlayerTest() {
    @Test fun download() = downloadCase()
}

class RadioTest : PlayerTest() {
    override fun everyMoment() = inventVideos()
    @Test fun radio() = radioCase()
}
