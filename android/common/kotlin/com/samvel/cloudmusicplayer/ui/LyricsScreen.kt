package com.samvel.cloudmusicplayer.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Lyrics
import com.samvel.cloudmusicplayer.core.LyricsFinder
import com.samvel.cloudmusicplayer.core.Song
import com.samvel.cloudmusicplayer.core.clock
import com.samvel.cloudmusicplayer.phone.Messages
import com.samvel.cloudmusicplayer.phone.Words
import com.samvel.cloudmusicplayer.player.Playback
import java.util.Locale
import kotlin.math.abs
import kotlinx.coroutines.delay

/** На сколько текст звучит позже своих меток. Подстроили для записи — запоминаем */
private object Shifts {
    private const val KEY = "lyricsShifts"
    private val values = LinkedHashMap<String, Double>().apply {
        Core.prefs.get(KEY)?.lines()?.forEach { line -> val at = line.lastIndexOf('='); if (at > 0) line.drop(at + 1).toDoubleOrNull()?.let { put(line.take(at), it) } }
    }

    operator fun get(id: String) = values[id] ?: 0.0
    operator fun set(id: String, value: Double) {
        values.remove(id)
        if (abs(value) > 0.01) values[id] = value
        while (values.size > 300) values.remove(values.keys.first())
        Core.prefs.put(KEY, values.entries.joinToString("\n") { "${it.key}=${it.value}" })
    }
}

/** Текст песни поверх плеера: строка, которую поют, — по центру. Нажали на строку — песня оттуда. `margin` — как у плеера */
@Composable
fun LyricsScreen(song: Song, top: Color, bottom: Color, palette: CoverPalette, margin: Dp = 0.dp) {
    var attempt by remember(song.id) { mutableIntStateOf(0) }
    var lyrics by remember(song.id) { mutableStateOf<Lyrics?>(null) }
    var isLoading by remember(song.id) { mutableStateOf(true) }
    LaunchedEffect(song.id, attempt) {
        isLoading = true
        // Длина записи отличает версии песни: ждём, пока плеер её узнает
        repeat(20) { if (Playback.duration <= 0) delay(250) }
        lyrics = LyricsFinder.find(song, if (Playback.duration > 0) Playback.duration / 1000.0 else song.seconds.toDouble())
        isLoading = false
    }
    KeepAwake()
    // Где плееру нужен отступ, там текст встаёт по краям страницы: 24 dp — это собственный отступ плеера
    val side = if (margin > 0.dp) margin + 24.dp else 0.dp
    Column(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(top, bottom))).statusBarsPadding().navigationBarsPadding().padding(horizontal = side)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Cover(song, Modifier.size(46.dp), RoundedCornerShape(12.dp))
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Label(song.title, Type.button, Color.White, lines = 1)
                Label(song.artist, Type.sub, Color(0xBFFFFFFF), lines = 1)
            }
            RoundButton(if (Live.playing.isPlaying) R.drawable.ic_pause else R.drawable.ic_play, if (Live.playing.isPlaying) "Пауза" else "Играть", color = Color.White) { Playback.toggle() }
            RoundButton(R.drawable.ic_close, "Закрыть текст", color = Color.White) { Nav.isLyricsOpen = false }
        }
        Box(Modifier.weight(1f)) {
            val found = lyrics
            when {
                found != null && found.lines.isNotEmpty() -> Synced(song, found, palette)
                found?.isInstrumental == true -> Say(R.drawable.ic_note, "Инструментальная композиция", "В этой песне нет слов")
                found?.plain != null -> LazyColumn(contentPadding = PaddingValues(24.dp)) { item { Label(found.plain!!, Type.headline.copy(lineHeight = 30.sp), Color.White) } }
                isLoading -> Column(Modifier.fillMaxSize(), Arrangement.spacedBy(12.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) { Spinner(Color.White); Label("Ищу текст…", Type.sub, Color(0xBFFFFFFF)) }
                else -> Say(R.drawable.ic_lyrics, "Текст не найден", "В открытой базе LRCLIB пока нет текста этой песни.", "Искать ещё раз") { attempt += 1 }
            }
        }
        Label("Тексты: LRCLIB", Type.caption, Color(0x73FFFFFF), Modifier.fillMaxWidth().padding(vertical = 8.dp), align = TextAlign.Center)
    }
}

