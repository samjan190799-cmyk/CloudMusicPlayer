package com.samvel.cloudmusicplayer.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.horizontalDrag
import androidx.compose.foundation.hoverable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsHoveredAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.PointerIcon
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.onPointerEvent
import androidx.compose.ui.input.pointer.pointerHoverIcon
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.core.LiveRadio
import com.samvel.cloudmusicplayer.core.clock
import com.samvel.cloudmusicplayer.player.Actions
import com.samvel.cloudmusicplayer.player.Playback
import com.samvel.cloudmusicplayer.player.Playing
import com.samvel.cloudmusicplayer.player.Repeat
import com.samvel.cloudmusicplayer.player.Volume
import kotlin.math.roundToInt

/** Плеер внизу окна: песня, кнопки с полосой времени и громкость */
@Composable
fun PlayerBar() {
    val state = Live.playing
    val song = state.song ?: return
    val palette = CoverPalette.of(song)
    Column(Modifier.background(colors.raised)) {
        Box(Modifier.fillMaxWidth().height(1.dp).background(colors.line))
        BoxWithConstraints(Modifier.fillMaxWidth().height(84.dp).padding(horizontal = 14.dp)) {
            val isWide = maxWidth > 980.dp
            // В самом узком окне важнее название песни: порядок, повтор и полоса громкости есть в большом плеере
            val isNarrow = maxWidth < 760.dp
            Row(Modifier.fillMaxSize(), Arrangement.spacedBy(16.dp), Alignment.CenterVertically) {
                Now(state, Modifier.weight(1f))
                Column(if (isNarrow) Modifier.width(196.dp) else Modifier.weight(if (isWide) 1.3f else 1.1f).widthIn(max = 640.dp), Arrangement.spacedBy(2.dp), Alignment.CenterHorizontally) {
                    Buttons(state, palette, isNarrow)
                    if (state.isLive) Row(Modifier.height(20.dp), verticalAlignment = Alignment.CenterVertically) {
                        Bars(state.isPlaying && !state.isLoading, colors.accent, Modifier.size(11.dp))
                        Label("В ЭФИРЕ", Type.eyebrow, colors.second, Modifier.padding(start = 7.dp), 1)
                    } else SeekLine(state, palette)
                }
                Row(if (isNarrow) Modifier else Modifier.weight(1f), Arrangement.End, Alignment.CenterVertically) { Tools(state, isWide, isNarrow) }
            }
        }
    }
}

@Composable
private fun Now(state: Playing, modifier: Modifier) = Row(modifier, verticalAlignment = Alignment.CenterVertically) {
    val song = state.song ?: return@Row
    val status = rememberStatus(state)
    val menu = { if (state.isLive) state.station?.let(::openStationMenu) ?: Unit else Nav.sheet = Sheet.OfSong(song) }
    Box(Modifier.size(58.dp).press(RoundedCornerShape(14.dp), onLong = menu) { Nav.isPlayerOpen = true }.hint("Открыть плеер").semantics { contentDescription = "Открыть плеер" }) { Cover(song, Modifier.fillMaxSize()) }
    Column(Modifier.weight(1f, fill = false).padding(start = 12.dp, end = 8.dp), Arrangement.spacedBy(1.dp)) {
        val parts = state.air?.split(" - ", limit = 2)
        Label(parts?.last() ?: song.title, Type.button, modifier = Modifier.press(RoundedCornerShape(6.dp), 1f, onLong = menu) { Nav.isPlayerOpen = true }, lines = 1)
        Label(
            status ?: if (parts != null) (if (parts.size == 2) parts[0] else song.title) else song.artist, Type.sub, if (status != null) colors.accent else colors.second,
            Modifier.press(RoundedCornerShape(6.dp), 1f, !state.isLive && song.artist.isNotEmpty()) { openArtist(song) }, 1,
        )
    }
    val isFavorite = remember(song, Live.favorites) { Library.isFavorite(song) }
    val station = state.station
    if (station != null) {
        val isStar = Live.stations.any { it.id == station.id }
        RoundButton(if (isStar) R.drawable.ic_star_fill else R.drawable.ic_star, if (isStar) "Убрать из любимых станций" else "В любимые станции", color = if (isStar) colors.accent else colors.second, size = 38.dp, iconSize = 21.dp) { LiveRadio.toggleFavorite(station) }
    } else RoundButton(R.drawable.ic_thumb_down, "Не нравится", color = colors.second, size = 38.dp, iconSize = 20.dp) { Actions.dislike() }
    RoundButton(if (isFavorite) R.drawable.ic_heart_fill else R.drawable.ic_heart, if (isFavorite) "Убрать из избранного" else "В избранное", color = if (isFavorite) colors.accent else colors.second, size = 38.dp, iconSize = 21.dp) { Actions.toggleFavorite() }
}

