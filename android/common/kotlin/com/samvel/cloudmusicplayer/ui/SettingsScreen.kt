package com.samvel.cloudmusicplayer.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.Account
import com.samvel.cloudmusicplayer.core.AI
import com.samvel.cloudmusicplayer.core.AIProvider
import com.samvel.cloudmusicplayer.core.Apple
import com.samvel.cloudmusicplayer.core.ContentFilter
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.songsCount
import com.samvel.cloudmusicplayer.phone.Journal
import com.samvel.cloudmusicplayer.phone.Machine
import com.samvel.cloudmusicplayer.phone.Messages
import com.samvel.cloudmusicplayer.phone.Words
import com.samvel.cloudmusicplayer.player.Actions
import com.samvel.cloudmusicplayer.player.CacheSize
import com.samvel.cloudmusicplayer.player.Downloads
import com.samvel.cloudmusicplayer.player.Equalizer
import com.samvel.cloudmusicplayer.player.SleepTimer
import com.samvel.cloudmusicplayer.player.SongCache
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
fun SettingsScreen() {
    val list = rememberLazyListState()
    OnTabAgain { list.animateScrollToItem(0) }
    MainList(list)
    LazyColumn(state = list, contentPadding = PaddingValues(bottom = LocalBottomSpace.current), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        item { TopBar("Настройки", isLarge = true) }
        item { AccountRow() }
        item { Look() }
        item {
            Group("Звук") {
                MenuRow("Проверка звука", R.drawable.ic_sound, "Покажет, почему песня молчит", trailing = { Next() }) { Nav.open(Page.SoundCheck) }
                Toggle("Одинаковая громкость", "Громкие песни играют чуть тише", "loudnessNormalization", true)
                MenuRow("Эквалайзер", R.drawable.ic_equalizer, Equalizer.title, trailing = { Next() }) { Nav.open(Page.Equalizer) }
                val sleep = sleepCaption()
                MenuRow("Таймер сна", R.drawable.ic_moon, if (SleepTimer.isAfterSong) "После этой песни" else sleep?.let { "Осталось: $it" } ?: "Выключен", trailing = { Next() }) { Nav.sheet = Sheet.Sleep }
            }
        }
        item { Assistant() }
        item {
            Group("Подбор песен", "Действует там, где песни подбирает приложение: радио, «Моя волна», «Похожие». Поиск, чарты и ваша медиатека не меняются.") {
                Toggle("Без ненормативной лексики", "Пропускать песни с пометкой Explicit", ContentFilter.EXPLICIT, true) { Account.send() }
                Toggle("Без сатанинского и оккультного", "Пропускать такие песни и группы, скрыть станцию «Метал»", ContentFilter.DARK, true) { Account.send() }
                MenuRow("Мой регион", R.drawable.ic_globe, countryName(Apple.country) + if (Core.prefs.get("region") == null) " · автоматически" else "", trailing = { Next() }) { Nav.open(Page.Region) }
            }
        }
        item { QuickAccess() }
        item { Storage() }
        item {
            Group("О приложении") {
                BackgroundRow()
                MenuRow("Журнал", R.drawable.ic_list, "Подробно: что происходило с музыкой", trailing = { Next() }) { Nav.open(Page.Journal) }
                MenuRow("Открытые программы", R.drawable.ic_info, "Из чего сделано приложение", trailing = { Next() }) { Nav.open(Page.Licenses) }
            }
        }
        item { Label(Words.ABOUT, Type.caption, colors.third, Modifier.fillMaxWidth().padding(18.dp), align = TextAlign.Center) }
    }
}

@Composable
fun Group(title: String, note: String? = null, top: Dp = 26.dp, content: @Composable ColumnScope.() -> Unit) = Column {
    Section(title, top = top)
    Column(Modifier.padding(horizontal = EDGE).clip(RoundedCornerShape(24.dp)).background(colors.card).padding(vertical = 6.dp), content = content)
    if (note != null) Label(note, Type.sub, colors.third, Modifier.padding(horizontal = EDGE + 6.dp, vertical = 8.dp))
}

@Composable
fun Next() = Icon(R.drawable.ic_right, colors.third, 18.dp)

/** Переключатель, который помнит себя в настройках */
@Composable
private fun Toggle(title: String, about: String, key: String, isOnFirst: Boolean, onChange: (Boolean) -> Unit = {}) {
    // Переключить могли и на другом устройстве
    var isOn by remember(key, Live.account.at) { mutableStateOf(Core.prefs.bool(key, isOnFirst)) }
    ToggleRow(title, about, isOn) { isOn = it; Core.prefs.put(key, it.toString()); onChange(it) }
}

@Composable
private fun ToggleRow(title: String, about: String?, isOn: Boolean, onChange: (Boolean) -> Unit) = MenuRow(title, null, about, trailing = {
    // Длинная подпись не подходит к переключателю вплотную
    Spacer(Modifier.width(10.dp))
    Switch(isOn, onChange, colors = SwitchDefaults.colors(checkedTrackColor = colors.accent, checkedThumbColor = Color.White, uncheckedTrackColor = colors.fill, uncheckedThumbColor = colors.third, uncheckedBorderColor = Color.Transparent))
}) { onChange(!isOn) }

