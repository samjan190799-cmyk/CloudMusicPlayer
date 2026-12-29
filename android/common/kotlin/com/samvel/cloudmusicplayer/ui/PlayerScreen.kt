package com.samvel.cloudmusicplayer.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.paneTitle
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.core.LiveRadio
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.core.YouTubeLinks
import com.samvel.cloudmusicplayer.core.clock
import com.samvel.cloudmusicplayer.phone.Connection
import com.samvel.cloudmusicplayer.phone.DrawnCover
import com.samvel.cloudmusicplayer.phone.Messages
import com.samvel.cloudmusicplayer.player.Actions
import com.samvel.cloudmusicplayer.player.Playback
import com.samvel.cloudmusicplayer.player.Playing
import com.samvel.cloudmusicplayer.player.Repeat
import com.samvel.cloudmusicplayer.player.Waiting as Wait
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

private val White = Color.White
private val Soft = Color(0xBFFFFFFF)

/**
 * Плеер во весь экран: обложка сверху растворяется в её же цвете, ниже — песня и кнопки.
 * `margin` — насколько ещё отступить от боковых краёв, если на них что-то лежит поверх приложения
 */
@Composable
fun PlayerScreen(margin: Dp = 0.dp) {
    val state = Live.playing
    val song = state.song ?: return
    val palette = CoverPalette.of(song)
    val top = smooth(palette.tint)
    val bottom = smooth(palette.deep)
    val scope = rememberCoroutineScope()
    val drag = remember { Animatable(0f) }
    Box(
        Modifier.fillMaxSize().semantics { paneTitle = "Плеер" }.offset { IntOffset(0, drag.value.roundToInt()) }.draggable(
            rememberDraggableState { amount -> scope.launch { drag.snapTo((drag.value + amount).coerceAtLeast(0f)) } }, Orientation.Vertical,
            onDragStopped = { speed -> if (drag.value > 420 || speed > 1_800) { Nav.isPlayerOpen = false; delay(350); drag.snapTo(0f) } else drag.animateTo(0f) },
        ).background(Brush.verticalGradient(0f to top, 0.3f to top, 0.8f to bottom, 1f to bottom)),
    ) {
        val bars = WindowInsets.statusBars.asPaddingValues().calculateTopPadding() + WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
        BoxWithConstraints(Modifier.fillMaxSize()) {
            if (maxWidth > maxHeight) {
                // Обложка во всю высоту между часами и нижней полосой, но не больше разумного и не в ущерб кнопкам; на большом окне всё собрано посередине
                val side = minOf(maxHeight - maxOf(40.dp, bars + 24.dp), maxWidth * 0.52f, maxWidth - margin * 2 - 420.dp).coerceIn(140.dp, 600.dp)
                Row(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().padding(horizontal = margin + 24.dp), Arrangement.spacedBy(if (side < 420.dp) 28.dp else 44.dp, Alignment.CenterHorizontally), Alignment.CenterVertically) {
                    SwipeCover(state, song, Modifier.size(side).clip(RoundedCornerShape(24.dp)))
                    Column(Modifier.weight(1f, false).widthIn(max = 520.dp)) { Header(state, song); Spacer(Modifier.height(if (side < 420.dp) 4.dp else 18.dp)); Controls(state, song, palette, true) }
                }
            } else {
                // Обложка от края до края; на коротком экране кнопкам важнее место, чем картинке
                val side: Dp = minOf(maxWidth, maxHeight - 400.dp).coerceAtLeast(180.dp)
                val isWide = side >= maxWidth
                SwipeCover(
                    state, song,
                    Modifier.align(Alignment.TopCenter).then(if (isWide) Modifier.fillMaxWidth() else Modifier.statusBarsPadding().padding(top = 60.dp).width(side - 60.dp)).aspectRatio(1f)
                        .then(if (isWide) Modifier.dissolving() else Modifier.clip(RoundedCornerShape(24.dp))),
                )
                val isTight = maxHeight < 700.dp
                Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().padding(horizontal = 20.dp)) {
                    Header(state, song)
                    Spacer(Modifier.weight(1f))
                    Controls(state, song, palette, isTight)
                }
            }
        }
        AnimatedVisibility(Nav.isLyricsOpen, enter = fadeIn(), exit = fadeOut()) { LyricsScreen(song, top, bottom, palette, margin) }
    }
}

/** Низ обложки растворяется, верх чуть темнее — под часами и кнопками */
private fun Modifier.dissolving() = graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }.drawWithContent {
    drawContent()
    drawRect(Brush.verticalGradient(listOf(Color(0x59000000), Color.Transparent), 0f, size.height * 0.3f))
    drawRect(Brush.verticalGradient(0.7f to Color.Black, 0.87f to Color(0x80000000), 1f to Color.Transparent), blendMode = BlendMode.DstIn)
}

