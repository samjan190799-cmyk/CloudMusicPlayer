package com.samvel.cloudmusicplayer.player

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.res.Configuration
import android.graphics.Bitmap
import android.os.Build
import android.os.Bundle
import android.util.SizeF
import android.view.View
import android.widget.RemoteViews
import androidx.annotation.RequiresApi
import com.samvel.cloudmusicplayer.MainActivity
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.app
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.phone.CoverArt
import com.samvel.cloudmusicplayer.phone.drawnCover
import com.samvel.cloudmusicplayer.ui.Accent
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Плеер на главном экране телефона: обложка, ♥ и 👎, пауза и следующая песня. Музыка включается, не открывая приложение */
class PlayerWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = refresh()
    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) = refresh()

    companion object {
        private var job: Job? = null
        private var cover: Pair<String, Bitmap>? = null

        fun refresh() {
            val manager = AppWidgetManager.getInstance(app) ?: return
            val ids = manager.getAppWidgetIds(ComponentName(app, PlayerWidget::class.java))
            if (ids.isEmpty()) return
            job?.cancel()
            job = Playback.scope.launch {
                delay(50)
                val song = Playback.state.value.song
                val key = song?.let { "${it.id} ${it.cover}" }
                // Название и кнопки меняются сразу, обложка догоняет
                if (cover?.first != key) cover = null
                for (id in ids) manager.updateAppWidget(id, views(manager, id))
                if (song == null || cover != null) return@launch
                val picture = withContext(Dispatchers.IO) { CoverArt.rounded(CoverArt.load(song.cover, 300) ?: song.drawnCover.bitmap(300), 0.13f) }
                cover = Pair(key!!, picture)
                for (id in ids) manager.updateAppWidget(id, views(manager, id))
            }
        }

        /** Вид виджета: с какого размера он помещается целиком и чего в нём не видно, потому что места мало */
        private class Look(val width: Int, val height: Int, val layout: Int, vararg val hidden: Int)

        private val looks = listOf(
            Look(110, 30, R.layout.widget_strip, R.id.text, R.id.dislike, R.id.next, R.id.like), Look(150, 30, R.layout.widget_strip, R.id.text, R.id.dislike, R.id.like),
            Look(250, 30, R.layout.widget_strip, R.id.artist, R.id.dislike), Look(320, 30, R.layout.widget_strip, R.id.artist),
            Look(250, 52, R.layout.widget_strip, R.id.dislike), Look(320, 52, R.layout.widget_strip),
            Look(110, 124, R.layout.widget_small, R.id.artist), Look(150, 124, R.layout.widget_small, R.id.artist),
            Look(110, 156, R.layout.widget_small), Look(150, 156, R.layout.widget_small),
            Look(250, 104, R.layout.widget_card, R.id.tiles), Look(320, 104, R.layout.widget_card_wide, R.id.tiles),
            Look(250, 180, R.layout.widget_card), Look(320, 180, R.layout.widget_card_wide),
        )

        /** С Android 12 вид под размер выбирает сама система, и виджет меняется прямо под пальцем. Раньше выбираем мы: по размерам, которые сообщил экран телефона */
        private fun views(manager: AppWidgetManager, id: Int): RemoteViews {
            if (Build.VERSION.SDK_INT >= 31) return all()
            val options = manager.getAppWidgetOptions(id)
            return views(options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH), options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT))
        }

        @RequiresApi(31)
        internal fun all() = RemoteViews(looks.associate { SizeF(it.width.toFloat(), it.height.toFloat()) to fill(it) })

        /** Самый большой вид из тех, что помещаются. Размер неизвестен — обычная карточка */
        internal fun views(width: Int, height: Int): RemoteViews = fill(
            if (width <= 0 || height <= 0) looks.first { it.layout == R.layout.widget_card }
            else looks.filter { it.width <= width && it.height <= height }.maxWithOrNull(compareBy({ it.width }, { it.height })) ?: looks.first(),
        )

        private fun fill(look: Look): RemoteViews = RemoteViews(app.packageName, look.layout).apply {
            val state = Playback.state.value
            val song = state.song
            val isLoading = state.isLoading || Playback.loading.value != null
            val isNight = app.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
            val isFavorite = song != null && Library.isFavorite(song)
            setTextViewText(R.id.title, state.air ?: song?.title ?: app.getString(R.string.app_name))
            setTextViewText(R.id.artist, if (state.air != null) song?.title else song?.artist ?: app.getString(R.string.widget_empty))
            cover.let { if (it != null) setImageViewBitmap(R.id.cover, it.second) else setImageViewResource(R.id.cover, if (song == null) R.drawable.logo else R.drawable.widget_blank) }
            setViewVisibility(R.id.bars, if (state.isPlaying && !isLoading) View.VISIBLE else View.GONE)
            setImageViewResource(R.id.toggle_icon, if (state.isPlaying) R.drawable.ic_pause else R.drawable.ic_play)
            setContentDescription(R.id.toggle, app.getString(if (state.isPlaying) R.string.pause else R.string.play))
            setViewVisibility(R.id.toggle_icon, if (isLoading) View.INVISIBLE else View.VISIBLE)
            setViewVisibility(R.id.loading, if (isLoading) View.VISIBLE else View.GONE)
            color(R.id.circle, Accent.current.day, Accent.current.night, isNight)
            setImageViewResource(R.id.like, if (isFavorite) R.drawable.ic_heart_fill else R.drawable.ic_heart)
            setContentDescription(R.id.like, app.getString(if (isFavorite) R.string.remove_favorite else R.string.add_favorite))
            if (isFavorite) color(R.id.like, Accent.current.day, Accent.current.night, isNight)
            else if (Build.VERSION.SDK_INT >= 31) setColor(R.id.like, "setColorFilter", R.color.widget_text) else setInt(R.id.like, "setColorFilter", app.getColor(R.color.widget_text))
            // Пока ничего не играло, ставить ♥ и 👎 нечему, а станции — только ♥
            val extra = if (song == null) listOf(R.id.like, R.id.dislike, R.id.next) else if (state.isLive) listOf(R.id.dislike) else emptyList()
            for (part in listOf(R.id.text, R.id.artist, R.id.tiles, R.id.like, R.id.dislike, R.id.next)) setViewVisibility(part, if (part in look.hidden || part in extra) View.GONE else View.VISIBLE)
            setOnClickPendingIntent(R.id.root, PendingIntent.getActivity(app, 0, MainActivity.openPlayer(app), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT))
            setOnClickPendingIntent(R.id.toggle, if (state.isPlaying) quick(QuickReceiver.PAUSE) else music(PlaybackService.PLAY))
            setOnClickPendingIntent(R.id.next, music(PlaybackService.NEXT))
            setOnClickPendingIntent(R.id.like, quick(QuickReceiver.LIKE))
            setOnClickPendingIntent(R.id.dislike, quick(QuickReceiver.DISLIKE))
            setOnClickPendingIntent(R.id.wave, music(PlaybackService.WAVE))
            setOnClickPendingIntent(R.id.favorites, music(PlaybackService.FAVORITES))
        }

        private fun RemoteViews.color(view: Int, day: Int, night: Int, isNight: Boolean) {
            if (Build.VERSION.SDK_INT >= 31) setColorInt(view, "setColorFilter", day, night) else setInt(view, "setColorFilter", if (isNight) night else day)
        }

        private fun quick(action: String): PendingIntent = PendingIntent.getBroadcast(app, 0, QuickReceiver.intent(app, action), PendingIntent.FLAG_IMMUTABLE)
        private fun music(command: String): PendingIntent = PendingIntent.getForegroundService(app, 0, PlaybackService.intent(app, command), PendingIntent.FLAG_IMMUTABLE)
    }
}
