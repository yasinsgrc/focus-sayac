package com.app.odaq.widget

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build

/**
 * Widget tazeleme alarmi.
 *
 * Alarm duvar saatinin saat basina degil, GOSTERILEN SAYININ degisecegi ana
 * kuruluyor (DECISIONS R14). Kalan gun/saat sinavin dakikasinda duser (or.
 * 10:15); saat basina hizali alarm her degisimi 45 dakika gec yakaliyordu.
 *
 * Alarm cihazi uyandirmiyor (`RTC`): ekran kapaliyken widget'i goren yok,
 * ekran acilinca ilk firsatta calisiyor. Kullanici kesin alarma izin verdiyse
 * tam aninda, vermediyse 10 dakikalik pencerede (sistemin kabul ettigi en dar
 * pencere). Alarmi pil kisitlamasi yutarsa yedek, widget_*_info.xml icindeki
 * `updatePeriodMillis`: onu sistemin kendisi tetikliyor.
 */
object RefreshScheduler {

    const val ACTION_REFRESH = "com.app.odaq.widget.ACTION_REFRESH"

    private const val REQUEST_CODE = 7311
    private const val HOUR_MS = 3_600_000L
    private const val MINUTE_MS = 60_000L
    private const val SETTLE_MS = 1_000L
    private const val WINDOW_MS = 10 * MINUTE_MS
    private const val HOME_WIDGET_PREFS = "HomeWidgetPreferences"

    /** Bir sonraki tazelemeyi kurar. Var olan alarmin uzerine yazar. */
    fun arm(context: Context) {
        val alarmManager =
            context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val snapshot = FocusWidgetSnapshot
            .load(context.getSharedPreferences(HOME_WIDGET_PREFS, Context.MODE_PRIVATE))
        val target = nextRefreshMillis(snapshot, System.currentTimeMillis())
        val intent = pendingIntent(context)
        if (canUseExact(alarmManager)) {
            try {
                alarmManager.setExact(AlarmManager.RTC, target, intent)
                return
            } catch (_: SecurityException) {
                // Izin kontrolle kurulum arasinda geri alinmis; pencereye dus.
            }
        }
        alarmManager.setWindow(AlarmManager.RTC, target, WINDOW_MS, intent)
    }

    /**
     * Ekrandaki sayinin bir sonraki degisim ani.
     *
     * Seans sayarken (DECISIONS R12) bir sonraki dakika ya da seansin bitisi,
     * hangisi once gelirse. Aksi halde sinava kalan surenin bir sonraki tam
     * saati: gun sinirlari da saat sinirlarinin alt kumesi, ikisi tek alarmla
     * yakalaniyor. Sinav yoksa ya da gectiyse saat basi.
     */
    internal fun nextRefreshMillis(snapshot: FocusWidgetSnapshot, now: Long): Long {
        val session = snapshot.session
        if (session.counting(now)) {
            return minOf(session.endUtcMillis + SETTLE_MS, now - now % MINUTE_MS + MINUTE_MS)
        }
        val remaining = snapshot.remainingMillis(now)
        if (!snapshot.hasActiveExam || remaining == 0L) return now - now % HOUR_MS + HOUR_MS
        // Tam sinirda sayi HENUZ dusmemis oluyor (floor); bir saniye sonrasi.
        return now + remaining % HOUR_MS + SETTLE_MS
    }

    private fun canUseExact(alarmManager: AlarmManager): Boolean =
        Build.VERSION.SDK_INT < 31 || alarmManager.canScheduleExactAlarms()

    fun cancel(context: Context) {
        val alarmManager =
            context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        alarmManager.cancel(pendingIntent(context))
    }

    private fun pendingIntent(context: Context): PendingIntent {
        val intent = Intent(context, FocusWidgetRefreshReceiver::class.java).apply {
            action = ACTION_REFRESH
        }
        var flags = PendingIntent.FLAG_UPDATE_CURRENT
        if (Build.VERSION.SDK_INT >= 23) {
            flags = flags or PendingIntent.FLAG_IMMUTABLE
        }
        return PendingIntent.getBroadcast(context, REQUEST_CODE, intent, flags)
    }
}
