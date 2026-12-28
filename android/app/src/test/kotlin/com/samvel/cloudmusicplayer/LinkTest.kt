package com.samvel.cloudmusicplayer

import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.Uri
import com.samvel.cloudmusicplayer.core.Account
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Ссылка из QR-кода: просим ли систему проверить, что сервер и правда наш. На Android 8 без служб Google эта проверка падает */
@RunWith(RobolectricTestRunner::class)
class LinkTest {
    private fun isVerified(): Boolean {
        val page = Intent(Intent.ACTION_VIEW, Uri.parse("${Account.SERVER}/connect?code=12345678")).addCategory(Intent.CATEGORY_BROWSABLE)
        val filter = app.packageManager.queryIntentActivities(page, PackageManager.GET_RESOLVED_FILTER).single().filter
        return IntentFilter::class.java.getMethod("getAutoVerify").invoke(filter) as Boolean
    }

    @Test
    @Config(sdk = [26])
    fun `на Android 8 не просим`() = assertFalse(isVerified())

    @Test
    fun `на новых просим`() = assertTrue(isVerified())
}
