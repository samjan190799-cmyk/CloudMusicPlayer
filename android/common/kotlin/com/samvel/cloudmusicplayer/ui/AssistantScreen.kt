package com.samvel.cloudmusicplayer.ui

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.max
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.AI
import com.samvel.cloudmusicplayer.core.AssistantPrompt
import com.samvel.cloudmusicplayer.core.ChatList
import com.samvel.cloudmusicplayer.core.ChatMessage
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.core.Note
import com.samvel.cloudmusicplayer.core.RUSSIAN
import com.samvel.cloudmusicplayer.core.RadioStations
import com.samvel.cloudmusicplayer.core.songsCount
import com.samvel.cloudmusicplayer.phone.Words
import com.samvel.cloudmusicplayer.player.Actions
import com.samvel.cloudmusicplayer.player.Playback
import java.text.DateFormat
import java.util.Date

@Composable
fun AssistantScreen() {
    val assistant = Actions.assistant
    val messages by assistant.messages.collectAsState()
    val status by assistant.status.collectAsState()
    val progress by assistant.progress.collectAsState()
    val list = rememberLazyListState()
    val keyboard = LocalFocusManager.current
    var draft by rememberSaveable { mutableStateOf("") }
    val send: (String) -> Unit = { text ->
        // Ссылка YouTube — не вопрос: её сразу открывает поиск
        if (Finder.opens(text)) Nav.search(text) else assistant.send(text)
        draft = ""
        keyboard.clearFocus()
    }
    // К последнему сообщению. В пустом чате одно приветствие: его читают с начала
    LaunchedEffect(messages.size, status != null) { if (messages.isEmpty()) list.scrollToItem(0) else list.animateScrollToItem(messages.size + if (status != null) 1 else 0) }
    Column {
        TopBar("Ассистент", isLarge = true) {
            RoundButton(R.drawable.ic_memory, "Память") { Nav.open(Page.Memory) }
            RoundButton(R.drawable.ic_more, "Ещё") {
                Nav.sheet = Sheet.Menu("Ассистент", listOf(Sheet.Row("Настройки ИИ", R.drawable.ic_key) { Nav.select(Tab.Settings) }) +
                    if (messages.isEmpty()) emptyList() else listOf(Sheet.Row("Очистить чат", R.drawable.ic_trash, true) { assistant.clear() }))
            }
        }
        MainList(list)
        LazyColumn(Modifier.weight(1f), list, PaddingValues(horizontal = EDGE, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            if (messages.isEmpty()) item(key = "welcome") { Welcome(send) }
            items(messages, key = { it.id }) { message -> Bubble(message, progress[message.id]) }
            status?.let { item(key = "thinking") { Row(Modifier.clip(RoundedCornerShape(22.dp)).background(colors.card).padding(horizontal = 16.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) { Spinner(size = 18.dp); Spacer(Modifier.width(10.dp)); Label(it.ifEmpty { "Думаю…" }, Type.sub, colors.second) } } }
            item(key = "end") { Spacer(Modifier.height(1.dp)) }
        }
        val ime = with(LocalDensity.current) { WindowInsets.ime.getBottom(this).toDp() }
        Row(Modifier.fillMaxWidth().padding(start = 12.dp, end = 12.dp, top = 6.dp).imePadding().padding(bottom = if (ime > 0.dp) 8.dp else max(0.dp, LocalBottomSpace.current - 8.dp)), verticalAlignment = Alignment.Bottom) {
            Box(Modifier.weight(1f)) { Field(draft, { draft = it }, "Спросите или попросите плейлист…", lines = 5, action = ImeAction.Send) { if (draft.isNotBlank()) send(draft) } }
            Spacer(Modifier.width(8.dp))
            Box(Modifier.size(48.dp).press(CircleShape, 0.9f, draft.isNotBlank() && status == null) { send(draft) }.background(if (draft.isNotBlank() && status == null) colors.accent else colors.fill), Alignment.Center) {
                Icon(R.drawable.ic_send, if (draft.isNotBlank() && status == null) androidx.compose.ui.graphics.Color.White else colors.third, about = "Отправить")
            }
        }
    }
}

@Composable
private fun Welcome(send: (String) -> Unit) = Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(colors.card).padding(18.dp)) {
        Label("Спросите что угодно о музыке", Type.title)
        Spacer(Modifier.height(6.dp))
        Label("Соберу плейлист под настроение, занятие или жанр. Знаю все ваши ♥, скачанное и плейлисты: «собери всё медленное из избранного», «добавь это в мой плейлист».", Type.body, colors.second)
        Spacer(Modifier.height(6.dp))
        Label("Помню, что расскажете: «не включай этого исполнителя», «по вечерам слушаю джаз». Радио и волна тоже это учтут.", Type.body, colors.second)
        if (!AI.isReady) {
            Spacer(Modifier.height(12.dp))
            Label("Для умных ответов нужен ключ ИИ: Gemini, ChatGPT или Claude. Без него ассистент ищет песни по словам.", Type.sub, colors.second)
            Spacer(Modifier.height(10.dp))
            Capsule("Добавить ключ", R.drawable.ic_key, true) { Nav.select(Tab.Settings) }
        }
    }
    val own = if (Live.favorites.isEmpty()) emptyList() else listOf("Собери плейлист из всего моего избранного", "Разложи моё избранное по плейлистам", "Найди новое, похожее на моё избранное")
    for (text in own + listOf("Создай плейлист для дороги на 50 песен", "Спокойная музыка для работы", "Русский рок 2000-х", "Что ты обо мне помнишь?")) {
        Row(Modifier.fillMaxWidth().press(RoundedCornerShape(18.dp)) { send(text) }.background(colors.fill).padding(horizontal = 16.dp, vertical = 13.dp), verticalAlignment = Alignment.CenterVertically) {
            Label(text, Type.row, modifier = Modifier.weight(1f))
            Icon(R.drawable.ic_right, colors.third, 18.dp)
        }
    }
}

