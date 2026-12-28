package com.samvel.cloudmusicplayer.phone

import androidx.annotation.DrawableRes
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.Core
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch

/** Короткое сообщение внизу окна, исчезает само. С кнопкой — если действие можно отменить */
class Message(val text: String, @param:DrawableRes val icon: Int, val button: String? = null, val action: () -> Unit = {})

object Messages {
    private val shown = MutableStateFlow<Message?>(null)
    val current: StateFlow<Message?> = shown.asStateFlow()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main + Core.safety)

    fun show(text: String, @DrawableRes icon: Int = R.drawable.ic_check_circle, button: String? = null, action: () -> Unit = {}) {
        val message = Message(text, icon, button, action)
        shown.value = message
        // Уйдёт только это сообщение: у следующего отсчёт свой. Время — чтобы прочитать, а с кнопкой ещё и успеть нажать
        scope.launch { delay(maxOf(2_400L + text.length * 45, if (button != null) 6_000L else 0L)); hide(message) }
    }

    fun hide(message: Message? = shown.value) { shown.compareAndSet(message, null) }
}
