package com.samvel.cloudmusicplayer.ui

import androidx.annotation.DrawableRes
import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalAutofillManager
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.contentType
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.withStarted
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.Account
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.RUSSIAN
import com.samvel.cloudmusicplayer.core.SharedDevice
import com.samvel.cloudmusicplayer.core.plural
import com.samvel.cloudmusicplayer.core.songsCount
import com.samvel.cloudmusicplayer.phone.Connection
import com.samvel.cloudmusicplayer.phone.Machine
import com.samvel.cloudmusicplayer.phone.Messages
import com.samvel.cloudmusicplayer.phone.ThisDevice
import com.samvel.cloudmusicplayer.phone.Words
import com.samvel.cloudmusicplayer.player.Downloads
import com.samvel.cloudmusicplayer.player.Playback
import io.nayuki.qrcodegen.QrCode
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Вход. Отдельно от экрана: ушли с него — начатое доводится до конца */
private object Entrance {
    enum class Way(val title: String) { In("Войти"), New("Создать аккаунт") }

    var way by mutableStateOf(Way.In)
    var login by mutableStateOf("")
    var password by mutableStateOf("")
    var problem by mutableStateOf<String?>(null)
    var isBusy by mutableStateOf(false)
        private set
    val isReady get() = login.isNotBlank() && password.isNotEmpty() && !isBusy

    fun enter() {
        if (!isReady) return
        isBusy = true
        problem = null
        Playback.scope.launch {
            problem = if (way == Way.In) Account.signIn(login, password) else Account.signUp(login, password)
            if (problem == null) password = ""
            isBusy = false
        }
    }
}

@Composable
fun AccountPage() {
    val login = Live.account.login
    var before by remember { mutableStateOf(login) }
    val autofill = LocalAutofillManager.current
    LaunchedEffect(login) {
        if (before == null && login != null) {
            // Телефон предложит запомнить пароль: почты у аккаунта нет, и прислать новый некуда
            autofill?.commit()
            Messages.show("Вы вошли. Песни становятся общими", R.drawable.ic_cloud_done)
            if (Nav.code != null) Nav.open(Page.Connect)
        }
        before = login
    }
    if (login == null) SignInPage() else MyAccountPage()
}

// MARK: Ещё не вошли

@Composable
private fun SignInPage() = Frame("Вход") {
    item(key = "about") {
        Row(Modifier.padding(horizontal = EDGE).padding(top = 2.dp, bottom = 14.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(52.dp).background(colors.accent.copy(alpha = 0.14f), CircleShape), Alignment.Center) { Icon(R.drawable.ic_devices, colors.accent, 26.dp) }
            Spacer(Modifier.width(14.dp))
            Column(Modifier.weight(1f)) {
                Label("Свои песни на всех устройствах", Type.headline)
                Label("♥, плейлисты, радиостанции и история — одни и те же в телефоне, в машине и на компьютере. То, что уже есть здесь, добавится к ним", Type.sub, colors.second)
            }
        }
    }
    val notice = Live.account.problem ?: if (Nav.code != null) "Войдите — и сразу подключим новое устройство" else null
    if (notice != null) item(key = "notice") { Notice(notice) }
    item(key = "ways") {
        BoxWithConstraints(Modifier.padding(horizontal = EDGE)) {
            if (maxWidth > 540.dp) Row(Modifier.height(IntrinsicSize.Max), Arrangement.spacedBy(14.dp)) {
                Block(Modifier.weight(1f).fillMaxHeight()) { ByCode(isWide = true) }
                Block(Modifier.weight(1f).fillMaxHeight()) { ByPassword() }
            } else Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Block { ByPassword() }
                Block { ByCode(isWide = ThisDevice.isCar) }
            }
        }
    }
}

/** Здесь пусто, а песни, может быть, уже есть на другом устройстве */
@Composable
fun SignInHint() {
    if (Live.account.login != null) return
    Column(Modifier.padding(horizontal = EDGE, vertical = 8.dp).clip(RoundedCornerShape(24.dp)).background(colors.card).padding(vertical = 6.dp)) {
        MenuRow("Песни уже есть на другом устройстве?", R.drawable.ic_devices, "Войдите — и они появятся здесь", trailing = { Next() }) { Nav.open(Page.Account) }
    }
}

@Composable
private fun Block(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) =
    Column(modifier.fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(colors.card).padding(16.dp).animateContentSize(), Arrangement.spacedBy(10.dp), content = content)

