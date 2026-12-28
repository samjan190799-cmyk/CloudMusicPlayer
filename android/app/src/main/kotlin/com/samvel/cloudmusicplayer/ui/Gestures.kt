package com.samvel.cloudmusicplayer.ui

import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.awaitHorizontalTouchSlopOrCancellation
import androidx.compose.foundation.gestures.detectDragGesturesAfterLongPress
import androidx.compose.foundation.gestures.horizontalDrag
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.zIndex

/** Перетаскивание по горизонтали: места — в точках от левого края */
suspend fun PointerInputScope.detectScrub(onStart: (Float) -> Unit, onMove: (Float) -> Unit, onEnd: () -> Unit) = awaitEachGesture {
    val down = awaitFirstDown(requireUnconsumed = false)
    val drag = awaitHorizontalTouchSlopOrCancellation(down.id) { change, _ -> change.consume() } ?: return@awaitEachGesture
    onStart(drag.position.x)
    horizontalDrag(drag.id) { it.consume(); onMove(it.position.x) }
    onEnd()
}

/** Перестановка строк списка пальцем: что несут и на сколько сдвинули. `move` отвечает, можно ли встать на это место */
class Carrier(private val list: LazyListState, private val move: (from: Any, to: Any) -> Boolean) {
    var key by mutableStateOf<Any?>(null)
        private set
    private var shift by mutableFloatStateOf(0f)

    fun row(own: Any): Modifier = Modifier.zIndex(if (key == own) 1f else 0f).graphicsLayer { translationY = if (key == own) shift else 0f }

    fun handle(own: Any): Modifier = Modifier.pointerInput(own) {
        detectDragGesturesAfterLongPress({ key = own; shift = 0f }, { key = null }, { key = null }) { change, amount ->
            change.consume()
            shift += amount.y
            val visible = list.layoutInfo.visibleItemsInfo
            val mine = visible.firstOrNull { it.key == own } ?: return@detectDragGesturesAfterLongPress
            val middle = (mine.offset + mine.size / 2 + shift).toInt()
            val other = visible.firstOrNull { it.key != own && middle in it.offset..(it.offset + it.size) } ?: return@detectDragGesturesAfterLongPress
            if (move(own, other.key)) shift += mine.offset - other.offset
        }
    }
}

@Composable
fun rememberCarrier(list: LazyListState, move: (from: Any, to: Any) -> Boolean): Carrier = remember(list) { Carrier(list, move) }
