package com.samvel.cloudmusicplayer.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.samvel.cloudmusicplayer.R
import com.samvel.cloudmusicplayer.core.YouTubeLinks
import com.samvel.cloudmusicplayer.phone.Messages
import com.samvel.cloudmusicplayer.player.SoundCheck

/** Почему не включаются песни. Всё важное помещается на один снимок экрана: с магнитолы журнал не отправить */
@Composable
fun SoundCheckPage() {
    val context = LocalContext.current
    val report by SoundCheck.report.collectAsState()
    val stage by YouTubeLinks.stage.collectAsState()
    LaunchedEffect(Unit) { SoundCheck.start() }
    DisposableEffect(Unit) { onDispose { SoundCheck.stop() } }
    Frame("Проверка звука", buttons = {
        RoundButton(R.drawable.ic_copy, "Скопировать") { context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("CloudPlayer", SoundCheck.text)); Messages.show("Скопировано — вставьте в сообщение", R.drawable.ic_copy) }
        RoundButton(R.drawable.ic_share, "Отправить") { context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, SoundCheck.text), "Отправить проверку")) }
    }) {
        item {
            Card(padding = 14.dp) {
                Row(Modifier.fillMaxWidth().animateContentSize(), verticalAlignment = Alignment.CenterVertically) {
                    if (report.verdict == null) Spinner(size = 24.dp)
                    else Icon(if (report.isGood) R.drawable.ic_check_circle else R.drawable.ic_warning, if (report.isGood) colors.good else colors.danger, 26.dp)
                    Label(report.verdict ?: "Проверяю весь путь песни. В конце прозвучат три секунды музыки", Type.body, modifier = Modifier.weight(1f).padding(start = 12.dp))
                }
            }
            Spacer(Modifier.height(10.dp))
        }
        item {
            Card(padding = 6.dp) {
                // Экран магнитолы широкий и низкий: в два столбца шаги видны все сразу
                BoxWithConstraints {
                    val parts = report.steps.chunked(if (maxWidth > 560.dp) 3 else report.steps.size)
                    Row { for (part in parts) Column(Modifier.weight(1f)) { for (step in part) StepRow(step, stage.takeIf { step.title == SoundCheck.PROGRAM }) } }
                }
            }
        }
        item {
            val device = remember(report.verdict) { SoundCheck.device }
            Label(device, Type.caption, colors.second, Modifier.padding(horizontal = EDGE + 6.dp, vertical = 10.dp))
            Capsule("Проверить ещё раз", R.drawable.ic_refresh, true, Modifier.fillMaxWidth().padding(horizontal = EDGE), isEnabled = !report.isRunning) { SoundCheck.start() }
        }
    }
}

@Composable
private fun StepRow(step: SoundCheck.Step, stage: String?) = Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 7.dp), verticalAlignment = Alignment.CenterVertically) {
    Box(Modifier.size(22.dp), Alignment.Center) {
        when (step.state) {
            SoundCheck.State.Waiting -> Box(Modifier.size(8.dp).background(colors.third, CircleShape))
            SoundCheck.State.Running -> Spinner(size = 18.dp)
            SoundCheck.State.Good -> Icon(R.drawable.ic_check_circle, colors.good)
            SoundCheck.State.Bad -> Icon(R.drawable.ic_warning, colors.danger)
        }
    }
    Spacer(Modifier.width(12.dp))
    Column(Modifier.weight(1f), Arrangement.spacedBy(1.dp)) {
        Label(step.title, Type.row, if (step.state == SoundCheck.State.Waiting) colors.third else colors.text)
        val about = if (step.state == SoundCheck.State.Running) stage?.let { "$it…" } ?: "проверяю…" else step.about
        if (about.isNotEmpty()) Label(about, Type.sub, if (step.state == SoundCheck.State.Bad) colors.danger else colors.second)
    }
}