/** Обложку можно смахнуть: влево — следующая песня, вправо — прошлая. Два касания — ♥ */
@Composable
private fun SwipeCover(state: Playing, song: Song, modifier: Modifier) {
    val scope = rememberCoroutineScope()
    val shift = remember { Animatable(0f) }
    val touch = LocalHapticFeedback.current
    var heart by remember { mutableLongStateOf(0L) }
    Box(
        modifier.draggable(
            rememberDraggableState { amount -> scope.launch { shift.snapTo(shift.value + amount * 0.6f) } }, Orientation.Horizontal,
            onDragStopped = { if (shift.value < -110) Playback.next() else if (shift.value > 110) Playback.previous(); shift.animateTo(0f) },
        ).pointerInput(song.id) {
            detectTapGestures(onDoubleTap = {
                touch.performHapticFeedback(HapticFeedbackType.LongPress)
                if (state.isLive || !Library.isFavorite(song)) Actions.toggleFavorite()
                heart = System.nanoTime()
            })
        }.graphicsLayer { translationX = shift.value },
    ) {
        Crossfade(song, label = "cover") { shown -> Cover(shown, Modifier.fillMaxSize(), RectangleShape, 1000, hasTitle = false) }
        val big = remember { Animatable(0f) }
        LaunchedEffect(heart) { if (heart != 0L) { big.snapTo(0.4f); big.animateTo(1f); delay(250); big.animateTo(0f) } }
        if (big.value > 0) Icon(R.drawable.ic_heart_fill, White.copy(alpha = big.value.coerceAtMost(1f)), 110.dp * big.value, Modifier.align(Alignment.Center))
    }
}

@Composable
private fun Header(state: Playing, song: Song) = Row(Modifier.fillMaxWidth().padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
    RoundButton(R.drawable.ic_down, "Свернуть плеер", color = White, fill = Color(0x33000000), size = 42.dp) { Nav.isPlayerOpen = false }
    Label(state.title ?: "", Type.chip, White, Modifier.weight(1f).padding(horizontal = 10.dp), 1, TextAlign.Center)
    RoundButton(R.drawable.ic_more_horiz, "Ещё", color = White, fill = Color(0x33000000), size = 42.dp) { if (!state.isLive) Nav.sheet = Sheet.OfSong(song) else state.station?.let(::openStationMenu) }
}

@Composable
private fun Controls(state: Playing, song: Song, palette: CoverPalette, isTight: Boolean) = Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(if (isTight) 8.dp else 16.dp)) {
    TitleRow(state, song, palette)
    if (state.isLive) Air(state) else Timeline(song)
    Transport(state, palette, isTight)
    BottomRow(state, palette)
    OwnControls(White, Color(0x47FFFFFF))
    Spacer(Modifier.height(if (isTight) 6.dp else 14.dp))
}

/** Песня выбрана, а музыки ещё нет: чего плеер ждёт. Первая подготовка YouTube на слабой магнитоле занимает заметное время */
@Composable
fun rememberStatus(state: Playing): String? {
    val stage by YouTubeLinks.stage.collectAsState()
    val isOnline by Connection.isOnline.collectAsState()
    return when (state.waiting) {
        Wait.Network -> when {
            Core.isClockWrong -> "Сбились дата и время"
            !isOnline -> "Жду интернет…"
            state.isLive -> "Подключаюсь снова…"
            else -> "Нет связи с YouTube…"
        }
        Wait.Songs -> "Подбираю песни…"
        Wait.YouTube -> "YouTube отказал, жду…"
        Wait.Program -> "Готовлю YouTube…"
        null -> if (stage != null && state.isLoading && !state.isLive && !YouTubeLinks.isReady) "Готовлю YouTube…" else null
    }
}