@Composable
private fun Buttons(state: Playing, palette: CoverPalette, isNarrow: Boolean) = Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
    // У радио нет порядка и повтора: очередь собирается на ходу
    val hasOrder = !state.isEndless && !state.isLive && !isNarrow
    if (hasOrder) RoundButton(R.drawable.ic_shuffle, if (state.isShuffled) "Вернуть порядок" else "Перемешать", color = if (state.isShuffled) colors.accent else colors.second, size = 38.dp, iconSize = 20.dp) { Playback.toggleShuffle() }
    RoundButton(R.drawable.ic_previous, "Предыдущая песня", size = 40.dp, iconSize = 26.dp) { Playback.previous() }
    val about = if (state.isPlaying) "Пауза" else "Играть"
    Box(Modifier.padding(horizontal = 4.dp).size(42.dp).press(CircleShape, 0.9f) { Playback.toggle() }.background(smooth(palette.accent)).hint(about).semantics { contentDescription = about }, Alignment.Center) {
        if (state.isLoading) Spinner(Color.White, 20.dp) else Icon(if (state.isPlaying) R.drawable.ic_pause else R.drawable.ic_play, Color.White, 25.dp)
    }
    RoundButton(R.drawable.ic_next, "Следующая песня", size = 40.dp, iconSize = 26.dp) { Playback.next() }
    if (hasOrder) RoundButton(
        if (state.repeat == Repeat.One) R.drawable.ic_repeat_one else R.drawable.ic_repeat, when (state.repeat) { Repeat.Off -> "Повтор выключен"; Repeat.All -> "Повтор очереди"; Repeat.One -> "Повтор песни" },
        color = if (state.repeat != Repeat.Off) colors.accent else colors.second, size = 38.dp, iconSize = 20.dp,
    ) { Playback.changeRepeat() }
}

@Composable
private fun SeekLine(state: Playing, palette: CoverPalette) = Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
    val position = rememberPosition()
    val duration = Playback.duration.coerceAtLeast(1)
    var held by remember(state.entry?.id) { mutableStateOf<Float?>(null) }
    val share = held ?: (position.toFloat() / duration).coerceIn(0f, 1f)
    Label(clock((duration * share / 1000).toInt()), Type.caption, colors.second, Modifier.width(44.dp), 1, TextAlign.End)
    Slider(
        share, "Место в песне: ${clock((duration * share / 1000).toInt())} из ${clock((duration / 1000).toInt())}", smooth(palette.accent), colors.fill, Modifier.weight(1f).padding(horizontal = 10.dp),
        { "${clock((Playback.duration * it / 1000).toInt())}" },
    ) { value, isFinal -> if (isFinal) { held = null; Playback.seek((value * Playback.duration).toLong()) } else held = value }
    Label(clock((duration / 1000).toInt()), Type.caption, colors.second, Modifier.width(44.dp), 1)
}

@Composable
private fun Tools(state: Playing, isWide: Boolean, isNarrow: Boolean) {
    val sleep = sleepCaption()
    if (!state.isLive) RoundButton(R.drawable.ic_lyrics, "Текст песни", color = colors.second, size = 38.dp, iconSize = 20.dp) { Nav.isPlayerOpen = true; Nav.isLyricsOpen = true }
    RoundButton(R.drawable.ic_queue, "Очередь", color = colors.second, size = 38.dp, iconSize = 21.dp) { Nav.sheet = Sheet.Queue }
    if (isWide || sleep != null) Row(Modifier.height(38.dp).press(CircleShape) { Nav.sheet = Sheet.Sleep }.hint("Таймер сна").padding(horizontal = 9.dp).semantics { contentDescription = "Таймер сна" }, verticalAlignment = Alignment.CenterVertically) {
        Icon(R.drawable.ic_moon, if (sleep != null) colors.accent else colors.second, 20.dp)
        if (sleep != null) Label(sleep, Type.chip, colors.accent, Modifier.padding(start = 5.dp), 1)
    }
    VolumeLine(if (isNarrow) Modifier else Modifier.width(if (isWide) 150.dp else 118.dp), colors.second, colors.fill, colors.text, !isNarrow)
    if (isWide) RoundButton(R.drawable.ic_full, "Открыть плеер", color = colors.second, size = 38.dp, iconSize = 21.dp) { Nav.isPlayerOpen = true }
}

