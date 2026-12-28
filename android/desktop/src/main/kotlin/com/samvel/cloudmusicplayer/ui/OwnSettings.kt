package com.samvel.cloudmusicplayer.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.unit.dp
import com.samvel.cloudmusicplayer.R

// Настройки, которые бывают только у компьютера

@Composable
fun QuickAccess() = Group("Быстрый доступ") {
    MenuRow("Клавиши и мышь", R.drawable.ic_keyboard, "Пробел — пауза, Ctrl + → — следующая песня, и другие", trailing = { Next() }) { Nav.open(Page.Shortcuts) }
}

/** Музыку в свёрнутом окне Windows не останавливает: разрешать нечего */
@Composable
fun BackgroundRow() = Unit

@Composable
fun ShortcutsPage() = Frame("Клавиши и мышь") {
    item {
        Group("Музыка", "Кнопки ⏯ ⏮ ⏭ на клавиатуре и наушниках работают, даже когда окно свёрнуто.") {
            Shortcut("Пауза или дальше", "Пробел")
            Shortcut("Следующая песня", "Ctrl", "→")
            Shortcut("Предыдущая песня", "Ctrl", "←")
            Shortcut("Вперёд и назад на 10 секунд", "→", "←", isPair = true)
            Shortcut("Громче и тише", "Ctrl", "↑ ↓")
        }
    }
    item {
        Group("Окно") {
            Shortcut("Поиск", "Ctrl", "F")
            Shortcut("Открыть скопированную ссылку YouTube или Shazam", "Ctrl", "V")
            Shortcut("Назад", "Alt", "←")
            Shortcut("Закрыть меню, плеер или страницу", "Esc")
            Shortcut("Листать", "↑", "↓", isPair = true)
        }
    }
    item {
        Group("Мышь") {
            MenuRow("Правая кнопка", R.drawable.ic_more, "На песне, станции или плейлисте — всё, что с ними можно сделать")
            MenuRow("Боковая кнопка «назад»", R.drawable.ic_back, "Возвращает на прошлую страницу")
        }
    }
}

@Composable
private fun Shortcut(title: String, vararg keys: String, isPair: Boolean = false) = MenuRow(title, trailing = {
    Row(Modifier.padding(start = 12.dp), Arrangement.spacedBy(5.dp), Alignment.CenterVertically) {
        for ((index, key) in keys.withIndex()) {
            if (index > 0 && !isPair) Label("+", Type.sub, colors.third)
            Label(key, Type.chip, colors.text, Modifier.clip(RoundedCornerShape(8.dp)).background(colors.fill).padding(horizontal = 10.dp, vertical = 5.dp), 1)
        }
    }
})
