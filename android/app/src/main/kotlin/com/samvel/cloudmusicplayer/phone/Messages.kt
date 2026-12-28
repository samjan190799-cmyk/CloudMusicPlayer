package com.samvel.cloudmusicplayer.phone

import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.accessibility.AccessibilityManager
import android.widget.Toast
import androidx.annotation.DrawableRes
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.Screens
import com.samvel.cloudmusicplayer.app
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** Короткое сообщение внизу экрана, исчезает само. С кнопкой — если действие можно отменить */
class Message(val text: String, @param:DrawableRes val icon: Int, val button: String? = null, val action: () -> Unit = {})

object Messages {
    private val shown = MutableStateFlow<Message?>(null)
    val current: StateFlow<Message?> = shown.asStateFlow()
    private val main = Handler(Looper.getMainLooper())

    /** Приложение не на экране (нажали в виджете или в шторке) — сообщение показывает система */
    fun show(text: String, @DrawableRes icon: Int = R.drawable.ic_check_circle, button: String? = null, action: () -> Unit = {}) {
        if (!Screens.isVisible) { main.post { Toast.makeText(app, text, Toast.LENGTH_LONG).show() }; return }
        val message = Message(text, icon, button, action)
        shown.value = message
        // Уйдёт только это сообщение: у следующего отсчёт свой
        main.postDelayed({ hide(message) }, time(message))
    }

    /** Прочитать, а с кнопкой — ещё и успеть нажать. Кому нужно больше времени, тот просит о нём в «Специальных возможностях» телефона */
    private fun time(message: Message): Long {
        val usual = maxOf(2_400 + message.text.length * 45, if (message.button != null) 6_000 else 0)
        if (Build.VERSION.SDK_INT < 29) return usual.toLong()
        val content = AccessibilityManager.FLAG_CONTENT_TEXT or AccessibilityManager.FLAG_CONTENT_ICONS or if (message.button != null) AccessibilityManager.FLAG_CONTENT_CONTROLS else 0
        return app.getSystemService(AccessibilityManager::class.java).getRecommendedTimeoutMillis(usual, content).toLong()
    }

    fun hide(message: Message? = shown.value) { shown.compareAndSet(message, null) }
}