@Composable
private fun Bubble(message: ChatMessage, step: String?) = Column(Modifier.fillMaxWidth().animateContentSize(), horizontalAlignment = if (message.isUser) Alignment.End else Alignment.Start) {
    if (message.text.isNotEmpty()) Box(
        Modifier.widthIn(max = 560.dp).padding(start = if (message.isUser) 44.dp else 0.dp, end = if (message.isUser) 0.dp else 16.dp).clip(RoundedCornerShape(22.dp))
            .background(if (message.isUser) colors.accent else colors.card).padding(horizontal = 16.dp, vertical = 11.dp),
    ) { SelectionContainer { Label(message.text, Type.body, if (message.isUser) androidx.compose.ui.graphics.Color.White else if (message.isError) colors.danger else colors.text) } }
    message.memoryNote?.let { Row(Modifier.padding(top = 6.dp).press(CircleShape) { Nav.open(Page.Memory) }.padding(horizontal = 8.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) { Icon(R.drawable.ic_memory, colors.second, 16.dp); Spacer(Modifier.width(6.dp)); Label(it, Type.sub, colors.second) } }
    if (message.isError) Capsule("Повторить", R.drawable.ic_refresh, modifier = Modifier.padding(top = 8.dp)) { Actions.assistant.retry() }
    message.list?.let { Spacer(Modifier.height(8.dp)); ListCard(message, it, step) }
}

/** Плейлист в ответе: песни появляются по мере того, как находятся */
@Composable
private fun ListCard(message: ChatMessage, list: ChatList, step: String?) = Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(colors.card).padding(14.dp)) {
    val assistant = Actions.assistant
    var isWhole by rememberSaveable(message.id) { mutableStateOf(false) }
    val isSaved = remember(list, Live.playlists) { assistant.isSaved(list) }
    Row(verticalAlignment = Alignment.CenterVertically) {
        PlaylistCover(list.songs, message.id, list.name, Modifier.size(60.dp))
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Label(list.name, Type.headline, lines = 2)
            Label(if (list.isResolved && step == null) songsCount(list.songs.size) else step ?: "Ищу песни…", Type.sub, colors.second)
        }
        if (!list.isResolved || step != null) Spinner(size = 20.dp)
    }
    if (list.description.isNotEmpty()) Label(list.description, Type.sub, colors.second, Modifier.padding(top = 8.dp))
    if (list.songs.isEmpty() && list.isResolved) Label("Песни не нашлись — попробуйте сказать иначе.", Type.body, colors.second, Modifier.padding(top = 10.dp))
    if (list.songs.isNotEmpty()) {
        Row(Modifier.padding(top = 12.dp), Arrangement.spacedBy(8.dp)) {
            Capsule("Слушать", R.drawable.ic_play, true, Modifier.weight(1f)) { assistant.play(message) }
            Capsule(if (isSaved) "В медиатеке" else if (list.target != null) "Добавить" else "Сохранить", if (isSaved) R.drawable.ic_check else R.drawable.ic_add, modifier = Modifier.weight(1f), isEnabled = !isSaved && list.isResolved) { assistant.store(message.id) }
        }
        Spacer(Modifier.height(6.dp))
        val shown = if (isWhole) list.songs else list.songs.take(5)
        for ((index, song) in shown.withIndex()) ChatSong(index + 1, song) { assistant.play(message, index) }
        if (list.songs.size > 5) Label(if (isWhole) "Свернуть" else "Показать все песни: ${list.songs.size}", Type.button, colors.accent, Modifier.press(CircleShape) { isWhole = !isWhole }.padding(horizontal = 10.dp, vertical = 10.dp))
    }
    if (list.isResolved && step == null) {
        for ((title, songs) in list.gaps) Label("$title: " + songs.take(5).joinToString(", ") + if (songs.size > 5) " и ещё ${songs.size - 5}" else "", Type.sub, colors.second, Modifier.padding(top = 8.dp))
        if (list.gaps.isNotEmpty()) Capsule("Искать ещё раз", R.drawable.ic_refresh, modifier = Modifier.padding(top = 10.dp)) { assistant.searchAgain(message) }
    }
}

