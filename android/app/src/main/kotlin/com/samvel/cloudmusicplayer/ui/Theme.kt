package com.samvel.cloudmusicplayer.ui

import android.app.UiModeManager
import android.os.Build
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.text.selection.LocalTextSelectionColors
import androidx.compose.foundation.text.selection.TextSelectionColors
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.material3.ripple
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.app
import com.samvel.cloudmusicplayer.core.Core

/** Тема: как в телефоне, всегда светлая или всегда тёмная */
enum class Appearance(val id: String, val title: String) {
    System("system", "Как в телефоне"), Light("light", "Светлая"), Dark("dark", "Тёмная");

    companion object {
        private var chosen by mutableStateOf(entries.firstOrNull { it.id == Core.prefs.get("appearanceMode") } ?: System)
        var current: Appearance
            get() = chosen
            set(value) {
                chosen = value
                Core.prefs.put("appearanceMode", value.id)
                apply()
            }

        /** Заставка при запуске и системные окна — в той же теме */
        fun apply() {
            if (Build.VERSION.SDK_INT < 31) return
            app.getSystemService(UiModeManager::class.java).setApplicationNightMode(
                when (chosen) { System -> UiModeManager.MODE_NIGHT_AUTO; Light -> UiModeManager.MODE_NIGHT_NO; Dark -> UiModeManager.MODE_NIGHT_YES },
            )
        }
    }
}

/** Цвета «Пастели»: белый фон днём, почти чёрный ночью, один яркий цвет */
class Colors(val isNight: Boolean, val accent: Color) {
    val background = if (isNight) Color(0xFF030305) else Color.White
    /** Листы, табы, мини-плеер */
    val raised = if (isNight) Color(0xFF141419) else Color.White
    val card = if (isNight) Color(0xFF101014) else Color(0xFFF5F5F7)
    /** Подложка кнопок, полей и чипов */
    val fill = if (isNight) Color(0xFF1D1E25) else Color(0x1F767680)
    val line = if (isNight) Color(0x17FFFFFF) else Color(0x12000000)
    val text = if (isNight) Color(0xFFF5F6FA) else Color(0xFF17181F)
    val second = if (isNight) Color(0xFFB3B5C7) else Color(0xFF4B4D5C)
    val third = if (isNight) Color(0xFF7A8094) else Color(0xFF696B79)
    val off = if (isNight) Color(0xFF4A4D5A) else Color(0xFFC2C4CC)
    val danger = if (isNight) Color(0xFFFF6B73) else Color(0xFFDB404A)
    val good = if (isNight) Color(0xFF4DD199) else Color(0xFF1C9E6E)
    val shadow = if (isNight) Color(0x73000000) else Color(0x33383D61)
    /** Выбранное: днём — чёрное, ночью — цветное */
    val selected = if (isNight) accent else text
}

private val LocalColors = staticCompositionLocalOf { Colors(false, Color.Red) }
val colors: Colors @Composable get() = LocalColors.current

/** Место внизу списков под мини-плеером и вкладками */
val LocalBottomSpace = staticCompositionLocalOf<Dp> { 0.dp }

object Type {
    private val round = FontFamily(Font(R.font.nunito_semibold, FontWeight.SemiBold), Font(R.font.nunito_bold, FontWeight.Bold), Font(R.font.nunito_extrabold, FontWeight.ExtraBold))
    val large = TextStyle(fontFamily = round, fontWeight = FontWeight.ExtraBold, fontSize = 32.sp, lineHeight = 38.sp)
    val hero = TextStyle(fontFamily = round, fontWeight = FontWeight.ExtraBold, fontSize = 27.sp, lineHeight = 32.sp)
    val title = TextStyle(fontFamily = round, fontWeight = FontWeight.Bold, fontSize = 21.sp, lineHeight = 26.sp)
    val headline = TextStyle(fontFamily = round, fontWeight = FontWeight.Bold, fontSize = 17.sp, lineHeight = 22.sp)
    val button = TextStyle(fontFamily = round, fontWeight = FontWeight.Bold, fontSize = 15.sp, lineHeight = 20.sp)
    val chip = TextStyle(fontFamily = round, fontWeight = FontWeight.Bold, fontSize = 14.sp, lineHeight = 18.sp)
    val row = TextStyle(fontWeight = FontWeight.SemiBold, fontSize = 16.sp, lineHeight = 21.sp)
    val body = TextStyle(fontSize = 15.sp, lineHeight = 21.sp)
    val sub = TextStyle(fontSize = 14.sp, lineHeight = 18.sp)
    val caption = TextStyle(fontWeight = FontWeight.Medium, fontSize = 12.sp, lineHeight = 16.sp)
    val eyebrow = TextStyle(fontFamily = round, fontWeight = FontWeight.Bold, fontSize = 11.sp, lineHeight = 14.sp, letterSpacing = 0.11.em)
}

val EDGE = 18.dp

@Composable
fun CloudTheme(isNight: Boolean = isNight(), content: @Composable () -> Unit) {
    val accent = Color(if (isNight) Accent.current.night else Accent.current.day)
    val palette = remember(isNight, accent) { Colors(isNight, accent) }
    val scheme = remember(palette) {
        (if (isNight) darkColorScheme() else lightColorScheme()).copy(
            primary = palette.accent, onPrimary = Color.White, background = palette.background, onBackground = palette.text, surface = palette.raised, onSurface = palette.text,
            surfaceVariant = palette.fill, onSurfaceVariant = palette.second, surfaceContainerLow = palette.raised, surfaceContainer = palette.raised, surfaceContainerHigh = palette.raised,
            surfaceContainerHighest = palette.fill, outline = palette.line, error = palette.danger,
        )
    }
    MaterialTheme(scheme) {
        CompositionLocalProvider(
            LocalColors provides palette, LocalIndication provides ripple(),
            LocalTextSelectionColors provides TextSelectionColors(palette.accent, palette.accent.copy(alpha = 0.3f)), content = content,
        )
    }
}

@Composable
fun isNight(): Boolean = when (Appearance.current) { Appearance.System -> isSystemInDarkTheme(); Appearance.Light -> false; Appearance.Dark -> true }
