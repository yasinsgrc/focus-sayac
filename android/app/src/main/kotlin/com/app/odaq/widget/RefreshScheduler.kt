package com.app.odaq.widget

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import java.util.Calendar

/**
 * Widget tazeleme alarmi.
 *
 * AppWidgetProviderInfo.updatePeriodMillis kullanilmiyor: sistem onu en iyi
 * ihtimalle 30 dakikada bir ve garantisiz tetikliyor. Widget saat basinda
 * degisen bir sayi gosterdigi icin (kalan gun/saat) saat basina hizalanmis
 * kendi alarmimiz daha dogru ve daha ucuz.
 *
 * Alarm KESIN degil (setInexactRepeating degil, set + yeniden kurma):
 * birkac dakikalik sapma widget icin onemsiz, kesin alarm ise Android 12+
 * icinde SCHEDULE_EXACT_ALARM gerektirip pil kisitlamalarina takiliyor.
 */
object RefreshScheduler {

    const val ACTION_REFRESH = "com.app.odaq.widget.ACTION_REFRESH"

    private const val REQUEST_CODE = 7311
    private const val HOUR_MS = 3_600_000L
    private const val MINUTE_MS = 60_000L
    private const val HOME_WIDGET_PREFS = "HomeWidgetPreferences"

    /**
     * Bir sonraki tazelemeyi kurar. Var olan alarmin uzerine yazar.
     *
     * Seans sayarken (DECISIONS R12) bir sonraki dakikaya ya da seansin
     * bitisine, hangisi once gelirse: halka widget'inin ilerlemesi dakikada bir
     * kipirdasin ve bitis aninda kronometre "BITTI"ye donsun. Alarm yine
     * `RTC` - cihazi UYANDIRMIYOR; ekran kapaliyken hic calismiyor, ekran
     * acilinca ilk firsatta bir kez calisiyor. Pil maliyeti yok denecek kadar az.
     */
    fun arm(context: Context) {
        val alarmManager =
            context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val now = System.currentTimeMillis()
        val session = FocusWidgetSnapshot
            .load(context.getSharedPreferences(HOME_WIDGET_PREFS, Context.MODE_PRIVATE))
            .session
        val target = if (session.counting(now)) {
            minOf(session.endUtcMillis + 1_000L, now - now % MINUTE_MS + MINUTE_MS)
        } else {
            nextHourBoundary()
        }
        alarmManager.set(AlarmManager.RTC, target, pendingIntent(context))
    }

    fun cancel(context: Context) {
        val alarmManager =
            context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        alarmManager.cancel(pendingIntent(context))
    }

    private fun nextHourBoundary(): Long {
        val calendar = Calendar.getInstance().apply {
            add(Calendar.HOUR_OF_DAY, 1)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        // Saat sinirina cok yakin uyandiysak bir sonraki saate kay: aksi
        // halde alarm gecmise kurulup aninda tekrar tetiklenebiliyor.
        val target = calendar.timeInMillis
        return if (target - System.currentTimeMillis() < 60_000L) target + HOUR_MS else target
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
