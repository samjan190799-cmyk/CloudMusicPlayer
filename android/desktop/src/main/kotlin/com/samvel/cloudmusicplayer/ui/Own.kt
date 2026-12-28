package com.samvel.cloudmusicplayer.ui

import androidx.annotation.DrawableRes
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.ScrollableState
import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.hoverable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsHoveredAsState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.focus.FocusEventModifierNode
import androidx.compose.ui.focus.FocusState
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.input.pointer.PointerButton
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.PointerIcon
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.onPointerEvent
import androidx.compose.ui.input.pointer.pointerHoverIcon
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.platform.InspectorInfo
import androidx.compose.ui.res.loadXmlImageVector
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.platform.Font
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.samvel.cloudmusicplayer.R
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.launch
import org.xml.sax.InputSource

// То, что общие экраны просят у устройства. У Android — свои версии с теми же именами, в `app`

private fun font(name: String, weight: FontWeight) = Font(name, Keys::class.java.getResourceAsStream("/$name.ttf")!!.use { it.readBytes() }, weight)
val ROUND = FontFamily(font("nunito_semibold", FontWeight.SemiBold), font("nunito_bold", FontWeight.Bold), font("nunito_extrabold", FontWeight.ExtraBold))

/** Самая большая ширина страницы */
val PAGE = 1040.dp
/** Высота строки меню: мышь точнее пальца */
val ROW = 46.dp

private val pictures = ConcurrentHashMap<Int, ImageVector>()

@Composable
fun picture(@DrawableRes id: Int): Painter = rememberVectorPainter(
    pictures.getOrPut(id) { Keys::class.java.getResourceAsStream("/drawable/${R.names[id]}.xml")!!.use { loadXmlImageVector(InputSource(it), Density(1f)) } },
)

fun Modifier.lifted(height: Dp, shape: Shape, color: Color): Modifier = shadow(height, shape, ambientColor = color, spotColor = color)

/** Правая кнопка мыши — то же, что долгое нажатие пальцем. Над тем, что нажимается, указатель — рука */
@OptIn(ExperimentalComposeUiApi::class)
fun Modifier.mouse(isEnabled: Boolean, onLong: (() -> Unit)?): Modifier = if (!isEnabled) this else pointerHoverIcon(PointerIcon.Hand)
    .then(if (onLong == null) Modifier else Modifier.onPointerEvent(PointerEventType.Press) { event -> if (event.button == PointerButton.Secondary) { event.changes.forEach { it.consume() }; onLong() } })

/** Пока печатают, буквы и пробел — это текст, а не команды плееру */
fun Modifier.typing(): Modifier = this then TypingElement

private data object TypingElement : ModifierNodeElement<TypingNode>() {
    override fun create() = TypingNode()
    override fun update(node: TypingNode) = Unit
    override fun InspectorInfo.inspectableProperties() { name = "typing" }
}

private class TypingNode : Modifier.Node(), FocusEventModifierNode {
    private var isFocused = false
        set(value) { if (field == value) return; field = value; Keys.fields += if (value) 1 else -1 }

    override fun onFocusEvent(focusState: FocusState) { isFocused = focusState.isFocused }
    // Поле убрали с экрана вместе с курсором: сообщения о нём уже не придёт
    override fun onDetach() { isFocused = false }
}

/** Подпись к кнопке без слов: появляется, если задержать над ней указатель */
@OptIn(ExperimentalComposeUiApi::class)
fun Modifier.hint(text: String?): Modifier = if (text == null) this else onPointerEvent(PointerEventType.Enter) { Keys.hover(text) }.onPointerEvent(PointerEventType.Exit) { Keys.hover(null) }

/** Переставить строку: мышью её тянут сразу, пальцем — после долгого нажатия */
suspend fun PointerInputScope.detectCarry(onStart: () -> Unit, onEnd: () -> Unit, onDrag: (PointerInputChange, Offset) -> Unit) = detectDragGestures({ onStart() }, onEnd, onEnd, onDrag = onDrag)

/** Экран компьютера гасит сама Windows — по своим настройкам */
@Composable
fun KeepAwake() = Unit

/** Главный список страницы: у него полоса прокрутки, его листают стрелки и колесо над полями */
@Composable
fun MainList(list: LazyListState) = DisposableEffect(list) { Keys.list = list; onDispose { if (Keys.list === list) Keys.list = null } }