/** Громкость. Колесо мыши над ней — громче и тише */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
fun VolumeLine(modifier: Modifier, color: Color, back: Color, line: Color = color, hasLine: Boolean = true) {
    val level = if (Volume.isMuted) 0f else Volume.level
    Row(modifier.onPointerEvent(PointerEventType.Scroll) { event ->
        val change = event.changes.firstOrNull() ?: return@onPointerEvent
        change.consume()
        Volume.change(if (change.scrollDelta.y > 0) -0.05f else 0.05f)
    }, verticalAlignment = Alignment.CenterVertically) {
        RoundButton(if (level == 0f) R.drawable.ic_volume_off else if (level < 0.5f) R.drawable.ic_volume_low else R.drawable.ic_volume, if (level == 0f) "Включить звук" else "Без звука", color = color, size = 38.dp, iconSize = 21.dp) { Volume.toggle() }
        if (hasLine) Slider(level, "Громкость: ${(level * 100).roundToInt()} %", line, back, Modifier.weight(1f).padding(end = 8.dp), { "${(it * 100).roundToInt()} %" }) { value, isFinal -> Volume.set(value, isFinal) }
    }
}

/** Тонкая полоса: нажать можно в любом месте, тянуть — дальше её краёв */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
private fun Slider(value: Float, about: String, color: Color, back: Color, modifier: Modifier, caption: (Float) -> String, onChange: (Float, isFinal: Boolean) -> Unit) {
    val touches = remember { MutableInteractionSource() }
    val isHovered by touches.collectIsHoveredAsState()
    val change by rememberUpdatedState(onChange)
    val say by rememberUpdatedState(caption)
    var isHeld by remember { mutableStateOf(false) }
    Canvas(
        modifier.height(20.dp).hoverable(touches).pointerHoverIcon(PointerIcon.Hand).semantics {
            contentDescription = about
            progressBarRangeInfo = ProgressBarRangeInfo(value, 0f..1f)
            setProgress { change(it.coerceIn(0f, 1f), true); true }
        }.onPointerEvent(PointerEventType.Move) { event -> event.changes.firstOrNull()?.let { Keys.say(say((it.position.x / size.width).coerceIn(0f, 1f))) } }
            .onPointerEvent(PointerEventType.Exit) { if (!isHeld) Keys.hover(null) }
            .pointerInput(Unit) {
                var last = 0f
                fun place(x: Float) = (x / size.width).coerceIn(0f, 1f)
                detectPress({ last = place(it); isHeld = true; change(last, false) }, { last = place(it); change(last, false); Keys.say(say(last)) }) { isHeld = false; Keys.hover(null); change(last, true) }
            },
    ) {
        val isActive = isHovered || isHeld
        val height = (if (isActive) 6.dp else 4.dp).toPx()
        val top = (size.height - height) / 2
        val round = CornerRadius(height / 2)
        drawRoundRect(back, Offset(0f, top), Size(size.width, height), round)
        drawRoundRect(color, Offset(0f, top), Size((size.width * value).coerceAtLeast(height), height), round)
        if (isActive) drawCircle(color, 7.dp.toPx(), Offset((size.width * value).coerceIn(7.dp.toPx(), size.width - 7.dp.toPx()), size.height / 2))
    }
}

/** Нажали — уже действует, ведём — следует за указателем, даже если он сошёл с полосы */
private suspend fun PointerInputScope.detectPress(onStart: (Float) -> Unit, onMove: (Float) -> Unit, onEnd: () -> Unit) = awaitEachGesture {
    val down = awaitFirstDown()
    down.consume()
    onStart(down.position.x)
    horizontalDrag(down.id) { it.consume(); onMove(it.position.x) }
    onEnd()
}
