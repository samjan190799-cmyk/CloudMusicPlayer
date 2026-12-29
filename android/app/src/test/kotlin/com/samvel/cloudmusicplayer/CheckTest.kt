package com.samvel.cloudmusicplayer

import android.media.AudioManager
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Http
import com.samvel.cloudmusicplayer.core.JsEngine
import com.samvel.cloudmusicplayer.core.JsSession
import com.samvel.cloudmusicplayer.core.YouTubeLinks
import com.samvel.cloudmusicplayer.phone.Journal
import com.samvel.cloudmusicplayer.phone.Messages
import com.samvel.cloudmusicplayer.player.Playback
import com.samvel.cloudmusicplayer.player.SoundCheck
import com.samvel.cloudmusicplayer.player.SoundCheck.State
import kotlinx.coroutines.delay
import okhttp3.HttpUrl
import org.junit.Test
import org.robolectric.Shadows.shadowOf

/** JavaScript здесь ненастоящий: библиотека приложения собрана для Android, на компьютере её не запустить. Сам он проверен в `:core` */
class FakeJs(private val problem: String? = null, private val time: Long = 0) : JsEngine {
    override suspend fun open() = object : JsSession {
        override suspend fun set(name: String, value: String) = Unit
        override suspend fun eval(code: String): String? { delay(time); return if (problem != null) error(problem) else if ("__ytIn" in code) """{"n":"да","sig":"да"}""" else "ok" }
        override fun close() = Unit
    }
}

/** Каталоги и YouTube, откуда радио и волна берут песни: отвечают сразу и одно и то же. `closed` — кто отказывает этой сети */
fun source(url: HttpUrl, closed: Set<String> = emptySet()): Http.Answer? {
    val path = url.encodedPath
    val (name, text) = when {
        "deezer" in url.host && "artist" in path -> "каталог" to """{"data":[{"id":412,"name":"Queen","nb_fan":100}]}"""
        "rss." in url.host -> "чарт" to """{"feed":{"results":[{"id":"1","name":"Песня","artistName":"Исполнитель"}]}}"""
        path.endsWith("/search") -> "поиск YouTube" to """{"contents":[{"playlistRenderer":{"playlistId":"PL1","title":{"simpleText":"Хиты"},"videoCount":"60"}}]}"""
        path.endsWith("/next") -> "похожее с YouTube" to """{"contents":{"twoColumnWatchNextResults":{"playlist":{"playlist":{"contents":[{"playlistPanelVideoRenderer":{"videoId":"abcdefghijk","title":{"simpleText":"Исполнитель - Песня"},"shortBylineText":{"runs":[{"text":"Исполнитель"}]},"lengthText":{"simpleText":"3:20"}}}]}}}}}"""
        else -> return null
    }
    return if (name in closed) Http.Answer(403, "") else Http.Answer(200, text)
}

/** Магнитола: система не даёт права на звук, часы сбились, программа плеера не готовится. «Проверка звука» называет причину */
class CheckTest : PlayerTest() {
    private val audio get() = app.getSystemService(AudioManager::class.java)
    private val report get() = SoundCheck.report.value
    private var closed = emptySet<String>()

    private fun run(): String {
        SoundCheck.start()
        live(90.0) { report.verdict != null }
        return report.steps.joinToString("; ") { "${it.title} ${it.state}: ${it.about}" } + " → ${report.verdict}"
    }

    private fun isBad(title: String, vararg words: String) = report.steps.first { it.state == State.Bad }.title == title && words.all { it in report.steps.first { step -> step.state == State.Bad }.about + report.verdict }