/** 👎 слева, ♥ справа: до обеих удобно дотянуться большим пальцем */
@Composable
private fun TitleRow(state: Playing, song: Song, palette: CoverPalette) = Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
    val touch = LocalHapticFeedback.current
    val isDisliked = remember(song, Live.dislikes) { Library.isDisliked(song) }
    val isFavorite = remember(song, Live.favorites) { Library.isFavorite(song) }
    val station = state.station
    if (station != null) {
        val isStar = Live.stations.any { it.id == station.id }
        RoundButton(if (isStar) R.drawable.ic_star_fill else R.drawable.ic_star, if (isStar) "Убрать из любимых станций" else "В любимые станции", color = if (isStar) palette.contrast else White, size = 48.dp, iconSize = 25.dp) {
            LiveRadio.toggleFavorite(station)
        }
    } else RoundButton(if (isDisliked) R.drawable.ic_thumb_down_fill else R.drawable.ic_thumb_down, "Не нравится", color = if (isDisliked) palette.contrast else White, size = 48.dp, iconSize = 24.dp) {
        touch.performHapticFeedback(HapticFeedbackType.LongPress)
        Actions.dislike()
    }
    val status = rememberStatus(state)
    AnimatedContent(Pair(state.air, song), Modifier.weight(1f).padding(horizontal = 6.dp), { fadeIn() togetherWith fadeOut() }, label = "title") { (air, shown) ->
        val parts = air?.split(" - ", limit = 2)
        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.fillMaxWidth()) {
            Label(parts?.last() ?: shown.title, Type.hero.copy(fontSize = 24.sp, lineHeight = 29.sp), White, lines = 2, align = TextAlign.Center)
            Label(
                status ?: if (parts != null) (if (parts.size == 2) parts[0] else shown.title) else shown.artist, Type.row, if (status != null) White else Soft,
                Modifier.press(CircleShape, isEnabled = !state.isLive && shown.artist.isNotEmpty()) { openArtist(shown) }.padding(horizontal = 8.dp, vertical = 2.dp), 1, TextAlign.Center,
            )
        }
    }
    RoundButton(if (isFavorite) R.drawable.ic_heart_fill else R.drawable.ic_heart, if (isFavorite) "Убрать из избранного" else "В избранное", color = if (isFavorite) palette.contrast else White, size = 48.dp, iconSize = 26.dp) {
        touch.performHapticFeedback(HapticFeedbackType.LongPress)
        Actions.toggleFavorite()
    }
}

