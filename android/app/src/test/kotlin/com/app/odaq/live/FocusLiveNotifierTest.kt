package com.app.odaq.live

import android.app.Application
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import androidx.core.app.NotificationCompat
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/**
 * Kilit ekranindaki odak bildiriminin sozlesmesi (DECISIONS R12): kilit
 * ekraninda TAMAMEN gorunur, sistem kronometresiyle geri sayar ve uygulamayi
 * acmadan yonetilebilir.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class FocusLiveNotifierTest {

    private val context: Context = ApplicationProvider.getApplicationContext()
    private val now = 1_800_000_000_000L

    private fun phase(type: String, remaining: Int = 0) = FocusPhaseMath.Phase(
        type = type,
        cyclePosition = 3,
        startedAtMillis = now - 300_000L,
        plannedDurationSec = 1500,
        remainingAtPauseSec = remaining,
    )

    @Test
    fun `calisan odak kilit ekraninda acik ve kronometreyle geri sayiyor`() {
        FocusLiveNotifier.saveTexts(
            context,
            mapOf(
                FocusLiveNotifier.Text.RUNNING_TITLE to "Odak · %s. pomodoro",
                FocusLiveNotifier.Text.ACTION_PAUSE to "Duraklat",
                FocusLiveNotifier.Text.ACTION_STOP to "Bitir",
            ),
        )
        val n = FocusLiveNotifier.build(context, phase(FocusPhaseMath.TYPE_RUNNING), now)
        assertEquals(Notification.VISIBILITY_PUBLIC, n.visibility)
        assertTrue(n.flags and Notification.FLAG_ONGOING_EVENT != 0)
        assertEquals(now + 1_200_000L, n.`when`)
        assertTrue(n.extras.getBoolean(NotificationCompat.EXTRA_SHOW_CHRONOMETER))
        assertTrue(n.extras.getBoolean("android.chronometerCountDown"))
        assertEquals("Odak · 3. pomodoro", n.extras.getCharSequence(Notification.EXTRA_TITLE).toString())
        assertEquals(listOf("Duraklat", "Bitir"), n.actions.map { it.title.toString() })
        // Android 16 canli guncelleme istegi.
        assertTrue(n.extras.getBoolean("android.requestPromotedOngoing"))
        assertEquals(FocusLiveNotifier.CHANNEL_ID, n.channelId)
        // Android 15 ve oncesi: halka + buyuk sure gosteren kendi gorunumumuz
        // (R13); baslik ve dugmeler sistemin.
        assertTrue(n.contentView != null && n.bigContentView != null)
        assertEquals(com.app.odaq.R.layout.notification_focus_big, n.bigContentView.layoutId)
    }

    /** R16: eski surumlerden (24) yeniye hepsinde bildirim gercekten gosteriliyor. */
    @Test
    @Config(sdk = [24, 26, 28, 29, 30, 31, 33, 34, 35])
    fun `odak bildirimi her Android surumunde gosteriliyor`() {
        shadowOf(context as Application).grantPermissions(android.Manifest.permission.POST_NOTIFICATIONS)
        FocusLiveNotifier.post(context, phase(FocusPhaseMath.TYPE_RUNNING), now)
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val shown = manager.activeNotifications.single { it.id == FocusLiveNotifier.NOTIFICATION_ID }.notification
        assertEquals(Notification.VISIBILITY_PUBLIC, shown.visibility)
        assertEquals(2, shown.actions.size)
    }

    @Test
    fun `izin ya da kanal kapaliyken canShow yanlis`() {
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        shadowOf(manager).setNotificationsEnabled(false)
        assertFalse(FocusLiveNotifier.canShow(context))
        shadowOf(manager).setNotificationsEnabled(true)
        assertTrue(FocusLiveNotifier.canShow(context))
        manager.createNotificationChannel(
            NotificationChannel(FocusLiveNotifier.CHANNEL_ID, "x", NotificationManager.IMPORTANCE_NONE),
        )
        assertFalse(FocusLiveNotifier.canShow(context))
    }

    @Test
    fun `sade hal ozel gorunumsuz ama ayni bilgiyi tasiyor`() {
        val n = FocusLiveNotifier.buildPlain(context, phase(FocusPhaseMath.TYPE_RUNNING), now)
        assertTrue(n.contentView == null && n.bigContentView == null)
        assertTrue(n.extras.getBoolean(NotificationCompat.EXTRA_SHOW_CHRONOMETER))
        assertEquals(2, n.actions.size)
    }

    @Test
    fun `duraklatilmis odak kalan sureyi ve Devam dugmesini gosteriyor`() {
        FocusLiveNotifier.saveTexts(
            context,
            mapOf(
                FocusLiveNotifier.Text.PAUSED_TITLE to "Duraklatıldı · %s. pomodoro",
                FocusLiveNotifier.Text.REMAINING_TEMPLATE to "%s kaldı",
                FocusLiveNotifier.Text.ACTION_RESUME to "Devam",
                FocusLiveNotifier.Text.ACTION_STOP to "Bitir",
            ),
        )
        val n = FocusLiveNotifier.build(context, phase(FocusPhaseMath.TYPE_PAUSED, remaining = 754), now)
        assertFalse(n.extras.getBoolean(NotificationCompat.EXTRA_SHOW_CHRONOMETER))
        assertEquals("12:34 kaldı", n.extras.getCharSequence(Notification.EXTRA_TEXT).toString())
        assertEquals(listOf("Devam", "Bitir"), n.actions.map { it.title.toString() })
    }
}
