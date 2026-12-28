package com.samvel.cloudmusicplayer.phone

import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import com.samvel.cloudmusicplayer.app
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first

/** Есть ли интернет — по словам системы */
object Connection {
    private val online = MutableStateFlow(true)
    val isOnline: StateFlow<Boolean> = online.asStateFlow()

    init {
        val manager = app.getSystemService(ConnectivityManager::class.java)
        online.value = manager.getNetworkCapabilities(manager.activeNetwork)?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true
        runCatching {
            manager.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) { online.value = true }
                override fun onLost(network: Network) { online.value = false }
            })
        }
    }

    suspend fun await() { isOnline.first { it } }
}
