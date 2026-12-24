package com.app.odaq.live

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import android.os.Bundle
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.app.odaq.MainActivity
import com.app.odaq.R
import com.app.odaq.widget.FocusWidgetRefreshReceiver
import com.app.odaq.widget.RefreshScheduler
import com.app.odaq.widget.WidgetRoutes
import es.antonborri.home_widget.HomeWidgetLaunchIntent

/**
 * Odak seansinin kilit ekranindaki yuzu (DECISIONS R12).
 *
 * Neden eklenti degil de burada: kilit ekranindan Duraklat / Devam / Bitir
 * uygulamayi ACMADAN calismali. flutter_local_notifications'in UI'siz
 * eylemleri her dokunusta ayri bir Flutter motoru baslatiyor; burada ise bir
 * BroadcastReceiver kaydi `SharedPreferences`ta guncelleyip bildirimi
 * yeniden ciziyor - motor yok, ekran acilmiyor, pil harcanmiyor.
 *
 * Kalan sure sistemin kronometresiyle akiyor (`setUsesChronometer` +
 * `setChronometerCountDown`): saniye basina guncelleme, on plan servisi ya da
 * wakelock yok. Android 16'da ayni bildirim "canli guncelleme" olarak
 * yukseltilmek isteniyor (durum cubugu cipi + kilit ekraninin ustu).
 *
 * Metinler Dart'tan geliyor (ARB tek kaynak) ve [PREFS]'e yaziliyor; kilit
 * ekranindan gelen bir dokunus uygulama kapaliyken de ayni metinleri bulsun.
 */
object FocusLiveNotifier {

    const val NOTIFICATION_ID = 1002
    const val SESSION_END_NOTIFICATION_ID = 1001
    const val CHANNEL_ID = "focus_live"

    /** Eski, dusuk onemli kanal - kilit ekraninda "sessiz" sayilip gizleniyordu. */
    private const val LEGACY_CHANNEL_ID = "ongoing_focus"

    private const val PREFS = "odaq_focus_live"
    private const val FLUTTER_PREFS = "FlutterSharedPreferences"
    const val PHASE_KEY = "flutter.pomodoro_active_phase_v1"
    const val EXTERNAL_STOP_KEY = "flutter.pomodoro_external_stop_v1"
    private const val HOME_WIDGET_PREFS = "HomeWidgetPreferences"

    private const val END_ALARM_REQUEST = 7312
    private const val EXTRA_PROMOTED = "android.requestPromotedOngoing"
    private const val EMBER = 0xFFFF9A2E.toInt()

    /** Dart'in `focus_live_channel.dart` ile paylastigi metin anahtarlari. */
    object Text {
        const val CHANNEL_NAME = "channelName"
        const val CHANNEL_DESCRIPTION = "channelDescription"
        const val RUNNING_TITLE = "runningTitle"
        const val PAUSED_TITLE = "pausedTitle"
        const val RUNNING_BODY = "runningBody"
        const val REMAINING_TEMPLATE = "remainingTemplate"
        const val ACTION_PAUSE = "actionPause"
        const val ACTION_RESUME = "actionResume"
        const val ACTION_STOP = "actionStop"
        const val END_TITLE = "endTitle"
        const val END_BODY = "endBody"
        const val END_CHANNEL_ID = "endChannelId"
        const val END_CHANNEL_NAME = "endChannelName"
        const val END_CHANNEL_DESCRIPTION = "endChannelDescription"
        const val END_SILENT = "endSilent"

        val ALL = listOf(
            CHANNEL_NAME, CHANNEL_DESCRIPTION, RUNNING_TITLE, PAUSED_TITLE, RUNNING_BODY,
            REMAINING_TEMPLATE, ACTION_PAUSE, ACTION_RESUME, ACTION_STOP, END_TITLE, END_BODY,
            END_CHANNEL_ID, END_CHANNEL_NAME, END_CHANNEL_DESCRIPTION,
        )
    }

    fun saveTexts(context: Context, texts: Map<String, Any?>) {
        val editor = prefs(context).edit()
        Text.ALL.forEach { key -> (texts[key] as? String)?.let { editor.putString(key, it) } }
        (texts[Text.END_SILENT] as? Boolean)?.let { editor.putBoolean(Text.END_SILENT, it) }
        editor.apply()
    }

    fun flutterPrefs(context: Context): SharedPreferences =
        context.getSharedPreferences(FLUTTER_PREFS, Context.MODE_PRIVATE)