@Composable
private fun Notice(text: String) = Card(Modifier.padding(bottom = 14.dp), 14.dp) {
    Row(verticalAlignment = Alignment.CenterVertically) { Icon(R.drawable.ic_info, colors.accent); Spacer(Modifier.width(12.dp)); Label(text, Type.sub, modifier = Modifier.weight(1f)) }
}

@Composable
private fun ByPassword() {
    val focus = LocalFocusManager.current
    val isNew = Entrance.way == Entrance.Way.New
    val enter = { focus.clearFocus(); Entrance.enter() }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (way in Entrance.Way.entries) Chip(way.title, Entrance.way == way) { Entrance.way = way; Entrance.problem = null }
    }
    Field(
        Entrance.login, { Entrance.login = it; Entrance.problem = null }, "Логин", Modifier.semantics { contentType = if (isNew) ContentType.NewUsername else ContentType.Username },
        icon = R.drawable.ic_person, action = ImeAction.Next, capitals = KeyboardCapitalization.None, keys = KeyboardType.Email, onDone = { focus.moveFocus(FocusDirection.Down) },
    )
    Field(
        Entrance.password, { Entrance.password = it; Entrance.problem = null }, if (isNew) "Пароль, от 8 символов" else "Пароль",
        Modifier.semantics { contentType = if (isNew) ContentType.NewPassword else ContentType.Password },
        icon = R.drawable.ic_key, isSecret = true, canShow = true, capitals = KeyboardCapitalization.None, keys = KeyboardType.Password, onDone = enter,
    )
    Entrance.problem?.let { Label(it, Type.sub, colors.danger) }
    Capsule(if (isNew) "Создать аккаунт" else "Войти", null, true, Modifier.fillMaxWidth(), Entrance.isReady || Entrance.isBusy, Entrance.isBusy, enter)
    Label(
        if (isNew) "Логин — любое имя, почта или телефон. Запомните пароль: прислать новый некуда, сменить его можно на устройстве, где вы уже вошли"
        else "Забыли пароль? Его можно сменить на любом устройстве, где вы уже вошли", Type.caption, colors.second,
    )
}

/** Вход без клавиатуры: в машине показывают код, а разрешают вход с телефона */
@Composable
private fun ByCode(isWide: Boolean) {
    var isOn by rememberSaveable { mutableStateOf(isWide) }
    if (isOn) { CodeView(); return }
    Label("Уже вошли на другом устройстве?", Type.row)
    Label("Хоть с паролем, хоть через Apple на iPhone. Здесь появится код, а разрешите вход на том устройстве", Type.sub, colors.second)
    Capsule("Войти по коду", R.drawable.ic_qr, modifier = Modifier.fillMaxWidth()) { isOn = true }
}

@Composable
private fun CodeView() {
    var code by remember { mutableStateOf<Account.Code?>(null) }
    var problem by remember { mutableStateOf<String?>(null) }
    var attempt by remember { mutableIntStateOf(0) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(attempt) {
        // Код живёт десять минут, потом появляется новый. Про экран забыли — через полчаса перестаём спрашивать
        repeat(3) {
            code = null
            problem = null
            val answer = Account.askCode()
            problem = answer.problem
            val current = answer.code ?: return@LaunchedEffect
            code = current
            val end = Machine.clock + current.seconds * 1000L
            while (Machine.clock < end) {
                delay(3_000)
                lifecycle.withStarted {}
                when (Account.claim(current)) {
                    Account.Claim.Done -> return@LaunchedEffect
                    Account.Claim.Gone -> break
                    Account.Claim.Waiting -> Unit
                }
            }
        }
        code = null
        problem = "Код устарел"
    }
    val shown = code
    Column(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp), Alignment.CenterHorizontally) {
        Label("Войти с телефона", Type.row)
        if (shown != null) {
            QrView(shown.address, Modifier.size(168.dp))
            Label(shown.shown, Type.hero.copy(letterSpacing = Type.hero.fontSize * 0.06f), lines = 1)
            Label("Наведите на QR-код камеру телефона или наберите код там, где вы уже вошли: Настройки → Аккаунт → Подключить устройство", Type.caption, colors.second, align = TextAlign.Center)
        } else if (problem != null) {
            Label(problem!!, Type.sub, colors.danger, align = TextAlign.Center)
            Capsule("Показать новый код", R.drawable.ic_refresh) { attempt += 1 }
        } else Box(Modifier.size(168.dp), Alignment.Center) { Spinner(size = 28.dp) }
    }
}