/** Ряд, который уходит за край. Пальцем его тянут, а мышью — нажимают на стрелки: они видны, когда указатель над рядом */
@Composable
fun Sideways(row: ScrollableState, content: @Composable () -> Unit) {
    val touches = remember { MutableInteractionSource() }
    val isHovered by touches.collectIsHoveredAsState()
    val scope = rememberCoroutineScope()
    var width by remember { mutableIntStateOf(0) }
    Box(Modifier.hoverable(touches).onSizeChanged { width = it.width }) {
        content()
        if (isHovered && row.canScrollBackward) Arrow(R.drawable.ic_left, "Назад", Alignment.CenterStart) { scope.launch { row.animateScrollBy(-width * 0.8f, tween(420)) } }
        if (isHovered && row.canScrollForward) Arrow(R.drawable.ic_right, "Дальше", Alignment.CenterEnd) { scope.launch { row.animateScrollBy(width * 0.8f, tween(420)) } }
    }
}

@Composable
private fun BoxScope.Arrow(icon: Int, about: String, side: Alignment, onClick: () -> Unit) =
    RoundButton(icon, about, Modifier.align(side).padding(horizontal = 6.dp).lifted(8.dp, CircleShape, colors.shadow), fill = colors.raised, size = 36.dp, iconSize = 20.dp, onClick = onClick)

// MARK: Листы

/** Меню открывается у указателя, очередь — над своей кнопкой, вопросы и поля — посередине окна */
@Composable
fun SheetFrame(sheet: Sheet, content: @Composable ColumnScope.(close: (() -> Unit) -> Unit) -> Unit) {
    val place = remember { Keys.pointer }
    val look = remember { Animatable(0f) }
    LaunchedEffect(Unit) { look.animateTo(1f, tween(130)) }
    val close: (() -> Unit) -> Unit = { then -> if (Nav.sheet === sheet) Nav.sheet = null; then() }
    val isMenu = sheet is Sheet.OfSong || sheet is Sheet.Menu || sheet is Sheet.Sleep || sheet is Sheet.Speed
    val isQueue = sheet is Sheet.Queue
    val shape = RoundedCornerShape(20.dp)
    Box(
        Modifier.fillMaxSize().background(if (isMenu || isQueue) Color.Transparent else Color.Black.copy(alpha = 0.38f * look.value)).pointerInput(sheet) { detectTapGestures { close {} } }
            .mouse(true) { close {} }.pointerHoverIcon(PointerIcon.Default),
        if (isQueue) Alignment.BottomEnd else if (isMenu) Alignment.TopStart else Alignment.Center,
    ) {
        Column(
            Modifier.then(if (isMenu) Modifier.near(place) else Modifier.padding(bottom = if (isQueue) 100.dp else 24.dp, top = 24.dp, start = 24.dp, end = if (isQueue) 16.dp else 24.dp))
                .graphicsLayer { alpha = look.value; scaleX = 0.96f + 0.04f * look.value; scaleY = scaleX; transformOrigin = if (isMenu) TransformOrigin(0f, 0f) else TransformOrigin.Center }
                .widthIn(max = if (isMenu) 340.dp else 440.dp).fillMaxWidth()
                .lifted(24.dp, shape, colors.shadow).clip(shape).background(colors.raised).border(1.dp, colors.line, shape)
                // Нажатия на самом листе его не закрывают
                .pointerInput(sheet) { detectTapGestures { } }.mouse(true) {}.pointerHoverIcon(PointerIcon.Default).padding(top = 12.dp),
        ) { content(close) }
    }
}

/** Рядом с указателем, но целиком внутри окна */
private fun Modifier.near(place: Offset) = layout { measurable, limits ->
    val edge = 12.dp.roundToPx()
    val card = measurable.measure(limits.copy(minWidth = 0, minHeight = 0, maxWidth = (limits.maxWidth - edge * 2).coerceAtLeast(0), maxHeight = (limits.maxHeight - edge * 2).coerceAtLeast(0)))
    layout(limits.maxWidth, limits.maxHeight) {
        card.place(place.x.toInt().coerceIn(edge, maxOf(edge, limits.maxWidth - card.width - edge)), place.y.toInt().coerceIn(edge, maxOf(edge, limits.maxHeight - card.height - edge)))
    }
}

/** Громкость в плеере во всё окно: панели внизу под ним не видно */
@Composable
fun OwnControls(color: Color, off: Color) = Row(Modifier.fillMaxWidth(), androidx.compose.foundation.layout.Arrangement.Center, Alignment.CenterVertically) { VolumeLine(Modifier.widthIn(max = 260.dp), color, off) }
