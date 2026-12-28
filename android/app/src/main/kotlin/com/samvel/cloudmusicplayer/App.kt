package com.samvel.cloudmusicplayer

import android.annotation.SuppressLint
import android.app.Activity
import android.app.Application
import android.content.Context
import android.media.MediaCodecList
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.telephony.TelephonyManager
import coil3.ImageLoader
import coil3.PlatformContext
import coil3.SingletonImageLoader
import coil3.disk.DiskCache
import coil3.disk.directory
import coil3.memory.MemoryCache
import coil3.network.okhttp.OkHttpNetworkFetcherFactory
import coil3.request.crossfade
import com.samvel.cloudmusicplayer.core.Account
import com.samvel.cloudmusicplayer.core.Apple
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Http
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.core.LiveRadio
import com.samvel.cloudmusicplayer.core.OwnJs
import com.samvel.cloudmusicplayer.core.SoundFinder
import com.samvel.cloudmusicplayer.core.YouTubeLinks
import com.samvel.cloudmusicplayer.phone.Connection
import com.samvel.cloudmusicplayer.phone.Journal
import com.samvel.cloudmusicplayer.phone.PhoneFiles
import com.samvel.cloudmusicplayer.phone.PhonePrefs
import com.samvel.cloudmusicplayer.phone.ThisDevice
import com.samvel.cloudmusicplayer.player.Downloads
import com.samvel.cloudmusicplayer.player.Equalizer
import com.samvel.cloudmusicplayer.player.Playback
import com.samvel.cloudmusicplayer.ui.Charts
import com.samvel.cloudmusicplayer.ui.Finder
import com.samvel.cloudmusicplayer.ui.LibraryState
import com.samvel.cloudmusicplayer.ui.Live
import com.samvel.cloudmusicplayer.ui.Nav
import java.util.Locale

@SuppressLint("StaticFieldLeak") // контекст всего приложения, а не экрана
lateinit var app: Context
    private set

class App : Application(), SingletonImageLoader.Factory {
    override fun onCreate() {
        super.onCreate()
        app = this
        Core.logger = Journal::add
        Core.prefs = PhonePrefs(this)
        Core.files = PhoneFiles(this)
        Core.js = OwnJs()
        Core.released = BuildConfig.RELEASED
        val hasOpus by lazy { runCatching { MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.any { codec -> !codec.isEncoder && codec.supportedTypes.any { it.equals("audio/opus", ignoreCase = true) } } }.getOrDefault(true) }
        Core.hasOpus = { hasOpus }
        Apple.defaultCountry = homeCountry()
        Library.load()
        LiveRadio.load()
        SoundFinder.load()
        Downloads.load()
        Playback.restore()
        Library.onTasteChanged = { Playback.tasteChanged() }
        Account.me = ThisDevice::describe
        Account.downloads = { Downloads.done.value.map { it.song to it.at } }
        Account.load()
        Account.follow(Downloads.done.flow, Connection.isOnline) { Screens.isVisible || Playback.state.value.isPlaying }
        // Состояние экранов создаём здесь: появись оно в другом потоке, пока экран рисуется, — приложение упадёт
        listOf(Nav, Finder, LibraryState, Charts, Equalizer)
        Live.start()
        registerActivityLifecycleCallbacks(Screens)
        // Программа плеера YouTube готовится несколько секунд — начинаем, как только приложение открылось
        Handler(Looper.getMainLooper()).postDelayed({ YouTubeLinks.warmUpInBackground() }, 1_200)
    }

    /** Страна для чартов и каталога: по сим-карте, без неё — по языку телефона. Поменять можно в настройках */
    private fun homeCountry(): String {
        val phone = getSystemService(TelephonyManager::class.java)
        val country = phone?.simCountryIso?.ifEmpty { phone.networkCountryIso }?.ifEmpty { null } ?: Locale.getDefault().country
        return country.lowercase(Locale.ROOT).takeIf { it.length == 2 } ?: "us"
    }

    @Deprecated("Deprecated in Java")
    override fun onLowMemory() {
        super.onLowMemory()
        YouTubeLinks.releaseMemory()
    }

    override fun newImageLoader(context: PlatformContext): ImageLoader = ImageLoader.Builder(context)
        .components { add(OkHttpNetworkFetcherFactory(callFactory = { Http.client })) }
        .memoryCache { MemoryCache.Builder().maxSizePercent(context, 0.2).build() }
        .diskCache { DiskCache.Builder().directory(cacheDir.resolve("covers")).maxSizeBytes(150L shl 20).build() }
        .crossfade(180)
        .build()
}

/** Виден ли хоть один экран приложения */
object Screens : Application.ActivityLifecycleCallbacks {
    var visible = 0
        private set
    val isVisible get() = visible > 0

    override fun onActivityStarted(activity: Activity) { visible += 1; if (visible == 1) Account.opened() }
    override fun onActivityStopped(activity: Activity) { visible -= 1 }
    override fun onActivityCreated(activity: Activity, state: Bundle?) = Unit
    override fun onActivityResumed(activity: Activity) = Unit
    override fun onActivityPaused(activity: Activity) = Unit
    override fun onActivitySaveInstanceState(activity: Activity, state: Bundle) = Unit
    override fun onActivityDestroyed(activity: Activity) = Unit
}