@Composable
private fun ChatSong(number: Int, song: com.samvel.cloudmusicplayer.core.Song, onClick: () -> Unit) = Row(
    Modifier.fillMaxWidth().press(RoundedCornerShape(16.dp), 0.98f, onLong = { Nav.sheet = Sheet.OfSong(song) }, onClick = onClick).padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically,
) {
    Label("$number", Type.sub, colors.third, Modifier.width(26.dp))
    Cover(song, Modifier.size(42.dp), RoundedCornerShape(11.dp))
    Spacer(Modifier.width(10.dp))
    Column(Modifier.weight(1f)) { Label(song.title, Type.row, if (Live.playing.song?.id == song.id) colors.accent else colors.text, lines = 1); Label(song.artist, Type.sub, colors.second, lines = 1) }
    val isFavorite = remember(song, Live.favorites) { Library.isFavorite(song) }
    RoundButton(if (isFavorite) R.drawable.ic_heart_fill else R.drawable.ic_heart, "В избранное", color = if (isFavorite) colors.accent else colors.third, size = 38.dp, iconSize = 20.dp) { Actions.toggleFavorite(song) }
}

// MARK: Память

@Composable
fun MemoryPage() {
    val notes by Library.notes.flow.collectAsState()
    var version by remember { mutableIntStateOf(0) }
    val stations = remember(version, Live.playing.entry?.id) { AssistantPrompt.stations() }
    val all = remember { RadioStations.genres + RadioStations.moods }
    val out = remember(Live.dislikes, notes) { AssistantPrompt.artistsOut() }
    val date = remember { DateFormat.getDateInstance(DateFormat.LONG, RUSSIAN) }
    Frame("Память") {
        item(key = "notes") { Section("Вы рассказали") }
        if (notes.isEmpty()) item(key = "none") { Hint("Пока ничего. Напишите в чат, например: «не включай этого исполнителя», «люблю Кино», «по вечерам слушаю джаз».") }
        items(notes.reversed(), key = { "note ${it.at} ${it.text}" }) { note ->
            MenuRow(note.text, R.drawable.ic_note, date.format(Date(note.at)) + when (note.opinion) { Note.Opinion.Ban -> " · нет в радио, волне и подборках"; Note.Opinion.Love -> " · чаще в радио и волне"; null -> "" }, trailing = {
                RoundButton(R.drawable.ic_close, "Забыть", color = colors.third, size = 40.dp, iconSize = 18.dp) { Library.forget(listOf(note)) }
            })
        }
        item(key = "where") {
            val place = when {
                Live.account.login != null -> "Память общая для ваших устройств: она хранится на них и в вашем аккаунте."
                AI.isReady -> "Память хранится ${Words.ON_THIS}."
                else -> "Память хранится только ${Words.ON_THIS} и никуда не отправляется."
            }
            Hint(if (AI.isReady) "$place В ${AI.provider.title} она уходит вместе с вашим вопросом и когда ИИ подбирает «Мою волну»." else place)
        }
        item(key = "likes") {
            Section("♥ Избранное")
            val artists = remember(Live.favorites) { AssistantPrompt.favoriteArtists().take(6).map { it.first } }
            MenuRow(if (Live.favorites.isEmpty()) "Пока нет" else songsCount(Live.favorites.size), R.drawable.ic_heart_fill, if (artists.isEmpty()) "Ставьте ♥ в плеере — радио добавит похожего" else "Чаще всего: " + artists.joinToString(", "), trailing = { Icon(R.drawable.ic_right, colors.third, 18.dp) }) { Nav.open(Page.Favorites) }
        }
        item(key = "dislikes") {
            Section("👎 Не нравится")
            MenuRow(if (Live.dislikes.isEmpty()) "Пока нет" else songsCount(Live.dislikes.size), R.drawable.ic_thumb_down_fill, if (out.isEmpty()) "Песня с 👎 сама больше не включается" else "Больше не включаю: " + out.joinToString(", "), trailing = { Icon(R.drawable.ic_right, colors.third, 18.dp) }) { Nav.open(Page.Disliked) }
        }
        if (stations.isNotEmpty()) {
            item(key = "radio") { Section("Радио") }
            items(stations, key = { "station ${it.title}" }) { station ->
                MenuRow(station.title, R.drawable.ic_radio, listOfNotNull("Прозвучало: ${station.songs}", station.likes.takeIf { it > 0 }?.let { "♥ $it" }, station.dislikes.takeIf { it > 0 }?.let { "👎 $it" }).joinToString(" · "), trailing = {
                    RoundButton(R.drawable.ic_close, "Забыть станцию", color = colors.third, size = 40.dp, iconSize = 18.dp) { all.firstOrNull { it.title == station.title }?.let(Playback::forget); version += 1 }
                })
            }
            item(key = "about") { Hint("Станция не повторяет то, что звучало, и чаще ставит похожее на песни с ♥.") }
        }
        if (notes.isNotEmpty() || stations.isNotEmpty()) item(key = "all") {
            Spacer(Modifier.height(12.dp))
            MenuRow("Забыть всё", R.drawable.ic_trash, color = colors.danger) {
                Nav.sheet = Sheet.Ask("Забыть всё?", "Сотрутся записи из чата и история радио. ♥ и 👎 останутся.", "Забыть") {
                    Library.notes.update { emptyList() }
                    all.forEach(Playback::forget)
                    version += 1
                }
            }
        }
    }
}

@Composable
fun Hint(text: String) = Label(text, Type.sub, colors.second, Modifier.padding(horizontal = EDGE, vertical = 6.dp))
