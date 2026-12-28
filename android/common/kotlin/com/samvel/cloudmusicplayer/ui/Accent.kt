package com.samvel.cloudmusicplayer.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.samvel.cloudmusicplayer.core.Core

/** Главный цвет приложения. Днём и ночью — свой оттенок, на обоих читается белый текст */
enum class Accent(val id: String, val title: String, val day: Int, val night: Int) {
    Coral("coral", "Коралл", 0xFFDF5140.toInt(), 0xFFF07A69.toInt()),
    Violet("violet", "Фиалка", 0xFF7D66E6.toInt(), 0xFF9480F5.toInt()),
    Mint("mint", "Мята", 0xFF219E85.toInt(), 0xFF33B394.toInt()),
    Sky("sky", "Небо", 0xFF3385EB.toInt(), 0xFF4D99F7.toInt()),
    Amber("amber", "Янтарь", 0xFFDB8F1F.toInt(), 0xFFEBA33D.toInt()),
    Rose("rose", "Роза", 0xFFE05285.toInt(), 0xFFEB6B99.toInt());

    companion object {
        private var chosen by mutableStateOf(entries.firstOrNull { it.id == Core.prefs.get("accentTheme") } ?: Coral)
        var current: Accent
            get() = chosen
            set(value) { chosen = value; Core.prefs.put("accentTheme", value.id) }
    }
}
