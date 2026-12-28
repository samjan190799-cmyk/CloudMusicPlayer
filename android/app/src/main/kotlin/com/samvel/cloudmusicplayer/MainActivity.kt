package com.samvel.cloudmusicplayer

import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.view.View
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.core.net.toUri
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import com.samvel.cloudmusicplayer.player.Actions
import com.samvel.cloudmusicplayer.player.Downloads
import com.samvel.cloudmusicplayer.player.Playback
import com.samvel.cloudmusicplayer.ui.Nav
import com.samvel.cloudmusicplayer.ui.Page
import com.samvel.cloudmusicplayer.ui.Root
import com.samvel.cloudmusicplayer.ui.Tab

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        installSplashScreen()
        val clear = SystemBarStyle.auto(Color.TRANSPARENT, Color.TRANSPARENT)
        enableEdgeToEdge(clear, clear)
        if (Build.VERSION.SDK_INT >= 29) window.isNavigationBarContrastEnforced = false
        super.onCreate(savedInstanceState)
        setContent { Root() }
        // До Android 9 поле, которое отпустило курсор, тут же получает его обратно: система отдаёт курсор первому полю на экране,
        // и клавиатура открывается сама — после «Найти», при прокрутке, на другой вкладке. Пусть курсор забирает экран целиком
        if (Build.VERSION.SDK_INT < 28) findViewById<View>(android.R.id.content).run {
            isFocusableInTouchMode = true
            defaultFocusHighlightEnabled = false
            // Говорящему помощнику (TalkBack) весь экран одной кнопкой не нужен
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        }
        if (savedInstanceState == null) follow(intent)
        Downloads.resume()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        follow(intent)
    }

    /** Виджет, плитка, уведомление, значок приложения и «Поделиться» из YouTube, Shazam и других */
    private fun follow(intent: Intent) {
        // Открыли из списка недавних: старое намерение уже исполнено
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        if (intent.action == Intent.ACTION_SEND) { intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.let { Nav.search("$it") }; return }
        when (intent.data?.takeIf { it.scheme == "cloudplayer" }?.host) {
            "player" -> if (Playback.state.value.song != null) Nav.isPlayerOpen = true
            "downloads" -> { Nav.select(Tab.Library); Nav.open(Page.Downloaded) }
            "wave" -> Playback.startWave()
            "favorites" -> Actions.playFavorites()
            "search" -> Nav.search("")
            "assistant" -> Nav.select(Tab.Assistant)
            "link" -> Nav.connect(intent.data?.getQueryParameter("code"))
        }
        // Код с экрана машины навели камерой: ссылка на страницу сервера открывается сразу в приложении
        if (intent.data?.scheme == "https") Nav.connect(intent.data?.getQueryParameter("code"))
    }

    companion object {
        /** `link` — что открыть: player, downloads, wave, favorites, search, assistant, link?code=… */
        fun open(context: Context, link: String): Intent = Intent(Intent.ACTION_VIEW, "cloudplayer://$link".toUri(), context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        fun openPlayer(context: Context) = open(context, "player")
        fun openDownloads(context: Context) = open(context, "downloads")
    }
}
