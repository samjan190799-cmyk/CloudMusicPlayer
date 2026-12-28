package com.samvel.cloudmusicplayer.player

import android.app.ActivityManager
import android.media.AudioManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.SystemClock
import android.text.format.Formatter
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import com.samvel.cloudmusicplayer.BuildConfig
import com.samvel.cloudmusicplayer.app
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Downloader
import com.samvel.cloudmusicplayer.core.Http
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.core.SoundException
import com.samvel.cloudmusicplayer.core.StreamFinder
import com.samvel.cloudmusicplayer.core.YouTubeLinks
import com.samvel.cloudmusicplayer.core.await
import com.samvel.cloudmusicplayer.phone.Journal
import java.io.IOException
import java.io.InterruptedIOException
import java.net.UnknownHostException
import java.security.cert.CertificateExpiredException
import java.security.cert.CertificateNotYetValidException
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.TimeUnit
import javax.net.ssl.SSLException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.Request

/**
 * «Проверка звука»: весь путь песни — от интернета до колонок — по шагам. Где встало, там и причина.
 * Нужна прежде всего на магнитолах: журнал оттуда не прислать, а сфотографировать экран — легко
 */
object SoundCheck {
    enum class State { Waiting, Running, Good, Bad }

    data class Step(val title: String, val state: State = State.Waiting, val about: String = "")

    /** `verdict` — итог простыми словами: что не так и что делать. Пока проверка идёт, его нет */
    data class Report(val steps: List<Step>, val verdict: String? = null) {
        val isRunning get() = steps.any { it.state == State.Running }
        val isGood get() = steps.all { it.state == State.Good }
    }

    private class Broken(about: String, val advice: String) : Exception(about)

    private class Work(val title: String, val run: suspend () -> String)

    private val works = listOf(
        Work("Интернет", ::internet), Work("YouTube", ::youtube), Work(PROGRAM, ::program),
        Work("Песня", ::song), Work("Загрузка", { load() }), Work("Звук", ::sound),
    )
    private val shown = MutableStateFlow(Report(works.map { Step(it.title) }))
    val report: StateFlow<Report> = shown.asStateFlow()
    private var job: Job? = null

    /** На чём проверяем, если своей песни в плеере нет */
    private val sample = Song.youTube("dQw4w9WgXcQ", "Never Gonna Give You Up", "Rick Astley", 213)
    private var checked = sample
    private var found: StreamFinder.Sound? = null

    fun start() {
        if (job?.isActive == true) return
        shown.value = Report(works.map { Step(it.title) })
        job = Playback.scope.launch {
            for ((index, work) in works.withIndex()) {
                mark(index, State.Running)
                try {
                    mark(index, State.Good, withContext(Dispatchers.Default) { work.run() })
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    mark(index, State.Bad, e.message ?: e.javaClass.simpleName)
                    shown.value = shown.value.copy(verdict = (e as? Broken)?.advice ?: PHOTO)
                    return@launch
                }
            }
            shown.value = shown.value.copy(verdict = "Всё работает: только что прозвучало начало песни «${checked.title}». Не слышно — прибавьте громкость и проверьте, что выбран звук приложений, а не радио или Bluetooth")
        }
    }

    fun stop() {
        job?.cancel()
        job = null
        if (shown.value.isRunning) shown.value = Report(works.map { Step(it.title) })
    }

    private fun mark(index: Int, state: State, about: String = "") {
        if (state != State.Running) Core.log("Проверка звука: ${works[index].title} — ${if (state == State.Good) "хорошо" else "не вышло"}, $about")
        shown.value = shown.value.copy(steps = shown.value.steps.mapIndexed { at, step -> if (at == index) step.copy(state = state, about = about) else step })
    }

    // MARK: Шаги

    private suspend fun internet(): String {
        if (Core.isClockWrong) throw Broken("На часах $date", CLOCK)
        val catalog = open("https://api.deezer.com/infos").recoverCatching { open("https://itunes.apple.com/lookup?id=1").getOrThrow() }
        catalog.onSuccess { (_, ms) -> return "${network()}, ответ за $ms мс" }
        val (_, ms) = open(YOUTUBE).getOrElse { throw broken(it, "Интернета нет. Подключите Wi-Fi или раздайте интернет с телефона и повторите проверку") }
        return "${network()}, ответ за $ms мс, но каталог песен не открывается"
    }