@Composable
private fun Air(state: Playing) = Column(Modifier.fillMaxWidth().height(64.dp), Arrangement.Center, Alignment.CenterHorizontally) {
    Row(Modifier.clip(CircleShape).background(Color(0x2EFFFFFF)).padding(horizontal = 12.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Bars(state.isPlaying && !state.isLoading, White, Modifier.size(12.dp))
        Spacer(Modifier.width(7.dp))
        Label("В ЭФИРЕ", Type.eyebrow, White)
    }
    if (state.air != null) Label(state.station?.name ?: "", Type.caption, Soft, Modifier.padding(top = 6.dp), 1)
}

/** Где песня сейчас; обновляется, пока экран виден */
@Composable
fun rememberPosition(every: Long = 250): Long {
    var position by remember { mutableLongStateOf(Playback.position) }
    LaunchedEffect(Live.playing.entry?.id, Live.playing.isPlaying) { while (true) { position = Playback.position; delay(every) } }
    return position
}

/** Полоса песни — «волна», у каждой песни своя. Тянуть можно за любое место */
@Composable
private fun Timeline(song: Song) {
    val position = rememberPosition()
    val duration = Playback.duration.coerceAtLeast(1)
    var held by remember(song.id) { mutableStateOf<Float?>(null) }
    val share = held ?: (position.toFloat() / duration).coerceIn(0f, 1f)
    val heights = remember(song.id) { waveform(song.id) }
    val touch = LocalHapticFeedback.current
    Column(Modifier.fillMaxWidth()) {
        Canvas(
            Modifier.fillMaxWidth().height(46.dp).semantics {
                contentDescription = "Место в песне: ${clock((duration * share / 1000).toInt())} из ${clock((duration / 1000).toInt())}"
                progressBarRangeInfo = ProgressBarRangeInfo(share, 0f..1f)
                setProgress { Playback.seek((it * duration).toLong()); true }
            }.pointerInput(song.id) { detectTapGestures { place -> Playback.seek((place.x / size.width * Playback.duration).toLong()) } }
                .pointerInput(song.id) {
                    detectScrub(
                        onStart = { held = (it / size.width).coerceIn(0f, 1f); touch.performHapticFeedback(HapticFeedbackType.TextHandleMove) },
                        onMove = { held = (it / size.width).coerceIn(0f, 1f) },
                        onEnd = { held?.let { Playback.seek((it * Playback.duration).toLong()) }; held = null },
                    )
                },
        ) {
            val step = size.width / heights.size
            val width = step * 0.56f
            for ((index, height) in heights.withIndex()) {
                val tall = size.height * height
                val isPast = (index + 0.5f) / heights.size <= share
                drawRoundRect(if (isPast) White else Color(0x47FFFFFF), Offset(index * step + (step - width) / 2, (size.height - tall) / 2), Size(width, tall), CornerRadius(width / 2))
            }
        }
        Row(Modifier.fillMaxWidth().padding(top = 4.dp), Arrangement.SpaceBetween) {
            Label(clock((duration * share / 1000).toInt()), Type.caption, if (held != null) White else Soft)
            Label("−" + clock((duration * (1 - share) / 1000).toInt()), Type.caption, Soft)
        }
    }
}

private fun waveform(seed: String): List<Float> {
    var state = seed.fold(5381L) { hash, character -> hash * 33 + character.code }
    var previous = 0.5
    return List(54) { index ->
        state = state * 6364136223846793005L + 1442695040888963407L
        val random = ((state ushr 33) % 1000) / 1000.0
        previous = previous * 0.4 + random * 0.6
        (previous * (0.5 + 0.5 * sin(PI * (index + 0.5) / 54)) * 1.3).coerceIn(0.14, 1.0).toFloat()
    }
}

@Composable
private fun Transport(state: Playing, palette: CoverPalette, isTight: Boolean) = Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
    val touch = LocalHapticFeedback.current
    val isLong = !state.isLive && Playback.duration > 20 * 60_000
    // У радио нет порядка и повтора: очередь собирается на ходу
    if (state.isEndless || state.isLive) RoundButton(R.drawable.ic_queue, "Очередь", color = Soft, size = 48.dp) { Nav.sheet = Sheet.Queue }
    else if (isLong) RoundButton(R.drawable.ic_back10, "Назад на 10 секунд", color = White, size = 48.dp) { Playback.seek(Playback.position - 10_000) }
    else Toggle(R.drawable.ic_shuffle, "Перемешать", state.isShuffled, palette) { Playback.toggleShuffle() }
    RoundButton(R.drawable.ic_previous, "Предыдущая песня", color = White, size = 58.dp, iconSize = 34.dp) { Playback.previous() }
    Box(
        Modifier.size(if (isTight) 70.dp else 78.dp).shadow(14.dp, CircleShape).press(CircleShape, 0.9f) { touch.performHapticFeedback(HapticFeedbackType.LongPress); Playback.toggle() }
            .background(smooth(palette.contrast)).semantics { contentDescription = if (state.isPlaying) "Пауза" else "Играть" },
        Alignment.Center,
    ) {
        if (state.isLoading) Spinner(palette.deep, 30.dp) else Icon(if (state.isPlaying) R.drawable.ic_pause else R.drawable.ic_play, palette.deep, 40.dp)
    }
    RoundButton(R.drawable.ic_next, "Следующая песня", color = White, size = 58.dp, iconSize = 34.dp) { Playback.next() }
    if (state.isEndless || state.isLive) RoundButton(R.drawable.ic_share, "Поделиться", color = Soft, size = 48.dp) { share(state) }
    else if (isLong) RoundButton(R.drawable.ic_ahead30, "Вперёд на 30 секунд", color = White, size = 48.dp) { Playback.seek(Playback.position + 30_000) }
    else Toggle(if (state.repeat == Repeat.One) R.drawable.ic_repeat_one else R.drawable.ic_repeat, when (state.repeat) { Repeat.Off -> "Повтор выключен"; Repeat.All -> "Повтор очереди"; Repeat.One -> "Повтор песни" }, state.repeat != Repeat.Off, palette) { Playback.changeRepeat() }
}

private fun share(state: Playing) {
    val song = state.song ?: return
    if (state.isLive) Messages.show(state.air ?: song.title, R.drawable.ic_live) else Actions.share(song)
}

@Composable
private fun Toggle(icon: Int, about: String, isOn: Boolean, palette: CoverPalette, onClick: () -> Unit) =
    RoundButton(icon, about, color = if (isOn) palette.contrast else Soft, fill = if (isOn) Color(0x33FFFFFF) else Color.Transparent, size = 48.dp, onClick = onClick)

