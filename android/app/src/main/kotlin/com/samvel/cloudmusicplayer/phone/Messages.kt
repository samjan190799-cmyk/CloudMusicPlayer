package com.samvel.cloudmusicplayer.phone

import android.os.Handler
import android.os.Looper
import android.widget.Toast
import androidx.annotation.DrawableRes
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.Screens
import com.samvel.cloudmusicplayer.app
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** Короткое сообщение внизу экрана. С кнопкой — если действие можно отменить */
class Message(val text: String, @param:DrawableRes val icon: Int, val button: String? = null, val action: () -> Unit = {})

object Messages {
    private val shown = MutableStateFlow<Message?>(null)
    val current: StateFlow<Message?> = shown.asStateFlow()

    /** Приложение не на экране (нажали в виджете или в шторке) — сообщение показывает система */
    fun show(text: String, @DrawableRes icon: Int = R.drawable.ic_check_circle, button: String? = null, action: () -> Unit = {}) {
        if (Screens.isVisible) shown.value = Message(text, icon, button, action)
        else Handler(Looper.getMainLooper()).post { Toast.makeText(app, text, Toast.LENGTH_LONG).show() }
    }

    fun hide(message: Message? = shown.value) { shown.compareAndSet(message, null) }
}