    private suspend fun youtube(): String {
        val (status, ms) = open(YOUTUBE).getOrElse { throw broken(it, CLOSED) }
        if (status !in 200..399) throw Broken("ответил отказом ($status)", CLOSED)
        return "открывается, ответ за $ms мс"
    }

    private suspend fun program(): String {
        val started = SystemClock.elapsedRealtime()
        if (YouTubeLinks.isReady) return "готово"
        YouTubeLinks.warmUp(isUrgent = true)
        if (YouTubeLinks.isReady) return "готово за ${seconds(started)} с"
        val problem = YouTubeLinks.problem
        throw if (problem == YouTubeLinks.OFFLINE) Broken("связь оборвалась", SLOW) else Broken(problem ?: "не получилась", PHOTO)
    }

    /** Песня из плеера: включить не вышло именно её. А если дело только в ней — общая для всех */
    private suspend fun song(): String {
        var note = ""
        val mine = Playback.state.value.takeIf { !it.isLive }?.song
        for (song in listOfNotNull(mine, sample)) {
            val answer = StreamFinder.sound(song)
            val sound = answer.getOrNull()
            if (sound != null) {
                checked = song
                found = sound
                return "$note«${song.title}», ${if (sound.stream.isOpus) "Opus" else "AAC"}${sound.stream.length?.let { ", ${size(it)}" } ?: ""}"
            }
            val problem = answer.exceptionOrNull() as? SoundException
            val about = problem?.message ?: "звук не нашёлся"
            if (problem?.isOffline == true) throw Broken(about, SLOW)
            if (problem?.isRefused == true) throw Broken(about, "YouTube временно не отдаёт песни этому адресу. Подождите час или подключите другую сеть — например, раздайте интернет с телефона")
            if (song === sample) throw Broken("$note$about", PHOTO)
            note = "«${song.title}»: ${about.replaceFirstChar { it.lowercase() }}. Взяли другую: "
        }
        throw Broken("песни нет", PHOTO)
    }

    /** Первый мегабайт — столько плеер и сам берёт за раз. После отказа он пробует ещё раз с новой ссылкой — проверка тоже */
    private suspend fun load(isRetry: Boolean = false): String {
        val sound = found ?: throw Broken("ссылки нет", PHOTO)
        val started = SystemClock.elapsedRealtime()
        val wanted = minOf(sound.stream.length ?: Downloader.CHUNK, Downloader.CHUNK)
        val (status, bytes) = try {
            withContext(Dispatchers.IO) {
                val call = Http.client.newCall(Request.Builder().url(sound.stream.url).header("Range", "bytes=0-${wanted - 1}").build())
                call.timeout().timeout(40, TimeUnit.SECONDS)
                call.await().use { it.code to if (it.isSuccessful) it.body.bytes().size.toLong() else 0L }
            }
        } catch (e: IOException) {
            throw broken(e, SLOW)
        }
        if (bytes > 0) return "${size(bytes)} за ${seconds(started)} с${if (isRetry) ", со второго раза" else ""}"
        if (isRetry) throw Broken("отказ ($status)", REFUSED)
        StreamFinder.forget(sound.videoId)
        found = StreamFinder.sound(checked).getOrNull()
        return load(isRetry = true)
    }

