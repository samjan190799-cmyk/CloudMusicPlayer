package com.samvel.cloudmusicplayer.ui

import android.os.Build
import androidx.annotation.DrawableRes
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.ScrollableState
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.ModalBottomSheetProperties
import androidx.compose.material3.SheetValue
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.DialogWindowProvider
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.phone.ThisDevice
import kotlinx.coroutines.launch

// То, что общие экраны просят у устройства. У компьютера — свои версии с теми же именами, в `desktop`

val ROUND = FontFamily(Font(R.font.nunito_semibold, FontWeight.SemiBold), Font(R.font.nunito_bold, FontWeight.Bold), Font(R.font.nunito_extrabold, FontWeight.ExtraBold))

/**
 * Самая большая ширина страницы: на планшете строки не растягиваются на весь экран. В машине столбик посередине терялся, поэтому
 * там страница шириной с нижнюю панель. До самых краёв не доходит и она: слева поверх приложений машина держит свои значки
 */
val PAGE: Dp get() = if (ThisDevice.isFar) 980.dp else 720.dp
/** Высота строки меню — под палец */
val ROW = 54.dp

/** Во сколько раз крупнее нарисовано окно. Лист снизу — отдельное окно, размеры ему задаёт система: об увеличении он узнаёт отсюда */
private val LocalZoom = staticCompositionLocalOf { 1f }

/** Всё приложение крупнее, если смотрят на него издалека (`ThisDevice.zoom`). В окне на часть экрана — лишь настолько, чтобы не стало теснее, чем на узком телефоне */
@Composable
fun Zoomed(content: @Composable () -> Unit) {
    val width = LocalWindowInfo.current.containerSize.width / LocalDensity.current.density
    val zoom = minOf(ThisDevice.zoom, width / 360).coerceAtLeast(1f)
    CompositionLocalProvider(LocalZoom provides zoom) { Enlarged(zoom, content) }
}

@Composable
private fun Enlarged(zoom: Float, content: @Composable () -> Unit) {
    val own = LocalDensity.current
    CompositionLocalProvider(LocalDensity provides remember(own, zoom) { if (zoom == 1f) own else Density(own.density * zoom, own.fontScale) }, content = content)
}

@Composable
fun picture(@DrawableRes id: Int): Painter = painterResource(id)

/** Мягкая тень. До Android 9 её цвет не настраивается: система рисует густую чёрную, поэтому там она в несколько раз ниже */
fun Modifier.lifted(height: Dp, shape: Shape, color: Color): Modifier = shadow(if (Build.VERSION.SDK_INT < 28) height / 5 else height, shape, ambientColor = color, spotColor = color)

// Только на компьютере: правая кнопка мыши и указатель-рука, подпись к кнопке, клавиши плеера, стрелки у рядов, громкость в самой программе
@Suppress("UNUSED_PARAMETER")
fun Modifier.mouse(isEnabled: Boolean, onLong: (() -> Unit)?): Modifier = this
@Suppress("UNUSED_PARAMETER")
fun Modifier.hint(text: String?): Modifier = this
fun Modifier.typing(): Modifier = this
@Suppress("UNUSED_PARAMETER")
fun MainList(list: LazyListState) = Unit
@Suppress("UNUSED_PARAMETER")
@Composable
fun Sideways(row: ScrollableState, content: @Composable () -> Unit) = content()
@Suppress("UNUSED_PARAMETER")
fun OwnControls(color: Color, off: Color) = Unit

/** Переставить строку: пальцем — после долгого нажатия, иначе список не пролистать */
suspend fun PointerInputScope.detectCarry(onStart: () -> Unit, onEnd: () -> Unit, onDrag: (PointerInputChange, Offset) -> Unit) = detectDragGesturesAfterLongPress({ onStart() }, onEnd, onEnd, onDrag)

/** Пока открыт текст песни, экран не гаснет */
@Composable
fun KeepAwake() {
    val view = LocalView.current
    DisposableEffect(Unit) { view.keepScreenOn = true; onDispose { view.keepScreenOn = false } }
}

/** Лист снизу. Содержимому даём способ закрыть его: лист уедет, и только потом выполнится то, что просили */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SheetFrame(sheet: Sheet, content: @Composable ColumnScope.(close: (() -> Unit) -> Unit) -> Unit) {
    // Длинные листы сначала открываются наполовину, короткие — сразу целиком. В машине половина экрана — всего три строки, там и длинные открываются целиком
    val places = if (!ThisDevice.isFar && (sheet is Sheet.OfSong || sheet is Sheet.Queue)) setOf(SheetValue.Hidden, SheetValue.PartiallyExpanded, SheetValue.Expanded) else setOf(SheetValue.Hidden, SheetValue.Expanded)
    val state = rememberBottomSheetState(SheetValue.Hidden, places)
    val scope = rememberCoroutineScope()
    val close: (() -> Unit) -> Unit = { then -> scope.launch { state.hide(); if (Nav.sheet === sheet) Nav.sheet = null; then() } }
    val zoom = LocalZoom.current
    ModalBottomSheet(
        { if (Nav.sheet === sheet) Nav.sheet = null }, sheetState = state, sheetMaxWidth = 640.dp * zoom, containerColor = colors.raised, contentColor = colors.text,
        shape = RoundedCornerShape(topStart = 28.dp * zoom, topEnd = 28.dp * zoom),
        dragHandle = { Enlarged(zoom) { Box(Modifier.padding(top = 10.dp, bottom = 6.dp).size(38.dp, 5.dp).background(colors.off, CircleShape)) } },
        // Лист — отдельное окно: часы над ним остаются такими, какими были, а полоска внизу лежит уже на самом листе
        properties = ModalBottomSheetProperties(isAppearanceLightStatusBars = !colors.isNight && !Nav.isPlayerOpen, isAppearanceLightNavigationBars = !colors.isNight),
    ) {
        ButtonsBacking()
        Enlarged(zoom) { content(close) }
    }
}

/** Лист, открытый наполовину, уходит под кнопки «Назад» и «Домой»: без подложки они ложились бы прямо на строки. Там, где вместо кнопок жесты, система её не рисует */
@Composable
private fun ButtonsBacking() {
    val window = (LocalView.current.parent as? DialogWindowProvider)?.window ?: return
    val color = colors.raised.copy(alpha = 0.92f).toArgb()
    @Suppress("DEPRECATION")
    SideEffect { if (Build.VERSION.SDK_INT >= 29) window.isNavigationBarContrastEnforced = true else window.navigationBarColor = color }
}