@Composable
private fun Say(icon: Int, title: String, text: String, button: String? = null, onClick: () -> Unit = {}) = Column(Modifier.fillMaxSize().padding(36.dp), Arrangement.spacedBy(8.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
    Icon(icon, Color(0xBFFFFFFF), 40.dp)
    Label(title, Type.title, Color.White, align = TextAlign.Center)
    Label(text, Type.body, Color(0xBFFFFFFF), align = TextAlign.Center)
    if (button != null) Label(button, Type.button, Color.White, Modifier.padding(top = 8.dp).press(CircleShape, onClick = onClick).background(Color(0x2EFFFFFF)).padding(horizontal = 20.dp, vertical = 12.dp))
}

@Composable
private fun Synced(song: Song, lyrics: Lyrics, palette: CoverPalette) = Column(Modifier.fillMaxSize()) {
    var shift by remember(song.id) { mutableDoubleStateOf(Shifts[song.id]) }
    var current by remember(song.id) { mutableIntStateOf(-1) }
    /** Листает человек — сами не прокручиваем несколько секунд */
    var touched by remember { mutableLongStateOf(0L) }
    val list = rememberLazyListState()
    fun move(value: Double) { shift = value.coerceIn(-60.0, 60.0); Shifts[song.id] = shift }
    LaunchedEffect(song.id, shift) { while (true) { current = lyrics.index(Playback.position / 1000.0 - shift); delay(100) } }
    LaunchedEffect(list.interactionSource) { list.interactionSource.interactions.collect { if (it is androidx.compose.foundation.interaction.DragInteraction) touched = System.currentTimeMillis() } }
    BoxWithConstraints(Modifier.weight(1f).fillMaxWidth()) {
        val height = constraints.maxHeight
        LaunchedEffect(current) {
            if (current < 0 || System.currentTimeMillis() - touched < 3_500) return@LaunchedEffect
            val row = list.layoutInfo.visibleItemsInfo.firstOrNull { it.index == current }
            // Строка на экране — плавно подвинуть; далеко (перемотали) — сразу к ней
            if (row != null) list.animateScrollBy(row.offset + row.size / 2 - height * 0.4f) else list.scrollToItem(current, -(height * 0.4f).toInt())
        }
        LazyColumn(state = list, contentPadding = PaddingValues(top = maxHeight * 0.35f, bottom = maxHeight * 0.5f, start = 14.dp, end = 14.dp)) {
            itemsIndexed(lyrics.lines) { index, line ->
                val color by animateColorAsState(if (index == current) Color.White else Color(if (index < current) 0x59FFFFFF else 0x80FFFFFF), label = "line")
                Label(
                    line.text.ifEmpty { "♪" }, Type.hero.copy(fontSize = 25.sp, lineHeight = 32.sp), color,
                    Modifier.fillMaxWidth().press(RoundedCornerShape(16.dp), 0.98f, onLong = {
                        move(Playback.position / 1000.0 - line.time)
                        Messages.show("Текст подстроен под запись", R.drawable.ic_lyrics)
                    }) { touched = 0; Playback.seek(((line.time + shift) * 1000).toLong().coerceAtLeast(0)) }.padding(horizontal = 10.dp, vertical = 9.dp),
                )
            }
        }
    }
    val length = lyrics.seconds
    if (length != null && Playback.duration > 0 && abs(length - Playback.duration / 1000.0) > 4 && abs(shift) < 0.01) Label(
        "Текст от версии ${clock(length.toInt())}, а звучит ${clock((Playback.duration / 1000).toInt())}. ${Words.HOLD_LINE}, которую сейчас поют, — текст подстроится.",
        Type.sub, Color(0xBFFFFFFF), Modifier.padding(horizontal = 24.dp, vertical = 6.dp), align = TextAlign.Center,
    )
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), Arrangement.SpaceBetween, Alignment.CenterVertically) {
        Shift("− Раньше") { move(shift - 0.25) }
        val seconds = String.format(Locale.ROOT, "%.2f", abs(shift)).trimEnd('0').trimEnd('.').replace('.', ',')
        Label(if (abs(shift) < 0.01) "Текст в такт" else if (shift > 0) "Позже на $seconds с" else "Раньше на $seconds с", Type.chip, if (abs(shift) < 0.01) Color(0xBFFFFFFF) else palette.contrast, Modifier.press(CircleShape) { move(0.0) }.padding(horizontal = 12.dp, vertical = 8.dp))
        Shift("Позже +") { move(shift + 0.25) }
    }
}

@Composable
private fun Shift(text: String, onClick: () -> Unit) = Label(text, Type.chip, Color.White, Modifier.press(CircleShape, onClick = onClick).background(Color(0x1FFFFFFF)).padding(horizontal = 14.dp, vertical = 10.dp))