    private suspend fun sound(): String = withContext(Dispatchers.Main) {
        val audio = app.getSystemService(AudioManager::class.java)
        if (audio.mode != AudioManager.MODE_NORMAL) throw Broken("идёт звонок", "Закончите звонок и повторите проверку")
        val volume = audio.getStreamVolume(AudioManager.STREAM_MUSIC)
        val loudness = "громкость $volume из ${audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)}"
        val wasOn = Playback.state.value.isPlaying
        Playback.pause()
        SongSource.songs[PLACE] = checked
        val player = Playback.build()
        var isFree = true
        try {
            player.addListener(object : Player.Listener {
                override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
                    if (playWhenReady || reason != Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_FOCUS_LOSS || !isFree) return
                    isFree = false
                    Playback.playAnyway(player)
                }
            })
            player.setMediaItem(MediaItem.fromUri(SongSource.address(PLACE)))
            player.prepare()
            player.play()
            withTimeoutOrNull(30_000) { while (player.currentPosition < 3_000 && player.playerError == null) delay(100) }
            player.playerError?.let { throw Broken("${Playback.explain(it)} (${it.errorCodeName})", PHOTO) }
            val format = player.audioFormat
            if (player.currentPosition < 3_000 || format == null) throw Broken(if (format == null) "плеер молчит: звук не распознан" else "плеер остановился на ${player.currentPosition} мс, $loudness", PHOTO)
            if (volume == 0) throw Broken(loudness, "Песня играет, но громкость на нуле — прибавьте её")
            "${format.sampleRate} Гц, $loudness${if (isFree) "" else ", система не дала права на звук, но песня играет"}"
        } finally {
            player.release()
            SongSource.songs.remove(PLACE)
            if (wasOn) Playback.player.play()
        }
    }

    // MARK: Мелочи

    /** Открывается ли адрес: код ответа и за сколько миллисекунд */
    private suspend fun open(url: String): Result<Pair<Int, Long>> {
        val started = SystemClock.elapsedRealtime()
        return try {
            val call = Http.client.newCall(Request.Builder().url(url).build())
            call.timeout().timeout(12, TimeUnit.SECONDS)
            val status = call.await().use { it.code }
            Result.success(status to SystemClock.elapsedRealtime() - started)
        } catch (e: IOException) {
            Result.failure(e)
        }
    }

    private fun broken(e: Throwable, advice: String): Broken {
        val causes = generateSequence(e) { it.cause }.toList()
        val isClock = causes.any { it is CertificateNotYetValidException || it is CertificateExpiredException }
        val about = when {
            isClock -> "на часах $date"
            causes.any { it is SSLException } -> "защищённое соединение не установилось"
            causes.any { it is UnknownHostException } -> "адрес не нашёлся"
            causes.any { it is InterruptedIOException } -> "ответа нет"
            else -> "связи нет"
        }
        return Broken("$about (${causes.last().run { "${javaClass.simpleName}${message?.let { ": " + it.replace(Regex("\\s+"), " ").take(90) } ?: ""}" }})", if (isClock) CLOCK else advice)
    }

    private fun network(): String {
        val manager = app.getSystemService(ConnectivityManager::class.java)
        val network = manager.getNetworkCapabilities(manager.activeNetwork) ?: return "сеть неизвестная"
        val kind = when {
            network.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "Wi-Fi"
            network.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "сим-карта"
            network.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "кабель"
            network.hasTransport(NetworkCapabilities.TRANSPORT_BLUETOOTH) -> "Bluetooth"
            else -> "есть"
        }
        return if (network.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) "$kind через VPN" else kind
    }

    private fun seconds(started: Long) = "${(SystemClock.elapsedRealtime() - started) / 100 / 10.0}".replace('.', ',')
    private fun size(bytes: Long) = Formatter.formatShortFileSize(app, bytes)
    private val date: String get() = SimpleDateFormat("dd.MM.yyyy HH:mm", Locale.ROOT).format(Date(Core.now()))

    /** Что за устройство: по снимку экрана это должно быть видно вместе с итогом */
    val device: String get() {
        val memory = ActivityManager.MemoryInfo().also { app.getSystemService(ActivityManager::class.java).getMemoryInfo(it) }
        return "${Build.MANUFACTURER} ${Build.MODEL} · Android ${Build.VERSION.RELEASE} (${Build.VERSION.SDK_INT}) · ${Build.SUPPORTED_ABIS.first()}\n" +
            "CloudPlayer ${BuildConfig.VERSION_NAME} · память ${size(memory.totalMem)}, свободно ${size(memory.availMem)} · $date"
    }

    /** Всё сразу — чтобы отправить */
    val text: String get() = shown.value.run {
        steps.joinToString("\n") { "${when (it.state) { State.Good -> "+"; State.Bad -> "−"; else -> "?" }} ${it.title}: ${it.about.ifEmpty { "не проверено" }}" } +
            (verdict?.let { "\n$it" } ?: "") + "\n\n$device\n\n${Journal.text.lines().takeLast(120).joinToString("\n")}"
    }

    const val PROGRAM = "Подготовка YouTube"
    private const val PLACE = "check"
    private const val YOUTUBE = "https://www.youtube.com/generate_204"
    private const val CLOCK = "Сбились дата и время: с такой датой сайты не открываются. Поправьте их в настройках устройства и повторите проверку"
    private const val CLOSED = "Интернет есть, а YouTube не открывается: его закрывает оператор или сама сеть. Подключите другую — например, раздайте интернет с телефона"
    private const val SLOW = "Связь слишком медленная или обрывается. Подключите другую сеть и повторите проверку"
    private const val REFUSED = "YouTube дал ссылку, но сам звук не отдаёт. Подождите несколько минут или подключите другую сеть"
    private const val PHOTO = "Дальше песня не проходит. Сфотографируйте этот экран и пришлите: по нему видно, что мешает"
}