/** Всегда тёмный на белом, даже в тёмной теме: светлый на тёмном читает не каждая камера */
@Composable
private fun QrView(text: String, modifier: Modifier) {
    val code = remember(text) { QrCode.encodeText(text, QrCode.Ecc.MEDIUM) }
    Canvas(modifier.clip(RoundedCornerShape(16.dp)).background(Color.White).semantics { contentDescription = "QR-код для входа с телефона" }) {
        // Белое поле вокруг — четыре клетки: без него код не находят
        val cell = size.minDimension / (code.size + 8)
        for (y in 0 until code.size) for (x in 0 until code.size) if (code.getModule(x, y)) drawRect(Color.Black, Offset((x + 4) * cell, (y + 4) * cell), Size(cell + 0.6f, cell + 0.6f))
    }
}

// MARK: Вошли

/** Первая строка настроек: вошли ли и всё ли сохранено */
@Composable
fun AccountRow() = Column(Modifier.padding(horizontal = EDGE).clip(RoundedCornerShape(24.dp)).background(colors.card).padding(vertical = 6.dp)) {
    val login = Live.account.login
    MenuRow(if (login != null) "Аккаунт · ${login.ifEmpty { "Apple" }}" else "Вход", R.drawable.ic_person, if (login != null) accountStatus().second else "Свои песни на всех устройствах", trailing = { Next() }) { Nav.open(Page.Account) }
}

/** Что с общей медиатекой: значок и слова. Видно и в настройках, и на странице аккаунта */
@Composable
fun accountStatus(): Pair<Int, String> {
    val state = Live.account
    val isOnline by Connection.isOnline.collectAsState()
    var now by remember { mutableLongStateOf(Core.now()) }
    LaunchedEffect(state.at) { while (true) { now = Core.now(); delay(20_000) } }
    return when {
        state.isBusy -> R.drawable.ic_refresh to "Синхронизирую…"
        !isOnline -> R.drawable.ic_offline to "Нет интернета: новое отправится, когда он появится"
        state.problem != null -> R.drawable.ic_warning to state.problem!!
        state.at > 0 -> R.drawable.ic_cloud_done to "Всё сохранено · ${ago(state.at, now)}"
        else -> R.drawable.ic_refresh to "Ещё не синхронизировано"
    }
}

/** «5 мин назад», «сегодня в 14:05», «27 дек.» */
fun ago(at: Long, now: Long): String {
    val minutes = (now - at) / 60_000
    val zone = ZoneId.systemDefault()
    val moment = Instant.ofEpochMilli(at).atZone(zone)
    val days = ChronoUnit.DAYS.between(moment.toLocalDate(), Instant.ofEpochMilli(now).atZone(zone).toLocalDate())
    val time = moment.format(DateTimeFormatter.ofPattern("HH:mm"))
    return when {
        minutes < 1 -> "только что"
        minutes < 60 -> "$minutes мин назад"
        days <= 0L -> "сегодня в $time"
        days == 1L -> "вчера в $time"
        else -> moment.format(DateTimeFormatter.ofPattern("d MMM", RUSSIAN))
    }
}

@DrawableRes
fun deviceIcon(kind: String): Int = when (kind) { "car" -> R.drawable.ic_car; "tablet", "ipad" -> R.drawable.ic_tablet; "computer" -> R.drawable.ic_computer; else -> R.drawable.ic_phone }

@Composable
private fun MyAccountPage() {
    val state = Live.account
    // Список устройств и время — свежие
    LaunchedEffect(Unit) { Account.syncSoon() }
    Frame("Аккаунт") {
        item(key = "me") { Summary(state) }
        item(key = "devices") {
            Group("Устройства") {
                for (device in state.devices) MenuRow(
                    device.name, deviceIcon(device.kind), if (device.isThis) "Это устройство" else "Заходило: ${ago(device.seen, Core.now())}",
                    trailing = { Icon(R.drawable.ic_more, colors.third, 20.dp) },
                ) { openDevice(device) }
                Capsule("Подключить устройство", R.drawable.ic_add, true, Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 8.dp)) { Nav.open(Page.Connect) }
            }
        }
        elsewhere()
        item(key = "account") {
            Group("Пароль и выход", "Общие ♥, плейлисты, радиостанции, «Не нравится», подписки, альбомы, история, память ассистента и фильтры песен. Ключи ИИ и сами файлы остаются на своём устройстве") {
                if (state.login == "") MenuRow("Задать логин и пароль", R.drawable.ic_key, "Чтобы войти и там, где iPhone нет под рукой") { setLogin() }
                else MenuRow("Сменить пароль", R.drawable.ic_key) { changePassword() }
                MenuRow("Выйти", R.drawable.ic_logout) { askToSignOut() }
                MenuRow("Удалить аккаунт", R.drawable.ic_trash, color = colors.danger) { askToDelete() }
            }
        }
    }
}

