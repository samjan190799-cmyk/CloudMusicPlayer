package com.samvel.cloudmusicplayer.ui

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.phone.Connection
import com.samvel.cloudmusicplayer.phone.Message
import com.samvel.cloudmusicplayer.phone.Messages
import com.samvel.cloudmusicplayer.player.Playback
import kotlinx.coroutines.delay

/** Где мы: вкладка, страница и её глубина */
private data class Place(val tab: Tab, val page: Page?, val depth: Int) { val key = "$tab $depth ${page ?: ""}" }

@Composable
fun Root() = CloudTheme {
    val saved = rememberSaveableStateHolder()
    val density = LocalDensity.current
    var bars by remember { mutableIntStateOf(0) }
    val isTyping = WindowInsets.ime.getBottom(density) > WindowInsets.navigationBars.getBottom(density)
    val navigation = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding()
    val clock = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()
    // Плеер закрывает экран целиком: то, что под ним, не должны находить ни TalkBack, ни другие помощники
    val under = if (Nav.isPlayerOpen) Modifier.clearAndSetSemantics {} else Modifier
    BackHandler(Nav.canGoBack) { Nav.back() }
    SystemBars()
    AskNotifications()
    Box(Modifier.fillMaxSize().background(colors.background)) {
        CompositionLocalProvider(LocalBottomSpace provides (if (isTyping) 0.dp else with(density) { bars.toDp() }) + navigation + 14.dp) {
            val place = Place(Nav.tab, Nav.pages.lastOrNull(), Nav.pages.size)
            AnimatedContent(place, under, contentKey = { it.key }, label = "place", transitionSpec = {
                when {
                    initialState.tab != targetState.tab -> fadeIn(tween(180)) togetherWith fadeOut(tween(110))
                    targetState.depth > initialState.depth -> (slideInHorizontally(tween(260)) { it / 5 } + fadeIn(tween(220))) togetherWith fadeOut(tween(160))
                    else -> fadeIn(tween(200)) togetherWith (slideOutHorizontally(tween(220)) { it / 5 } + fadeOut(tween(160)))
                }
            }) { shown ->
                saved.SaveableStateProvider(shown.key) {
                    Box(Modifier.fillMaxSize().background(colors.background), Alignment.TopCenter) {
                        Box(Modifier.widthIn(max = 720.dp).fillMaxSize()) {
                            if (shown.page != null) PageView(shown.page) else when (shown.tab) {
                                Tab.Home -> HomeScreen()
                                Tab.Search -> SearchScreen()
                                Tab.Assistant -> AssistantScreen()
                                Tab.Library -> LibraryScreen()
                                Tab.Settings -> SettingsScreen()
                            }
                        }
                    }
                }
                // Закрытая страница в следующий раз откроется с начала
                androidx.compose.runtime.DisposableEffect(shown.key) { onDispose { if (shown.page != null && shown !in placesNow()) saved.removeState(shown.key) } }
            }
        }
        // Под часами и батареей список растворяется, а не проступает сквозь них. Под панелью вкладок — тоже
        Box(Modifier.align(Alignment.TopCenter).fillMaxWidth().height(clock + 8.dp).background(Brush.verticalGradient(0.7f to colors.background, 1f to colors.background.copy(alpha = 0f))))
        if (!isTyping) Box(Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(navigation + 70.dp).background(Brush.verticalGradient(0f to colors.background.copy(alpha = 0f), 0.55f to colors.background)))
        Column(Modifier.align(Alignment.BottomCenter).then(under).imePadding().navigationBarsPadding(), horizontalAlignment = Alignment.CenterHorizontally) {
            if (!Nav.isPlayerOpen) Toast()
            if (!isTyping) BoxWithConstraints(Modifier.onSizeChanged { bars = it.height }.padding(horizontal = 12.dp)) {
                if (maxWidth > 700.dp) Row(Modifier.widthIn(max = 980.dp).padding(bottom = 8.dp), Arrangement.spacedBy(10.dp), Alignment.CenterVertically) { Column(Modifier.weight(1f)) { Offline(); Problem(); MiniPlayer() }; TabBar(Modifier.width(400.dp)) }
                else Column(Modifier.widthIn(max = 560.dp).padding(bottom = 6.dp), Arrangement.spacedBy(8.dp)) { Offline(); Problem(); MiniPlayer(); TabBar(Modifier.fillMaxWidth()) }
            }
        }
        AnimatedVisibility(Nav.isPlayerOpen && Live.playing.song != null, enter = slideInVertically(tween(320)) { it }, exit = slideOutVertically(tween(280)) { it }) { PlayerScreen() }
        if (Nav.isPlayerOpen) Column(Modifier.align(Alignment.TopCenter).padding(top = 100.dp), horizontalAlignment = Alignment.CenterHorizontally) { Toast(); Box(Modifier.padding(horizontal = 16.dp)) { Problem() } }
        SheetHost()
    }
}

private fun placesNow(): List<Place> = Nav.pages.mapIndexed { index, page -> Place(Nav.tab, page, index + 1) }

/** Значки часов и батареи: тёмные на светлом фоне, белые поверх плеера */
@Composable
private fun SystemBars() {
    val view = LocalView.current
    val isLight = !colors.isNight && !Nav.isPlayerOpen
    LaunchedEffect(isLight) {
        val window = (view.context as? Activity)?.window ?: return@LaunchedEffect
        WindowCompat.getInsetsController(window, view).run { isAppearanceLightStatusBars = isLight; isAppearanceLightNavigationBars = isLight }
    }
}

