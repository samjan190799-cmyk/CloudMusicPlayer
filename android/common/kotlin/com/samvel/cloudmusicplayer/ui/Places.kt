package com.samvel.cloudmusicplayer.ui

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.phone.Connection
import com.samvel.cloudmusicplayer.phone.Machine
import com.samvel.cloudmusicplayer.phone.Message
import com.samvel.cloudmusicplayer.phone.Messages
import com.samvel.cloudmusicplayer.player.Playback
import kotlinx.coroutines.delay

/** Где мы: вкладка, страница и её глубина */
private data class Place(val tab: Tab, val page: Page?, val depth: Int) {
    val key = "$tab $depth ${page ?: ""}"

    /** Обложкам и спискам песен широкая страница к лицу, а настройкам и разговору — нет: название и переключатель разъехались бы по краям */
    val width get() = when (page) {
        null -> if (tab == Tab.Settings || tab == Tab.Assistant) minOf(PAGE, 720.dp) else PAGE
        Page.Memory, Page.Equalizer, Page.Region, Page.Journal, Page.SoundCheck, Page.Shortcuts, Page.Licenses, Page.Account, Page.Connect -> minOf(PAGE, 720.dp)
        else -> PAGE
    }
}

private fun placesNow(): List<Place> = Nav.pages.mapIndexed { index, page -> Place(Nav.tab, page, index + 1) }

/** Открытая вкладка или страница. Каждая помнит, где её оставили */
@Composable
fun Places(modifier: Modifier = Modifier) {
    val saved = rememberSaveableStateHolder()
    val place = Place(Nav.tab, Nav.pages.lastOrNull(), Nav.pages.size)
    AnimatedContent(place, modifier, contentKey = { it.key }, label = "place", transitionSpec = {
        when {
            initialState.tab != targetState.tab || initialState.depth == targetState.depth -> fadeIn(tween(180)) togetherWith fadeOut(tween(110))
            targetState.depth > initialState.depth -> (slideInHorizontally(tween(260)) { it / 5 } + fadeIn(tween(220))) togetherWith fadeOut(tween(160))
            else -> fadeIn(tween(200)) togetherWith (slideOutHorizontally(tween(220)) { it / 5 } + fadeOut(tween(160)))
        }
    }) { shown ->
        saved.SaveableStateProvider(shown.key) {
            Box(Modifier.fillMaxSize().background(colors.background), Alignment.TopCenter) {
                Box(Modifier.widthIn(max = shown.width).fillMaxSize()) {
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
        DisposableEffect(shown.key) { onDispose { if (shown.page != null && shown !in placesNow()) saved.removeState(shown.key) } }
    }
}

// MARK: Сообщения

@Composable
fun Toast() {
    val message by Messages.current.collectAsState()
    // У ассистента внизу поле ввода: сообщение его не закрывает
    val isOverField = Nav.tab == Tab.Assistant && Nav.pages.isEmpty() && !Nav.isPlayerOpen
    AnimatedContent(message, Modifier.padding(bottom = if (isOverField) 56.dp else 0.dp), transitionSpec = { (fadeIn() + slideInVertically { it / 2 }) togetherWith fadeOut(tween(120)) }, label = "toast") { shown -> if (shown != null) ToastRow(shown) }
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
fun Problem() {
    val problem = Live.playing.problem ?: return
    Row(Modifier.fillMaxWidth().lifted(10.dp, RoundedCornerShape(20.dp), colors.shadow).clip(RoundedCornerShape(20.dp)).background(colors.raised).animateContentSize().padding(start = 14.dp), verticalAlignment = Alignment.CenterVertically) {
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
fun Offline() {
    val isOnline by Connection.isOnline.collectAsState()
    // Магнитола без батарейки начинает каждый день в 2018 году, пока не поймает время из сети или со спутников
    var isClockWrong by remember(isOnline) { mutableStateOf(Core.isClockWrong) }
    LaunchedEffect(isOnline) { while (isClockWrong) { delay(3_000); isClockWrong = Core.isClockWrong } }
    AnimatedVisibility(!isOnline || isClockWrong, enter = fadeIn() + expandVertically(), exit = fadeOut() + shrinkVertically()) {
        Row(
            Modifier.fillMaxWidth().lifted(8.dp, CircleShape, colors.shadow).press(CircleShape) {
                if (isClockWrong) Machine.openClock() else Nav.open(Page.Downloaded)
            }.background(colors.raised).padding(horizontal = 14.dp, vertical = 9.dp),
            Arrangement.Center, Alignment.CenterVertically,
        ) {
            Icon(if (isClockWrong) R.drawable.ic_warning else R.drawable.ic_offline, colors.second, 16.dp)
            Label(if (isClockWrong) "Сбились дата и время — сайты не откроются" else "Нет интернета — играет скачанное", Type.caption, colors.second, Modifier.padding(start = 8.dp), 1)
        }
    }
}