@Composable
private fun Look() = Group("Оформление") {
    Column(Modifier.padding(horizontal = EDGE - 4.dp, vertical = 8.dp), Arrangement.spacedBy(12.dp)) {
        Label("Тема", Type.row)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { for (look in Appearance.entries) Chip(look.title, Appearance.current == look) { Appearance.current = look } }
        Label("Цвет кнопок", Type.row)
        Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) {
            for (accent in Accent.entries) Box(
                Modifier.size(38.dp).border(2.5.dp, if (Accent.current == accent) shade(accent) else Color.Transparent, CircleShape).padding(5.dp).press(CircleShape, 0.85f) { Accent.current = accent }
                    .background(shade(accent)).semantics { contentDescription = accent.title },
            )
        }
    }
}

@Composable
private fun shade(accent: Accent) = Color(if (colors.isNight) accent.night else accent.day)

// MARK: ИИ

@Composable
private fun Assistant() {
    val scope = rememberCoroutineScope()
    var provider by remember { mutableStateOf(AI.provider) }
    var key by remember(provider) { mutableStateOf(AI.key(provider)) }
    var result by remember(provider) { mutableStateOf<Pair<Boolean, String>?>(null) }
    var isChecking by remember { mutableStateOf(false) }
    Group("Ассистент", "С ключом ассистент отвечает на вопросы и собирает плейлисты по любому описанию, а «Моя волна» подбирает новое по вашему избранному. Ключ хранится только ${Words.ON_THIS}.") {
        Column(Modifier.padding(horizontal = EDGE - 4.dp, vertical = 8.dp), Arrangement.spacedBy(10.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { for (one in AIProvider.entries) Chip(one.name, provider == one) { provider = one; AI.provider = one } }
            Field(key, { key = it.trim(); result = null; Core.prefs.put(provider.keyName, key.ifEmpty { null }) }, "Ключ ${provider.name}", icon = R.drawable.ic_key, isSecret = true, capitals = KeyboardCapitalization.None)
            result?.let { (isGood, text) -> Label(text, Type.sub, if (isGood) colors.good else colors.danger) }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Capsule("Взять ключ", R.drawable.ic_link, modifier = Modifier.weight(1f)) { if (!Machine.open(provider.keyPage)) Messages.show("Откройте ${provider.keyPage} в браузере", R.drawable.ic_link) }
                Capsule("Проверить", R.drawable.ic_check, true, Modifier.weight(1f), key.isNotEmpty() && !isChecking, isChecking) { scope.launch { isChecking = true; result = AI.check(provider); isChecking = false } }
            }
        }
        MenuRow("Память", R.drawable.ic_memory, "Что приложение знает о вашем вкусе", trailing = { Next() }) { Nav.open(Page.Memory) }
    }
}

// MARK: Место

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Storage() {
    var limit by remember { mutableIntStateOf(CacheSize.megabytes) }
    var version by remember { mutableIntStateOf(0) }
    var cached by remember { mutableStateOf<Long?>(null) }
    LaunchedEffect(version) { cached = withContext(Dispatchers.IO) { runCatching { SongCache.space }.getOrNull() } }
    Group(Words.PLACE, "Песни, которые вы слушали, лежат во временной памяти и включаются снова без интернета. Старые уходят сами.") {
        MenuRow("Скачанная музыка", R.drawable.ic_downloaded, "${songsCount(Live.downloaded.size)} · ${size(Downloads.bytes)}. Свободно ${freeSpace()}", trailing = { Next() }) { Nav.open(Page.Downloaded) }
        Toggle("Скачивать избранное", "Песни с ♥ сами сохраняются для прослушивания без интернета", Actions.AUTO_DOWNLOAD, true) { if (it) Downloads.add(Live.favorites) }
        Column(Modifier.padding(horizontal = EDGE - 4.dp, vertical = 8.dp), Arrangement.spacedBy(10.dp)) {
            Label("Временная память: ${cached?.let(::size) ?: "…"}", Type.row)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                for (megabytes in CacheSize.all) Chip(if (megabytes < 1000) "$megabytes МБ" else "${megabytes / 1000} ГБ", limit == megabytes) {
                    limit = megabytes
                    Core.prefs.put(CacheSize.KEY, megabytes.toString())
                    Messages.show("Новый размер заработает со следующего запуска", R.drawable.ic_info)
                }
            }
        }
        MenuRow("Освободить временную память", R.drawable.ic_trash) { SongCache.clear(); version += 1; Messages.show("Временная память очищена", R.drawable.ic_trash) }
        if (Live.history.isNotEmpty()) MenuRow("Очистить историю", R.drawable.ic_history, "Записей: ${Live.history.size}") { askToClearHistory() }
        if (Live.downloaded.isNotEmpty()) MenuRow("Удалить всё скачанное", R.drawable.ic_trash, color = colors.danger) {
            Nav.sheet = Sheet.Ask("Удалить всю скачанную музыку?", "Плейлисты и избранное сохранятся, но песни придётся скачать заново.", "Удалить") {
                Downloads.delete(Live.downloaded.map { it.song })
                Messages.show("Скачанное удалено", R.drawable.ic_trash)
            }
        }
    }
}

