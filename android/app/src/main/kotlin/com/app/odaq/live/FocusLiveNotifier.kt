package com.app.odaq.live

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Bundle
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import android.view.View
import android.widget.RemoteViews
import androidx.annotation.RequiresApi
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.app.odaq.MainActivity
import com.app.odaq.R
import com.app.odaq.widget.FocusWidgetRefreshReceiver
import com.app.odaq.widget.RefreshScheduler
import com.app.odaq.widget.SessionRingRenderer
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
    private const val ROSE = 0xFFFF6F8A.toInt()
    private const val NEUTRAL = 0xFF8A8EA0.toInt()
    private const val TICK_REQUEST = 7313
    private const val FIVE_MINUTES_SEC = 300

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
        const val LABEL_FOCUS = "labelFocus"
        const val LABEL_PAUSED = "labelPaused"

        val ALL = listOf(
            CHANNEL_NAME, CHANNEL_DESCRIPTION, RUNNING_TITLE, PAUSED_TITLE, RUNNING_BODY,
            REMAINING_TEMPLATE, ACTION_PAUSE, ACTION_RESUME, ACTION_STOP, END_TITLE, END_BODY,
            END_CHANNEL_ID, END_CHANNEL_NAME, END_CHANNEL_DESCRIPTION, LABEL_FOCUS, LABEL_PAUSED,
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
        // Uretici degisiklikleri ozel gorunumu ya da canli guncellemeyi
        // reddedebilir. Eskiden hata sessizce yutuluyor ve seans kilit
        // ekraninda hic gorunmuyordu; simdi en sade hale dusuluyor (R16).
        try {
            manager.notify(NOTIFICATION_ID, build(context, phase, nowMillis))
        } catch (_: SecurityException) {
            // POST_NOTIFICATIONS geri alinmis olabilir; seans yine suruyor.
        } catch (error: RuntimeException) {
            Log.w("OdaqFocusLive", "Odak bildirimi cizilemedi, sade hali deneniyor", error)
            try {
                manager.notify(NOTIFICATION_ID, buildPlain(context, phase, nowMillis))
            } catch (plainError: RuntimeException) {
                Log.w("OdaqFocusLive", "Sade odak bildirimi de gosterilemedi", plainError)
            }
        }
        armTick(context, phase, nowMillis)
        writeWidgetSession(context, phase, nowMillis)
    }

    /**
     * Android 16+: sistemin canli guncelleme gorunumu (`ProgressStyle`) -
     * ilerleme cubugu, 5 dakikada bir nokta (odak halkasinin buyuk
     * centikleri), ucunda alev. Ozel gorunum burada YOK: ozel gorunumlu
     * bildirimler canli guncellemeye yukseltilmiyor.
     *
     * Daha eskisi: `DecoratedCustomViewStyle` ile kendi icerigimiz - odak
     * ekraninin halkasi ve alevi, buyuk kalan sure, ilerleme cubugu. Baslik ve
     * eylem dugmeleri sistemin, yani ureticinin bildirim diliyle uyumlu.
     */
    fun build(context: Context, phase: FocusPhaseMath.Phase, nowMillis: Long): android.app.Notification =
        if (Build.VERSION.SDK_INT >= 36) buildLiveUpdate(context, phase, nowMillis)
        else buildCustom(context, phase, nowMillis)

    private fun titleFor(texts: SharedPreferences, phase: FocusPhaseMath.Phase): String {
        val position = phase.cyclePosition.toString()
        return if (phase.running) {
            texts.text(Text.RUNNING_TITLE, "Odak · %s").replace("%s", position)
        } else {
            texts.text(Text.PAUSED_TITLE, "Duraklatıldı · %s").replace("%s", position)
        }
    }

    private fun bodyFor(texts: SharedPreferences, phase: FocusPhaseMath.Phase): String =
        if (phase.running) {
            texts.text(Text.RUNNING_BODY, "")
        } else {
            texts.text(Text.REMAINING_TEMPLATE, "%s").replace("%s", FocusPhaseMath.clock(phase.remainingAtPauseSec))
        }

    /** Sistemin kendi sablonu, ozel gorunum yok: her cihazda cizilen hal. */
    fun buildPlain(context: Context, phase: FocusPhaseMath.Phase, nowMillis: Long): android.app.Notification =
        NotificationCompat.Builder(context, CHANNEL_ID).apply {
            val texts = prefs(context)
            applyCommon(context, phase, nowMillis)
            setContentTitle(titleFor(texts, phase))
            setContentText(bodyFor(texts, phase))
            addActionsFor(context, phase) { label, intent -> addAction(0, label, intent) }
        }.build()

    /** Uygulama izni VE kanal acik mi. Kanal henuz yoksa acik sayiliyor. */
    fun canShow(context: Context): Boolean {
        if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return false
        return !channelBlocked(context)
    }

    private fun channelBlocked(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < 26) return false
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        return manager.getNotificationChannel(CHANNEL_ID)?.importance == NotificationManager.IMPORTANCE_NONE
    }

    /** Telefonun bildirim ayari; yalnizca kanal kapaliysa dogrudan kanalin sayfasi. */
    fun openSettings(context: Context) {
        val appDetails = Intent(
            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
            Uri.fromParts("package", context.packageName, null),
        )
        val enabled = NotificationManagerCompat.from(context).areNotificationsEnabled()
        val target = when {
            Build.VERSION.SDK_INT < 26 -> appDetails
            enabled && channelBlocked(context) -> Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                .putExtra(Settings.EXTRA_CHANNEL_ID, CHANNEL_ID)
            else -> Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
        }
        try {
            context.startActivity(target.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (_: ActivityNotFoundException) {
            context.startActivity(appDetails.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }

    private fun buildCustom(context: Context, phase: FocusPhaseMath.Phase, nowMillis: Long) =
        NotificationCompat.Builder(context, CHANNEL_ID).apply {
            val texts = prefs(context)
            applyCommon(context, phase, nowMillis)
            setContentTitle(titleFor(texts, phase))
            setContentText(bodyFor(texts, phase))
            setStyle(NotificationCompat.DecoratedCustomViewStyle())
            setCustomContentView(contentView(context, phase, nowMillis, big = false))
            setCustomBigContentView(contentView(context, phase, nowMillis, big = true))
            addActionsFor(context, phase) { label, intent -> addAction(0, label, intent) }
        }.build()

    private fun NotificationCompat.Builder.applyCommon(context: Context, phase: FocusPhaseMath.Phase, nowMillis: Long) {
        setSmallIcon(R.drawable.ic_notification)
        setColor(EMBER)
        setOngoing(true)
        setAutoCancel(false)
        setOnlyAlertOnce(true)
        setSilent(true)
        setCategory(NotificationCompat.CATEGORY_STOPWATCH)
        setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
        setContentIntent(openFocusIntent(context))
        if (phase.running) {
            val endAt = phase.endAtMillis()
            setWhen(endAt)
            setShowWhen(true)
            setUsesChronometer(true)
            if (Build.VERSION.SDK_INT >= 24) setChronometerCountDown(true)
            // Uygulama kapaliyken seans biterse bildirim kendi kendine
            // kalkiyor; bitis bildirimi zaten ayrica geliyor.
            setTimeoutAfter(endAt - nowMillis + 1_000L)
        } else {
            setShowWhen(false)
        }
        // Android 16 canli guncelleme istegi (eski SDK'lar ekstrayi yok sayar).
        addExtras(Bundle().apply { putBoolean(EXTRA_PROMOTED, true) })
    }

    private inline fun addActionsFor(
        context: Context,
        phase: FocusPhaseMath.Phase,
        add: (String, PendingIntent) -> Unit,
    ) {
        val texts = prefs(context)
        if (phase.running) {
            add(texts.text(Text.ACTION_PAUSE, "Duraklat"), actionIntent(context, FocusActionReceiver.ACTION_PAUSE))
        } else {
            add(texts.text(Text.ACTION_RESUME, "Devam"), actionIntent(context, FocusActionReceiver.ACTION_RESUME))
        }
        add(texts.text(Text.ACTION_STOP, "Bitir"), actionIntent(context, FocusActionReceiver.ACTION_STOP))
    }

    private fun contentView(
        context: Context,
        phase: FocusPhaseMath.Phase,
        nowMillis: Long,
        big: Boolean,
    ): RemoteViews {
        val texts = prefs(context)
        val views = RemoteViews(
            context.packageName,
            if (big) R.layout.notification_focus_big else R.layout.notification_focus_small,
        )
        val sizeDp = if (big) 84f else 44f
        val sizePx = (sizeDp * context.resources.displayMetrics.density).toInt()
        views.setImageViewBitmap(
            R.id.focus_note_ring,
            SessionRingRenderer.render(
                context,
                sizePx,
                phase.progress(nowMillis),
                if (phase.running) SessionRingRenderer.Mode.FOCUS else SessionRingRenderer.Mode.PAUSED,
            ),
        )
        views.setTextViewText(R.id.focus_note_title, titleFor(texts, phase))
        views.setTextViewText(
            R.id.focus_note_label,
            if (phase.running) texts.text(Text.LABEL_FOCUS, "ODAKTA") else texts.text(Text.LABEL_PAUSED, "DURAKLADI"),
        )
        views.setTextColor(R.id.focus_note_label, if (phase.running) EMBER else ROSE)
        if (phase.running) {
            val base = SystemClock.elapsedRealtime() + (phase.endAtMillis() - nowMillis)
            views.setChronometer(R.id.focus_note_timer, base, null, true)
            if (Build.VERSION.SDK_INT >= 24) views.setChronometerCountDown(R.id.focus_note_timer, true)
            views.setViewVisibility(R.id.focus_note_timer, View.VISIBLE)
            views.setViewVisibility(R.id.focus_note_static, View.GONE)
        } else {
            views.setChronometer(R.id.focus_note_timer, SystemClock.elapsedRealtime(), null, false)
            views.setViewVisibility(R.id.focus_note_timer, View.GONE)
            views.setViewVisibility(R.id.focus_note_static, View.VISIBLE)
            views.setTextViewText(R.id.focus_note_static, FocusPhaseMath.clock(phase.remainingAtPauseSec))
        }
        if (big) {
            val value = (phase.progress(nowMillis) * 1000).toInt()
            val bar = if (phase.running) R.id.focus_note_progress else R.id.focus_note_progress_paused
            val other = if (phase.running) R.id.focus_note_progress_paused else R.id.focus_note_progress
            views.setProgressBar(bar, 1000, value, false)
            views.setViewVisibility(bar, View.VISIBLE)
            views.setViewVisibility(other, View.GONE)
            // Duraklatilmisken kalan sure zaten buyuk yaziyor; alt satir
            // ayni sayiyi tekrar etmesin.
            views.setTextViewText(R.id.focus_note_body, if (phase.running) bodyFor(texts, phase) else "")
            views.setViewVisibility(R.id.focus_note_body, if (phase.running) View.VISIBLE else View.GONE)
        }
        return views
    }

    @RequiresApi(36)
    private fun buildLiveUpdate(context: Context, phase: FocusPhaseMath.Phase, nowMillis: Long): android.app.Notification {
        val texts = prefs(context)
        val planned = phase.plannedDurationSec.coerceAtLeast(1)
        val elapsed = (planned - phase.remainingSec(nowMillis)).coerceIn(0, planned)
        val tone = if (phase.running) EMBER else NEUTRAL
        val style = android.app.Notification.ProgressStyle()
            .setStyledByProgress(true)
            .setProgressSegments(listOf(android.app.Notification.ProgressStyle.Segment(planned).setColor(tone)))
            .setProgressPoints(
                (1 until planned / FIVE_MINUTES_SEC + if (planned % FIVE_MINUTES_SEC == 0) 0 else 1).map {
                    android.app.Notification.ProgressStyle.Point(it * FIVE_MINUTES_SEC).setColor(tone)
                },
            )
            .setProgress(elapsed)
            .setProgressTrackerIcon(Icon.createWithResource(context, R.drawable.ic_notification))
        val builder = android.app.Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(EMBER)
            .setOngoing(true)
            .setAutoCancel(false)
            .setOnlyAlertOnce(true)
            .setCategory(android.app.Notification.CATEGORY_STOPWATCH)
            .setVisibility(android.app.Notification.VISIBILITY_PUBLIC)
            .setContentIntent(openFocusIntent(context))
            .setContentTitle(titleFor(texts, phase))
            .setContentText(bodyFor(texts, phase))
            .setStyle(style)
            .addExtras(Bundle().apply { putBoolean(EXTRA_PROMOTED, true) })
        if (phase.running) {
            val endAt = phase.endAtMillis()
            builder.setWhen(endAt)
                .setShowWhen(true)
                .setUsesChronometer(true)
                .setChronometerCountDown(true)
                .setTimeoutAfter(endAt - nowMillis + 1_000L)
        } else {
            builder.setShowWhen(false)
        }
        val icon = Icon.createWithResource(context, R.drawable.ic_notification)
        addActionsFor(context, phase) { label, intent ->
            builder.addAction(android.app.Notification.Action.Builder(icon, label, intent).build())
        }
        return builder.build()
    }

    /**
     * Halka ve ilerleme cubugu durgun bitmap/deger; dakikada bir yeniden
     * ciziliyor. `RTC`: cihazi UYANDIRMIYOR - ekran kapaliyken hic calismiyor,
     * ekran acildiginda ilk firsatta bir kez. Saniyeyi zaten sistem sayiyor.
     */
    private fun armTick(context: Context, phase: FocusPhaseMath.Phase, nowMillis: Long) {
        val alarms = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        if (!phase.running) {
            alarms.cancel(tickIntent(context))
            return
        }
        val next = minOf(nowMillis - nowMillis % 60_000L + 60_000L, phase.endAtMillis())
        alarms.set(AlarmManager.RTC, next, tickIntent(context))
    }

    private fun tickIntent(context: Context): PendingIntent {
        val intent = Intent(context, FocusTickReceiver::class.java).setAction(FocusTickReceiver.ACTION_TICK)
        return PendingIntent.getBroadcast(context, TICK_REQUEST, intent, immutableFlags())
    }

    fun cancel(context: Context) {
        NotificationManagerCompat.from(context).cancel(NOTIFICATION_ID)
        (context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager)?.cancel(tickIntent(context))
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