    /** Kalici faz kaydina gore bildirimi cizer; odak yoksa kaldirir. */
    fun renderFromStore(context: Context, nowMillis: Long = System.currentTimeMillis()) {
        val phase = FocusPhaseMath.parse(flutterPrefs(context).getString(PHASE_KEY, null))
        if (phase == null) {
            cancel(context)
            return
        }
        post(context, phase, nowMillis)
    }

    fun post(context: Context, phase: FocusPhaseMath.Phase, nowMillis: Long) {
        if (phase.running && phase.endAtMillis() <= nowMillis) {
            // Bitmis bir seansin geri sayimi eksiye dusmesin.
            cancel(context)
            return
        }
        ensureChannel(context)
        val manager = NotificationManagerCompat.from(context)
        if (!manager.areNotificationsEnabled()) return
        try {
            manager.notify(NOTIFICATION_ID, build(context, phase, nowMillis))
        } catch (_: SecurityException) {
            // POST_NOTIFICATIONS geri alinmis olabilir; seans yine suruyor.
        }
        writeWidgetSession(context, phase, nowMillis)
    }

    fun build(context: Context, phase: FocusPhaseMath.Phase, nowMillis: Long) =
        NotificationCompat.Builder(context, CHANNEL_ID).apply {
            val texts = prefs(context)
            setSmallIcon(R.drawable.ic_notification)
            setColor(EMBER)
            setOngoing(true)
            setAutoCancel(false)
            setOnlyAlertOnce(true)
            setSilent(true)
            setCategory(NotificationCompat.CATEGORY_STOPWATCH)
            setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            setContentIntent(openFocusIntent(context))
            val position = phase.cyclePosition.toString()
            if (phase.running) {
                val endAt = phase.endAtMillis()
                setContentTitle(texts.text(Text.RUNNING_TITLE, "Odak · %s").replace("%s", position))
                setContentText(texts.text(Text.RUNNING_BODY, ""))
                setWhen(endAt)
                setShowWhen(true)
                setUsesChronometer(true)
                if (Build.VERSION.SDK_INT >= 24) setChronometerCountDown(true)
                // Uygulama kapaliyken seans biterse bildirim kendi kendine
                // kalkiyor; bitis bildirimi zaten ayrica geliyor.
                setTimeoutAfter(endAt - nowMillis + 1_000L)
                addAction(0, texts.text(Text.ACTION_PAUSE, "Duraklat"), actionIntent(context, FocusActionReceiver.ACTION_PAUSE))
            } else {
                setContentTitle(texts.text(Text.PAUSED_TITLE, "Duraklatıldı · %s").replace("%s", position))
                setContentText(
                    texts.text(Text.REMAINING_TEMPLATE, "%s")
                        .replace("%s", FocusPhaseMath.clock(phase.remainingAtPauseSec)),
                )
                setShowWhen(false)
                addAction(0, texts.text(Text.ACTION_RESUME, "Devam"), actionIntent(context, FocusActionReceiver.ACTION_RESUME))
            }
            addAction(0, texts.text(Text.ACTION_STOP, "Bitir"), actionIntent(context, FocusActionReceiver.ACTION_STOP))
            // Android 16 canli guncelleme istegi. Sabitin kendisi API 36
            // derleme hedefini istiyor; anahtar metniyle eski SDK'larda da
            // derleniyor, eski cihazlar ise ekstrayi yok sayiyor.
            addExtras(Bundle().apply { putBoolean(EXTRA_PROMOTED, true) })
        }.build()

    fun cancel(context: Context) {
        NotificationManagerCompat.from(context).cancel(NOTIFICATION_ID)
    }