// MARK: Эквалайзер

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun EqualizerPage() = Frame("Эквалайзер", buttons = { if (Equalizer.preset == Equalizer.CUSTOM) RoundButton(R.drawable.ic_refresh, "Сбросить", color = colors.second) { Equalizer.reset() } }) {
    item { ToggleRow("Эквалайзер", Equalizer.title, Equalizer.isEnabled) { Equalizer.toggle() } }
    item {
        Row(Modifier.padding(horizontal = EDGE, vertical = 10.dp).fillMaxWidth().height(260.dp).clip(RoundedCornerShape(24.dp)).background(colors.card).padding(horizontal = 8.dp, vertical = 14.dp)) {
            for (band in 0 until Equalizer.BANDS) Band(band, Modifier.weight(1f))
        }
    }
    item {
        FlowRow(Modifier.padding(horizontal = EDGE), Arrangement.spacedBy(8.dp), Arrangement.spacedBy(8.dp)) {
            for (preset in Equalizer.presets) Chip(preset.title, Equalizer.isEnabled && Equalizer.preset == preset.id) { Equalizer.select(preset) }
            Chip("Своя настройка", Equalizer.isEnabled && Equalizer.preset == Equalizer.CUSTOM) { Equalizer.selectCustom() }
        }
    }
    item { Spacer(Modifier.height(8.dp)); Hint("Двигайте полоски: слева басы, справа высокие. Действует на всё, что играет: песни, скачанное и радио.") }
}

@Composable
private fun Band(band: Int, modifier: Modifier) {
    val value = Equalizer.gains[band]
    var height by remember { mutableIntStateOf(1) }
    var held by remember { mutableFloatStateOf(0f) }
    fun at(y: Float) = Equalizer.LIMIT * (1 - 2 * (y / height).coerceIn(0f, 1f))
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally) {
        Label(if (value == 0f) "0" else (if (value > 0) "+" else "−") + "${kotlin.math.abs(value).toInt()}", Type.caption.copy(fontSize = 10.sp), colors.second, lines = 1)
        Box(
            Modifier.weight(1f).fillMaxWidth().padding(vertical = 6.dp).onSizeChanged { height = it.height.coerceAtLeast(1) }
                .pointerInput(band) { detectTapGestures { Equalizer.setGain(band, at(it.y)) } }
                .draggable(rememberDraggableState { held += it; Equalizer.setGain(band, at(held)) }, Orientation.Vertical, onDragStarted = { held = it.y })
                .semantics {
                    contentDescription = "Полоса ${Equalizer.labels[band]} герц"
                    progressBarRangeInfo = ProgressBarRangeInfo(value, -Equalizer.LIMIT..Equalizer.LIMIT)
                    setProgress { Equalizer.setGain(band, it); true }
                },
        ) {
            Box(Modifier.align(Alignment.Center).width(6.dp).fillMaxSize().background(colors.fill, CircleShape))
            val share = (value + Equalizer.LIMIT) / (2 * Equalizer.LIMIT)
            Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
                Spacer(Modifier.weight((1 - share).coerceAtLeast(0.001f)))
                Box(Modifier.size(20.dp).background(if (Equalizer.isEnabled) colors.accent else colors.third, CircleShape))
                Spacer(Modifier.weight(share.coerceAtLeast(0.001f)))
            }
        }
        Label(Equalizer.labels[band], Type.caption.copy(fontSize = 10.sp), colors.third, lines = 1)
    }
}

// MARK: Журнал

@Composable
fun JournalPage() {
    var text by remember { mutableStateOf(Journal.text) }
    Frame("Журнал", buttons = {
        RoundButton(R.drawable.ic_refresh, "Обновить") { text = Journal.text }
        RoundButton(R.drawable.ic_copy, "Скопировать") { Machine.copy(text); Messages.show("Журнал скопирован", R.drawable.ic_copy) }
    }) {
        item { Hint("Что происходило с музыкой с последнего запуска. Здесь нет ключей и паролей.") }
        item { SelectionContainer { Label(text.ifEmpty { "Пока пусто" }, Type.caption.copy(fontFamily = FontFamily.Monospace, fontSize = 11.sp, lineHeight = 15.sp), colors.second, Modifier.padding(horizontal = EDGE, vertical = 8.dp)) } }
    }
}

@Composable
fun LicensesPage() {
    // Текст длинный: частями он открывается сразу и не тормозит
    val parts = remember { runCatching { Machine.licenses().split("\n\n") }.getOrDefault(emptyList()) }
    Frame("Открытые программы") { items(parts) { Label(it, Type.sub, colors.second, Modifier.padding(horizontal = EDGE, vertical = 6.dp)) } }
}
