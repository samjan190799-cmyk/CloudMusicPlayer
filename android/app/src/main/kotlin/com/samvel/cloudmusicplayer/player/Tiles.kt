package com.samvel.cloudmusicplayer.player

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import com.samvel.cloudmusicplayer.MainActivity
import com.samvel.cloudmusicplayer.core.Core
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.core.Wave

/** Кнопки в шторке рядом с Wi-Fi и фонариком */
abstract class MusicTile : TileService() {
    abstract val isOn: Boolean
    abstract fun press()

    override fun onStartListening() = refresh()

    override fun onClick() {
        press()
        refresh()
    }

    private fun refresh() {
        qsTile?.apply { state = if (isOn) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE; updateTile() }
    }

    protected fun start(command: String, link: String) {
        if (isOn) { Playback.pause(); return }
        try {
            PlaybackService.start(this, command)
        } catch (e: Exception) {
            // Некоторые телефоны не дают плитке включить музыку — тогда это сделает само приложение
            Core.log("Плитка: ${e.message}")
            open(link)
        }
    }

    @SuppressLint("StartActivityAndCollapseDeprecated")
    private fun open(link: String) {
        val intent = MainActivity.open(this, link)
        if (Build.VERSION.SDK_INT >= 34) startActivityAndCollapse(PendingIntent.getActivity(this, 0, intent, PendingIntent.FLAG_IMMUTABLE))
        else @Suppress("DEPRECATION") startActivityAndCollapse(intent)
    }
}

class WaveTile : MusicTile() {
    override val isOn: Boolean get() = Playback.state.value.let { it.context == Wave.CONTEXT && it.isPlaying }
    override fun press() = start(PlaybackService.WAVE, "wave")
}

class FavoritesTile : MusicTile() {
    override val isOn: Boolean get() = Playback.state.value.let { it.context == "favorites" && it.isPlaying }
    override fun press() = start(PlaybackService.FAVORITES, "favorites")
}

class LikeTile : MusicTile() {
    override val isOn: Boolean get() = Playback.state.value.song?.let(Library::isFavorite) == true
    override fun press() = Actions.toggleFavorite()
}