    /** Kilit ekranindan "Devam" sonrasinda seansin bitis bildirimi. */
    fun armEndAlarm(context: Context, endAtMillis: Long) {
        val alarms = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val intent = endAlarmIntent(context)
        val exact = Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()
        try {
            if (exact) {
                alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, endAtMillis, intent)
            } else {
                alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, endAtMillis, intent)
            }
        } catch (_: SecurityException) {
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, endAtMillis, intent)
        }
    }

    fun cancelEndAlarm(context: Context) {
        val alarms = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        alarms.cancel(endAlarmIntent(context))
    }

    /** Seans bitis bildirimi - eklentinin `session_end` kanaliyla ayni kimlik. */
    fun postSessionEnd(context: Context) {
        val texts = prefs(context)
        val silent = texts.getBoolean(Text.END_SILENT, false)
        val channelId = texts.text(Text.END_CHANNEL_ID, if (silent) "session_end_silent" else "session_end")
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26 && manager.getNotificationChannel(channelId) == null) {
            manager.createNotificationChannel(
                NotificationChannel(
                    channelId,
                    texts.text(Text.END_CHANNEL_NAME, "Seans bitişi"),
                    NotificationManager.IMPORTANCE_HIGH,
                ).apply {
                    description = texts.text(Text.END_CHANNEL_DESCRIPTION, "")
                    if (silent) setSound(null, null)
                },
            )
        }
        val notification = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(texts.text(Text.END_TITLE, ""))
            .setContentText(texts.text(Text.END_BODY, ""))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(openFocusIntent(context))
            .build()
        cancel(context)
        try {
            NotificationManagerCompat.from(context).notify(SESSION_END_NOTIFICATION_ID, notification)
        } catch (_: SecurityException) {
            // Izin yoksa sessizce gec.
        }
    }

    /**
     * Widget'larin seans alanlarini dogrudan gunceller: kilit ekranindan
     * duraklatilan seans ana ekrandaki widget'ta da hemen duraklamis gorunsun,
     * uygulamanin acilmasini beklemesin. Anahtarlar `home_widget_snapshot.dart`
     * ile ayni.
     */
    fun writeWidgetSession(context: Context, phase: FocusPhaseMath.Phase?, nowMillis: Long) {
        val editor = context.getSharedPreferences(HOME_WIDGET_PREFS, Context.MODE_PRIVATE).edit()
        editor.putBoolean("sessionActive", phase != null)
        editor.putString("sessionPhase", phase?.type ?: "idle")
        editor.putLong("sessionEndUtcMillis", if (phase?.running == true) phase.endAtMillis() else 0L)
        editor.putLong("sessionRemainingSec", phase?.remainingSec(nowMillis)?.toLong() ?: 0L)
        editor.putLong("sessionPlannedSec", phase?.plannedDurationSec?.toLong() ?: 0L)
        editor.putLong("sessionCycle", phase?.cyclePosition?.toLong() ?: 0L)
        editor.apply()
        context.sendBroadcast(
            Intent(context, FocusWidgetRefreshReceiver::class.java).apply {
                action = RefreshScheduler.ACTION_REFRESH
            },
        )
    }

    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < 26) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val texts = prefs(context)
        // IMPORTANCE_DEFAULT ama sessiz: LOW kanallar kilit ekraninda "sessiz
        // bildirim" sayilip birçok cihazda gizleniyordu - asil istenen tam
        // olarak o ekranda gorunmesi.
        val channel = NotificationChannel(
            CHANNEL_ID,
            texts.text(Text.CHANNEL_NAME, "Odak sürüyor"),
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = texts.text(Text.CHANNEL_DESCRIPTION, "")
            setSound(null, null)
            enableVibration(false)
            setShowBadge(false)
            lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
        }
        manager.createNotificationChannel(channel)
        if (manager.getNotificationChannel(LEGACY_CHANNEL_ID) != null) {
            manager.deleteNotificationChannel(LEGACY_CHANNEL_ID)
        }
    }

    private fun openFocusIntent(context: Context): PendingIntent =
        HomeWidgetLaunchIntent.getActivity(
            context,
            MainActivity::class.java,
            WidgetRoutes.uri(WidgetRoutes.FOCUS),
        )

    private fun actionIntent(context: Context, action: String): PendingIntent {
        val intent = Intent(context, FocusActionReceiver::class.java).setAction(action)
        return PendingIntent.getBroadcast(context, action.hashCode(), intent, immutableFlags())
    }

    private fun endAlarmIntent(context: Context): PendingIntent {
        val intent = Intent(context, FocusEndReceiver::class.java).setAction(FocusEndReceiver.ACTION_END)
        return PendingIntent.getBroadcast(context, END_ALARM_REQUEST, intent, immutableFlags())
    }

    private fun immutableFlags(): Int {
        var flags = PendingIntent.FLAG_UPDATE_CURRENT
        if (Build.VERSION.SDK_INT >= 23) flags = flags or PendingIntent.FLAG_IMMUTABLE
        return flags
    }

    private fun prefs(context: Context): SharedPreferences =
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun SharedPreferences.text(key: String, fallback: String): String =
        getString(key, null)?.takeIf { it.isNotEmpty() } ?: fallback
}