@Composable
private fun BottomRow(state: Playing, palette: CoverPalette) = Row(
    Modifier.fillMaxWidth().clip(CircleShape).background(Color(0x1FFFFFFF)).padding(horizontal = 6.dp, vertical = 2.dp), Arrangement.SpaceAround, Alignment.CenterVertically,
) {
    val sleep = sleepCaption()
    val song = state.song
    if (!state.isLive) Box(Modifier.size(44.dp).press(CircleShape) { Nav.sheet = Sheet.Speed }.semantics { contentDescription = "Скорость" }, Alignment.Center) {
        Label(speedTitle(state.speed), Type.chip, if (state.speed == 1f) White else palette.contrast, lines = 1)
    }
    if (!state.isLive) RoundButton(R.drawable.ic_lyrics, "Текст песни", color = White) { Nav.isLyricsOpen = true }
    Row(Modifier.height(44.dp).press(CircleShape) { Nav.sheet = Sheet.Sleep }.padding(horizontal = 11.dp).semantics { contentDescription = "Таймер сна" }, verticalAlignment = Alignment.CenterVertically) {
        Icon(R.drawable.ic_moon, if (sleep != null) palette.contrast else White)
        if (sleep != null) Label(sleep, Type.chip, palette.contrast, Modifier.padding(start = 6.dp))
    }
    RoundButton(R.drawable.ic_equalizer, "Эквалайзер", color = White) { Nav.open(Page.Equalizer) }
    if (!state.isLive && song != null) RoundButton(R.drawable.ic_playlist_add, "Добавить в плейлист", color = White) { Nav.sheet = Sheet.AddTo(listOf(song)) }
    if (!state.isEndless && !state.isLive) RoundButton(R.drawable.ic_queue, "Очередь", color = White) { Nav.sheet = Sheet.Queue }
}

// MARK: Мини-плеер

@Composable
fun MiniPlayer(modifier: Modifier = Modifier) {
    val state = Live.playing
    val song = state.song ?: return
    val palette = CoverPalette.of(song)
    val scope = rememberCoroutineScope()
    val shift = remember { Animatable(0f) }
    var up by remember { mutableFloatStateOf(0f) }
    val shape = RoundedCornerShape(24.dp)
    val isFavorite = remember(song, Live.favorites) { Library.isFavorite(song) }
    val status = rememberStatus(state)
    Box(
        modifier.fillMaxWidth().height(66.dp).lifted(16.dp, shape, colors.shadow).clip(shape).background(colors.raised)
            .draggable(rememberDraggableState { scope.launch { shift.snapTo(shift.value + it * 0.6f) } }, Orientation.Horizontal, onDragStopped = {
                if (shift.value < -90) Playback.next() else if (shift.value > 90) Playback.previous()
                shift.animateTo(0f)
            })
            .draggable(rememberDraggableState { up += it }, Orientation.Vertical, onDragStarted = { up = 0f }, onDragStopped = { if (up < -40) Nav.isPlayerOpen = true })
            .press(shape, 1f) { Nav.isPlayerOpen = true },
    ) {
        Row(Modifier.fillMaxSize().padding(start = 10.dp, end = 8.dp).graphicsLayer { translationX = shift.value; alpha = 1 - abs(shift.value) / 600 }, verticalAlignment = Alignment.CenterVertically) {
            Cover(song, Modifier.size(46.dp), RoundedCornerShape(12.dp))
            Spacer(Modifier.width(11.dp))
            Column(Modifier.weight(1f)) {
                Label(state.air?.substringAfter(" - ") ?: song.title, Type.button, lines = 1)
                Label(
                    status ?: if (state.air != null) song.title else song.artist,
                    Type.sub.copy(fontSize = 13.sp), if (status != null) colors.accent else colors.second, lines = 1,
                )
            }
            if (!state.isLive) RoundButton(R.drawable.ic_thumb_down, "Не нравится", color = colors.second, size = 38.dp, iconSize = 20.dp) { Actions.dislike() }
            RoundButton(if (isFavorite) R.drawable.ic_heart_fill else R.drawable.ic_heart, if (isFavorite) "Убрать из избранного" else "В избранное", color = if (isFavorite) colors.accent else colors.second, size = 38.dp, iconSize = 21.dp) { Actions.toggleFavorite() }
            Box(Modifier.padding(horizontal = 4.dp).size(42.dp).press(CircleShape, 0.88f) { Playback.toggle() }.background(smooth(palette.accent)).semantics { contentDescription = if (state.isPlaying) "Пауза" else "Играть" }, Alignment.Center) {
                if (state.isLoading) Spinner(White, 20.dp) else Icon(if (state.isPlaying) R.drawable.ic_pause else R.drawable.ic_play, White, 24.dp)
            }
            RoundButton(R.drawable.ic_next, "Следующая песня", color = colors.text, size = 38.dp, iconSize = 24.dp) { Playback.next() }
        }
        if (!state.isLive) {
            val position = rememberPosition(500)
            val share = (position.toFloat() / Playback.duration.coerceAtLeast(1)).coerceIn(0f, 1f)
            Box(Modifier.align(Alignment.BottomStart).fillMaxWidth(share).height(3.dp).background(palette.accent))
        }
    }
}

/** Страница песни, у которой нет картинки: цвет рисованной обложки */
fun drawnColor(seed: String, title: String): Color = Color(DrawnCover(seed, title).base)