@Composable
private fun Summary(state: Account.State) = Card {
    val (icon, status) = accountStatus()
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(52.dp).background(colors.accent.copy(alpha = 0.14f), CircleShape), Alignment.Center) { Icon(R.drawable.ic_person, colors.accent, 28.dp) }
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f), Arrangement.spacedBy(2.dp)) {
            Label(state.login?.ifEmpty { "Вход с Apple" } ?: "", Type.headline, lines = 1)
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (state.isBusy) Spinner(size = 14.dp) else Icon(icon, if (state.problem != null) colors.danger else colors.second, 16.dp)
                Spacer(Modifier.width(6.dp))
                Label(status, Type.sub, colors.second)
            }
        }
    }
    Spacer(Modifier.height(12.dp))
    // Число не отрывается от слова при переносе строки
    val counts = listOfNotNull(
        "♥ " + songsCount(Live.favorites.size), plural(Live.playlists.size, "плейлист", "плейлиста", "плейлистов"),
        Live.stations.size.takeIf { it > 0 }?.let { plural(it, "радиостанция", "радиостанции", "радиостанций") },
    ).joinToString(", ") { it.replace(' ', '\u00A0') }
    Label("На всех устройствах: $counts", Type.sub, colors.second)
    Spacer(Modifier.height(12.dp))
    Capsule("Синхронизировать сейчас", R.drawable.ic_refresh, modifier = Modifier.fillMaxWidth(), isBusy = state.isBusy) { Account.syncSoon() }
}

/** Скачанное на других устройствах: здесь эти песни играют из интернета */
fun LazyListScope.elsewhere() {
    if (Live.account.elsewhere.isEmpty()) return
    item(key = "elsewhere") {
        Group("Скачано на других устройствах") {
            for (other in Live.account.elsewhere) MenuRow(
                other.device.name, deviceIcon(other.device.kind), songsCount(other.songs.size), trailing = { Next() },
            ) { Nav.open(Page.Elsewhere(other.device.id)) }
        }
    }
}

@Composable
fun ElsewherePage(id: String) {
    val other = Live.account.elsewhere.firstOrNull { it.device.id == id }
    val songs = other?.songs.orEmpty()
    val title = other?.device?.name ?: "Другое устройство"
    Frame(title) {
        if (songs.isEmpty()) { item { Empty(R.drawable.ic_devices, "Здесь пусто", "На этом устройстве сейчас ничего не скачано") }; return@Frame }
        item(key = "buttons") { PlayButtons(songs, "elsewhere:$id", title, Modifier.padding(top = 6.dp, bottom = 10.dp)) }
        item(key = "download") { DownloadBar(songs) }
        item(key = "about") { Hint("Эти песни скачаны на «$title». Здесь они играют из интернета — скачайте, чтобы слушать без него") }
        songs(songs, "elsewhere:$id", title)
    }
}

/** Просьба к серверу. Не вышло — говорим почему */
private fun ask(done: String?, work: suspend () -> String?) {
    Playback.scope.launch {
        val problem = work()
        if (problem != null) Messages.show(problem, R.drawable.ic_warning) else if (done != null) Messages.show(done)
    }
}

private fun openDevice(device: SharedDevice) {
    val rename = Sheet.Row("Переименовать", R.drawable.ic_edit) { Nav.sheet = Sheet.Name("Название устройства", device.name, "Сохранить") { name -> ask(null) { Account.rename(device, name) } } }
    val remove = Sheet.Row("Отключить от аккаунта", R.drawable.ic_logout, isDanger = true) {
        Nav.sheet = Sheet.Ask("Отключить «${device.name}»?", "Общие песни перестанут туда приходить. То, что там уже есть, останется.", "Отключить") { ask("«${device.name}» отключено") { Account.remove(device) } }
    }
    Nav.sheet = Sheet.Menu(device.name, if (device.isThis) listOf(rename) else listOf(rename, remove))
}

private fun changePassword() {
    Nav.sheet = Sheet.Name("Новый пароль", "", "Сменить", "От 8 символов", isSecret = true) { password -> ask("Пароль изменён. На других устройствах входить заново не нужно") { Account.changePassword(password) } }
}

