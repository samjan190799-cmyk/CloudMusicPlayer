package com.samvel.cloudmusicplayer.phone

import android.annotation.SuppressLint
import android.app.UiModeManager
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.BatteryManager
import android.os.Build
import android.provider.Settings
import com.samvel.cloudmusicplayer.app
import com.samvel.cloudmusicplayer.core.Account
import java.security.MessageDigest

/** Как это устройство назвать в списке «Устройства» */
@SuppressLint("HardwareIds")
object ThisDevice {
    /** Магнитола: машинный Android, а у обычного — экран поперёк и нет батареи */
    val isCar: Boolean by lazy {
        val mode = app.getSystemService(UiModeManager::class.java)?.currentModeType
        mode == Configuration.UI_MODE_TYPE_CAR || app.packageManager.hasSystemFeature(PackageManager.FEATURE_AUTOMOTIVE) || (isWide && !hasBattery())
    }

    /** Экран шире, чем выше: магнитола или планшет на подставке. Печатать на таком неудобно — вход предлагаем по коду */
    val isWide: Boolean get() = app.resources.configuration.run { screenWidthDp > screenHeightDp && screenWidthDp >= 560 }

    private fun hasBattery(): Boolean =
        app.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))?.getBooleanExtra(BatteryManager.EXTRA_PRESENT, true) ?: true

    fun describe(): Account.Me {
        val kind = if (isCar) "car" else if (app.resources.configuration.smallestScreenWidthDp >= 600) "tablet" else "phone"
        return Account.Me(name(), kind, key)
    }

    /** Имя, которое человек дал телефону. У магнитолы там номер платы: «UIS7862» никому ничего не скажет */
    private fun name(): String {
        if (isCar) return "Магнитола"
        val own = runCatching { Settings.Global.getString(app.contentResolver, Settings.Global.DEVICE_NAME) }.getOrNull()
        val maker = Build.MANUFACTURER.replaceFirstChar { it.titlecase() }
        return own?.trim()?.ifEmpty { null } ?: if (Build.MODEL.startsWith(maker, ignoreCase = true)) Build.MODEL else "$maker ${Build.MODEL}"
    }

    /**
     * Номер, который Android выдаёт только нашему приложению: после переустановки он тот же, и устройство не появится
     * в списке второй раз. Сам номер телефон не покидает — на сервер уходит его отпечаток
     */
    private val key: String by lazy {
        val id = Settings.Secure.getString(app.contentResolver, Settings.Secure.ANDROID_ID) ?: ""
        MessageDigest.getInstance("SHA-256").digest("cloudplayer:$id".toByteArray()).joinToString("") { "%02x".format(it) }
    }
}
