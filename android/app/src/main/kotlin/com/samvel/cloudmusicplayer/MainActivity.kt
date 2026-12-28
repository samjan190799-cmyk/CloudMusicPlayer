package com.samvel.cloudmusicplayer

import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.core.net.toUri
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        installSplashScreen()
        super.onCreate(savedInstanceState)
    }

    companion object {
        /** `link` — что открыть: player, downloads, wave, favorites, search, assistant */
        fun open(context: Context, link: String): Intent = Intent(Intent.ACTION_VIEW, "cloudplayer://$link".toUri(), context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        fun openPlayer(context: Context) = open(context, "player")
        fun openDownloads(context: Context) = open(context, "downloads")
    }
}
