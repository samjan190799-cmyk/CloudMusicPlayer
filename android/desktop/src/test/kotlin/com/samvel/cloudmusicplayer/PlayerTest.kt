package com.samvel.cloudmusicplayer

import com.samvel.cloudmusicplayer.phone.Connection
import com.samvel.cloudmusicplayer.phone.Words
import com.samvel.cloudmusicplayer.player.Playback
import com.samvel.cloudmusicplayer.player.Engine
import com.samvel.cloudmusicplayer.player.Time
import java.nio.file.Files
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

/** Наушники выдернули: песня остаётся та же, а человек видит, что делать */
class SpeakersTest : PlayerTest() {
    @Test
    fun speakers() {
        Playback.play(songs, 1)
        Playback.seek(30_000)
        check("Песня играет", isSounding())
        Silence.isMissing = true
        check("Колонок не стало — стоим на той же песне и говорим, что делать", live(15.0) { state.problem == Words.NO_SPEAKERS } && state.song == songs[1] && !state.isPlaying, "$now, ${state.problem}")
        val place = Playback.position
        check("Место песни не потерялось", place in 30_000..45_000)
        Playback.toggle()
        check("Нажали ▶ без колонок — та же песня и та же подсказка", live(15.0) { state.problem == Words.NO_SPEAKERS } && state.song == songs[1], "$now, ${state.problem}")
        Silence.isMissing = false
        Playback.toggle()
        check("Подключили и нажали ▶ — играет дальше", isSounding() && state.song == songs[1] && Playback.position >= place - 500 && state.problem == null)
        end()
    }
}

class DownloadTest : PlayerTest() {
    @Test fun download() = downloadCase()
}

class RadioTest : PlayerTest() {
    override fun everyMoment() = inventVideos()
    @Test fun radio() = radioCase()
}