/** Ход скачивания виден в шторке, только если уведомления разрешены: спрашиваем один раз, при первом скачивании */
@Composable
private fun AskNotifications() {
    if (Build.VERSION.SDK_INT < 33) return
    val context = LocalView.current.context
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {}
    LaunchedEffect(Live.downloading.isNotEmpty()) {
        if (Live.downloading.isEmpty() || Core.prefs.bool("askedNotifications", false)) return@LaunchedEffect
        Core.prefs.put("askedNotifications", "true")
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) ask.launch(Manifest.permission.POST_NOTIFICATIONS)
    }
}

// MARK: Внизу экрана

@Composable
private fun TabBar(modifier: Modifier) = Row(
    modifier.height(64.dp).lifted(18.dp, CircleShape, colors.shadow).clip(CircleShape).background(colors.raised).padding(6.dp), verticalAlignment = Alignment.CenterVertically,
) {
    for (tab in Tab.entries) {
        val isSelected = Nav.tab == tab
        val width by animateFloatAsState(if (isSelected) 2.5f else 1f, tween(240), label = "tab")
        Row(
            Modifier.weight(width).fillMaxHeight().press(CircleShape, 0.94f) { Nav.select(tab) }.background(if (isSelected) colors.selected else Color.Transparent)
                .semantics { role = Role.Tab; selected = isSelected; contentDescription = tab.title },
            Arrangement.Center, Alignment.CenterVertically,
        ) {
            Icon(tab.icon, if (isSelected) Color.White else colors.second, 23.dp)
            if (isSelected) { Spacer(Modifier.width(7.dp)); Label(tab.title, Type.chip, Color.White, lines = 1) }
        }
    }
}

@Composable
private fun Toast() {
    val message by Messages.current.collectAsState()
    AnimatedContent(message, transitionSpec = { (fadeIn() + slideInVertically { it / 2 }) togetherWith fadeOut(tween(120)) }, label = "toast") { shown -> if (shown != null) ToastRow(shown) }
}

@Composable
private fun ToastRow(message: Message) = Row(
    Modifier.padding(horizontal = 16.dp, vertical = 10.dp).widthIn(max = 520.dp).lifted(18.dp, RoundedCornerShape(22.dp), colors.shadow).clip(RoundedCornerShape(22.dp))
        .background(if (colors.isNight) Color(0xFF34343C) else Color(0xFF1E1E24)).padding(start = 16.dp, end = 8.dp, top = 6.dp, bottom = 6.dp),
    verticalAlignment = Alignment.CenterVertically,
) {
    Icon(message.icon, Color.White, 20.dp)
    Label(message.text, Type.sub, Color.White, Modifier.weight(1f, fill = false).padding(horizontal = 12.dp, vertical = 9.dp))
    if (message.button != null) Label(message.button, Type.button, Color(0xFFFFB6C1), Modifier.press(CircleShape) { message.action(); Messages.hide(message) }.padding(horizontal = 12.dp, vertical = 9.dp))
}

/** Песня не играет: что случилось и что можно сделать */
@Composable
private fun Problem() {
    val problem = Live.playing.problem ?: return
    Row(Modifier.fillMaxWidth().animateContentSize().lifted(10.dp, RoundedCornerShape(20.dp), colors.shadow).clip(RoundedCornerShape(20.dp)).background(colors.raised).padding(start = 14.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(R.drawable.ic_warning, colors.danger, 20.dp)
        Column(Modifier.weight(1f).padding(start = 10.dp, end = 6.dp, top = 10.dp, bottom = 6.dp)) {
            Label(problem, Type.sub)
            Label("Проверить звук", Type.chip, colors.accent, Modifier.press(CircleShape) { Nav.open(Page.SoundCheck) }.padding(vertical = 5.dp))
        }
        RoundButton(R.drawable.ic_refresh, "Повторить", color = colors.accent) { Playback.closeProblem(); Playback.toggle() }
        RoundButton(R.drawable.ic_close, "Закрыть", color = colors.third) { Playback.closeProblem() }
    }
}

@Composable
private fun Offline() {
    val context = LocalContext.current
    val isOnline by Connection.isOnline.collectAsState()
    // Магнитола без батарейки начинает каждый день в 2018 году, пока не поймает время из сети или со спутников
    var isClockWrong by remember(isOnline) { mutableStateOf(Core.isClockWrong) }
    LaunchedEffect(isOnline) { while (isClockWrong) { delay(3_000); isClockWrong = Core.isClockWrong } }
    AnimatedVisibility(!isOnline || isClockWrong, enter = fadeIn() + expandVertically(), exit = fadeOut() + shrinkVertically()) {
        Row(
            Modifier.fillMaxWidth().lifted(8.dp, CircleShape, colors.shadow).press(CircleShape) {
                if (isClockWrong) runCatching { context.startActivity(Intent(Settings.ACTION_DATE_SETTINGS)) } else Nav.open(Page.Downloaded)
            }.background(colors.raised).padding(horizontal = 14.dp, vertical = 9.dp),
            Arrangement.Center, Alignment.CenterVertically,
        ) {
            Icon(if (isClockWrong) R.drawable.ic_warning else R.drawable.ic_offline, colors.second, 16.dp)
            Label(if (isClockWrong) "Сбились дата и время — сайты не откроются" else "Нет интернета — играет скачанное", Type.caption, colors.second, Modifier.padding(start = 8.dp), 1)
        }
    }
}