private fun setLogin() {
    Nav.sheet = Sheet.Name("Логин", "", "Дальше", "Любое имя, почта или телефон") { login ->
        Nav.sheet = Sheet.Name("Пароль для «$login»", "", "Сохранить", "От 8 символов", isSecret = true) { password -> ask("Теперь можно входить и с логином") { Account.setLogin(login, password) } }
    }
}

private fun askToSignOut() {
    Nav.sheet = Sheet.Menu("Выйти из аккаунта? На других устройствах всё останется", listOf(
        Sheet.Row("Выйти, а песни оставить здесь", R.drawable.ic_logout) { ask("Вы вышли") { Account.signOut(keeps = true) } },
        Sheet.Row("Выйти и убрать песни с этого устройства", R.drawable.ic_trash, isDanger = true) {
            ask("Вы вышли, песен здесь больше нет") {
                Account.signOut(keeps = false).also { problem -> if (problem == null) Downloads.delete(Downloads.done.value.map { it.song }) }
            }
        },
    ))
}

private fun askToDelete() {
    Nav.sheet = Sheet.Ask("Удалить аккаунт?", "Аккаунт и общая медиатека исчезнут с сервера, вернуть их нельзя. На самих устройствах песни останутся.", "Удалить") { ask("Аккаунт удалён") { Account.delete(keeps = true) } }
}

// MARK: Подключить устройство

@Composable
fun ConnectPage() {
    var digits by rememberSaveable { mutableStateOf("") }
    var device by remember { mutableStateOf<SharedDevice?>(null) }
    var problem by remember { mutableStateOf<String?>(null) }
    var isBusy by remember { mutableStateOf(false) }
    var isDone by rememberSaveable { mutableStateOf(false) }
    val focus = LocalFocusManager.current
    LaunchedEffect(Nav.code) { Nav.code?.let { digits = it; isDone = false; Nav.code = null } }
    LaunchedEffect(digits) {
        device = null
        problem = null
        if (digits.length != 8 || isDone) return@LaunchedEffect
        focus.clearFocus()
        isBusy = true
        val (found, trouble) = Account.look(digits)
        device = found
        problem = trouble
        isBusy = false
    }
    Frame("Подключить устройство") {
        if (Live.account.login == null) { item { Empty(R.drawable.ic_devices, "Сначала войдите в аккаунт", button = "Войти", onClick = { Nav.open(Page.Account) }) }; return@Frame }
        if (isDone) { item { Empty(R.drawable.ic_check_circle, "Готово", "Новое устройство войдёт само через несколько секунд, и на нём появятся ваши песни", "Хорошо", onClick = Nav::back) }; return@Frame }
        item(key = "code") {
            Card(Modifier.padding(top = 4.dp)) {
                Label("Код с экрана нового устройства", Type.row)
                Spacer(Modifier.height(10.dp))
                Field(digits, { digits = it.filter(Char::isDigit).take(8) }, "8 цифр", icon = R.drawable.ic_qr, keys = KeyboardType.Number)
                if (isBusy) { Spacer(Modifier.height(12.dp)); Spinner() }
                problem?.let { Spacer(Modifier.height(10.dp)); Label(it, Type.sub, colors.danger) }
            }
        }
        val found = device
        if (found == null) item(key = "how") {
            Hint(Words.HOW_TO_CONNECT)
        } else item(key = "found") {
            Card(Modifier.padding(top = 14.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(48.dp).background(colors.accent.copy(alpha = 0.14f), CircleShape), Alignment.Center) { Icon(deviceIcon(found.kind), colors.accent, 26.dp) }
                    Spacer(Modifier.width(14.dp))
                    Label("Подключить «${found.name}»?", Type.headline, modifier = Modifier.weight(1f))
                }
                Spacer(Modifier.height(10.dp))
                Label("Устройство увидит все ваши песни и сможет их менять. Подключайте только своё: если код прислал кто-то другой, нажмите «Отмена»", Type.sub, colors.second)
                Spacer(Modifier.height(14.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Capsule("Отмена", modifier = Modifier.weight(1f)) { Nav.back() }
                    Capsule("Подключить", isMain = true, modifier = Modifier.weight(1f), isBusy = isBusy) {
                        isBusy = true
                        Playback.scope.launch {
                            problem = Account.confirm(digits)
                            isBusy = false
                            if (problem == null) { isDone = true; Account.syncSoon(8_000) } else device = null
                        }
                    }
                }
            }
        }
    }
}
