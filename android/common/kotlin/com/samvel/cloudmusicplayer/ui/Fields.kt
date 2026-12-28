package com.samvel.cloudmusicplayer.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEvent
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import com.samvel.cloudmusicplayer.R

/** `canShow` — у пароля есть «глаз»: посмотреть, что набрано. `onDone` — нажали «Найти» или «Отправить» на клавиатуре. Делать больше нечего — «Готово» просто убирает клавиатуру */
@Composable
fun Field(
    text: String, onChange: (String) -> Unit, hint: String, modifier: Modifier = Modifier, icon: Int? = null, action: ImeAction = ImeAction.Done, isSecret: Boolean = false, canShow: Boolean = false,
    lines: Int = 1, capitals: KeyboardCapitalization = KeyboardCapitalization.Sentences, keys: KeyboardType = KeyboardType.Text, onDone: (() -> Unit)? = null,
) = Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(colors.fill).heightIn(min = 48.dp).padding(start = 16.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
    if (icon != null) { Icon(icon, colors.second, 20.dp); Spacer(Modifier.width(10.dp)) }
    // Вернулись к полю с текстом или текст поменялся сам (вставили ссылку) — курсор в конце, а не перед ним
    var typed by remember { mutableStateOf(TextFieldValue(text, TextRange(text.length))) }
    val keyboard = LocalFocusManager.current
    var isShown by remember { mutableStateOf(false) }
    // Настоящая клавиатура: Enter отправляет, а новая строка — Shift + Enter
    fun enter(event: KeyEvent): Boolean {
        if (lines == 1 || onDone == null || (event.key != Key.Enter && event.key != Key.NumPadEnter) || event.type != KeyEventType.KeyDown) return false
        if (!event.isShiftPressed && !event.isCtrlPressed) { onDone(); return true }
        val now = if (typed.text == text) typed else TextFieldValue(text, TextRange(text.length))
        typed = TextFieldValue(text.replaceRange(now.selection.min, now.selection.max, "\n"), TextRange(now.selection.min + 1))
        onChange(typed.text)
        return true
    }
    BasicTextField(
        if (typed.text == text) typed else TextFieldValue(text, TextRange(text.length)), { value -> typed = value; if (value.text != text) onChange(value.text) }, modifier.weight(1f).typing().onPreviewKeyEvent(::enter).padding(vertical = 12.dp), textStyle = Type.body.copy(color = colors.text), singleLine = lines == 1, maxLines = lines, cursorBrush = SolidColor(colors.accent),
        keyboardOptions = KeyboardOptions(capitals, if (keys == KeyboardType.Text) null else false, keys, action), keyboardActions = KeyboardActions(onAny = { if (onDone != null) onDone() else keyboard.clearFocus() }),
        visualTransformation = if (isSecret && !isShown) PasswordVisualTransformation() else VisualTransformation.None,
        decorationBox = { field -> Box { if (text.isEmpty()) Label(hint, Type.body, colors.third, lines = 1); field() } },
    )
    if (text.isNotEmpty() && canShow) RoundButton(if (isShown) R.drawable.ic_eye_off else R.drawable.ic_eye, if (isShown) "Скрыть пароль" else "Показать пароль", color = colors.second, size = 40.dp, iconSize = 20.dp) { isShown = !isShown }
    else if (text.isNotEmpty() && lines == 1) RoundButton(R.drawable.ic_clear, "Стереть", color = colors.third, size = 40.dp, iconSize = 18.dp) { onChange("") } else Spacer(Modifier.width(12.dp))
}