    @Test
    fun check() {
        Core.js = FakeJs()
        Http.gate = { url, _ -> source(url, closed) }
        audio.setStreamVolume(AudioManager.STREAM_MUSIC, 7, 0)
        // Право на звук не дали — песня всё равно играет
        shadowOf(audio).setNextFocusRequestResponse(AudioManager.AUDIOFOCUS_REQUEST_FAILED)
        Playback.play(songs, 1)
        check("Система не дала права на звук — песня играет", isSounding() && state.song == songs[1], "$now; ${Journal.text.lines().takeLast(4).joinToString(" | ")}")
        Playback.pause()
        live(1.0)
        Playback.toggle()
        check("Пауза и снова ▶ — играет", isSounding())
        Playback.next()
        check("Следующая — играет", isSounding() && state.song == songs[2])

        val refused = run()
        check("Проверка без права на звук проходит", report.isGood && "не дала права" in refused, refused)
        shadowOf(audio).setNextFocusRequestResponse(AudioManager.AUDIOFOCUS_REQUEST_GRANTED)
        Playback.play(songs, 0)
        check("Право на звук вернулось — играет", isSounding())
        val good = run()
        check("Всё хорошо — все шаги зелёные", report.isGood && "Песня 1" in good, good)
        // Время здесь идёт быстрее: песня могла и смениться, но молчать музыка не должна
        check("Музыка после проверки играет дальше", isSounding())
        check("Второй раз — программа плеера уже готова", "готово;" in run())
        closed = setOf("поиск YouTube", "похожее с YouTube")
        val partly = run()
        check("Часть источников закрыта — радио и волна обойдутся, но это видно", report.isGood && "не отвечают: поиск YouTube, похожее с YouTube; отвечают: каталог, чарт" in partly, partly)
        closed = emptySet()

        // Звонок: отказ законный. Телефон забирает звук раньше, чем мы его просим
        Playback.player.stop()
        audio.mode = AudioManager.MODE_IN_CALL
        shadowOf(audio).setNextFocusRequestResponse(AudioManager.AUDIOFOCUS_REQUEST_FAILED)
        Playback.play(songs, 3)
        live(3.0)
        check("Идёт звонок — молчим", !state.isPlaying)
        val call = run()
        check("Проверка говорит о звонке", isBad("Звук", "звонок"), call)
        audio.mode = AudioManager.MODE_NORMAL
        shadowOf(audio).setNextFocusRequestResponse(AudioManager.AUDIOFOCUS_REQUEST_GRANTED)

        audio.setStreamVolume(AudioManager.STREAM_MUSIC, 0, 0)
        val quiet = run()
        check("Громкость на нуле", isBad("Звук", "громкость на нуле"), quiet)
        audio.setStreamVolume(AudioManager.STREAM_MUSIC, 7, 0)

        stand.isBroken = true
        val broken = run()
        check("Звук не скачивается", isBad("Загрузка", "Связь"), broken)
        stand.isBroken = false
        stand.refusals.set(1)
        val stale = run()
        check("Ссылка устарела — вторая сработала", report.isGood && "со второго раза" in stale, stale)
        stand.refusals.set(9)
        val denied = run()
        check("YouTube звук не отдаёт", isBad("Загрузка", "отказ (403)", "сам звук не отдаёт"), denied)
        stand.refusals.set(0)
        stand.isOffline = true
        val offline = run()
        check("Ссылки нет", isBad("Песня", "Нет связи с YouTube"), offline)
        stand.isOffline = false
        stand.isRefused = true
        val refusal = run()
        check("YouTube отказал всей сети", isBad("Песня", "отказ", "VPN"), refusal)
        stand.isRefused = false

        YouTubeLinks.releaseMemory()
        Core.files.delete("YouTubeProgram.json", cache = true)
        Core.js = FakeJs("Unexpected token '??='")
        val js = run()
        check("Программа плеера не разобралась — причина видна", isBad("Подготовка YouTube", "??=", "Сфотографируйте"), js)

        Core.released = Core.now() + 30 * 86_400_000L
        val clock = run()
        check("Часы сбились", isBad("Интернет", "На часах", "дата и время"), clock)
        Core.released = 0
        SoundCheck.start()
        live(0.2)
        SoundCheck.stop()
        check("Ушли с экрана — проверка остановилась", report.steps.all { it.state == State.Waiting } && report.verdict == null)
        println(SoundCheck.device)
        println(Messages.current.value?.text)
        end()
    }
}
