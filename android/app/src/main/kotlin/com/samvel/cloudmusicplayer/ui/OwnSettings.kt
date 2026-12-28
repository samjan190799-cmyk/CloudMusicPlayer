package com.samvel.cloudmusicplayer.ui

import android.app.StatusBarManager
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon as TileIcon
import android.os.Build
import android.os.PowerManager
import androidx.annotation.DrawableRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.phone.Messages
import com.samvel.cloudmusicplayer.player.FavoritesTile
import com.samvel.cloudmusicplayer.player.LikeTile
import com.samvel.cloudmusicplayer.player.PlayerWidget
import com.samvel.cloudmusicplayer.player.WaveTile

// Настройки, которые бывают только у Android: виджет, плитки, работа в фоне

@Composable
fun QuickAccess() = Group("Быстрый доступ") {
    MenuRow("Виджет и кнопки в шторке", R.drawable.ic_bolt, "Музыка с главного экрана, не открывая приложение", trailing = { Next() }) { Nav.open(Page.Shortcuts) }
}

/** Некоторые телефоны усыпляют всё, что не на экране, и музыка замолкает. Разрешить работу в фоне может только человек */
@Composable
fun BackgroundRow() {
    val context = LocalContext.current
    if (remember { context.getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(context.packageName) }) return
    MenuRow("Музыка замолкает в фоне?", R.drawable.ic_moon, "Откройте «Батарея» и выберите «Без ограничений»", trailing = { Next() }) {
        runCatching { context.startActivity(Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS, "package:${context.packageName}".toUri())) }
            .onFailure { Messages.show("Откройте настройки телефона → Приложения → CloudPlayer", R.drawable.ic_info) }
    }
}

// MARK: Виджет и плитки

@Composable
fun ShortcutsPage() {
    val context = LocalContext.current
    val widgets = remember { AppWidgetManager.getInstance(context) }
    Frame("Виджет и быстрые кнопки") {
        item {
            Group("Виджет на главном экране") {
                Column(Modifier.padding(horizontal = EDGE - 4.dp, vertical = 8.dp), Arrangement.spacedBy(10.dp)) {
                    Label("Обложка, песня и кнопки: ♥, 👎, пауза, следующая и «Моя волна». Размер меняется: зажмите виджет и потяните за край.", Type.body, colors.second)
                    if (widgets.isRequestPinAppWidgetSupported) Capsule("Добавить виджет", R.drawable.ic_add, true, Modifier.fillMaxWidth()) { widgets.requestPinAppWidget(ComponentName(context, PlayerWidget::class.java), null, null) }
                    else Label("Зажмите пустое место на главном экране, выберите «Виджеты» и найдите CloudPlayer.", Type.sub, colors.second)
                }
            }
        }
        item {
            Group("Плитки в шторке", if (Build.VERSION.SDK_INT < 33) "Потяните шторку вниз дважды, нажмите карандаш и перетащите плитки CloudPlayer к остальным." else null) {
                Tile(context, "Моя волна", "Включает музыку по вашему вкусу", R.drawable.ic_wave, WaveTile::class.java)
                Tile(context, "Избранное", "Включает песни с ♥ вперемешку", R.drawable.ic_heart_fill, FavoritesTile::class.java)
                Tile(context, "Поставить ♥", "Песне, которая сейчас играет", R.drawable.ic_heart, LikeTile::class.java)
            }
        }
        item { Group("Ещё быстрее") { MenuRow("Зажмите значок приложения", R.drawable.ic_bolt, "Волна, избранное, поиск и ассистент — одним касанием"); MenuRow("«Поделиться» в YouTube и Shazam", R.drawable.ic_share, "Выберите CloudPlayer — откроется именно эта песня") } }
    }
}

@Composable
private fun Tile(context: Context, title: String, about: String, @DrawableRes icon: Int, service: Class<*>) = MenuRow(title, icon, about, trailing = { if (Build.VERSION.SDK_INT >= 33) Icon(R.drawable.ic_add, colors.accent) }, onClick = if (Build.VERSION.SDK_INT < 33) null else ({
    context.getSystemService(StatusBarManager::class.java).requestAddTileService(ComponentName(context, service), title, TileIcon.createWithResource(context, icon), context.mainExecutor) { answer ->
        if (answer == StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED) Messages.show("Эта плитка уже в шторке", icon)
        else if (answer == StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ADDED) Messages.show("Плитка добавлена", icon)
    }
}))
