package com.app.odaq.live

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import com.dexterous.flutterlocalnotifications.OdaqFlnBridge
import java.time.Instant

/**
 * Kilit ekranindaki Duraklat / Devam / Bitir dugmeleri.
 *
 * Uc eylemin de veritabanina dokunmadigina dikkat: seans satiri Dart'in.
 * Duraklat ve Devam yalnizca kalici faz kaydini degistiriyor (oturum satiri
 * zaten seans bitene kadar acik kaliyor). Bitir ise satiri kapatamiyor; anini
 * [FocusLiveNotifier.EXTERNAL_STOP_KEY]e yaziyor ve uygulama acildiginda
 * `PomodoroController.syncExternalChanges` seansi o anla, tamamlanmamis
 * olarak kapatiyor - kilit ekranindaki "Bitir" ile uygulamadaki "X" ayni sonuc.
 */
class FocusActionReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        val now = System.currentTimeMillis()
        val prefs = FocusLiveNotifier.flutterPrefs(context)
        val raw = prefs.getString(FocusLiveNotifier.PHASE_KEY, null)
        when (intent.action) {
            ACTION_PAUSE -> {
                val paused = raw?.let { FocusPhaseMath.pause(it, now) } ?: return refresh(context)
                // commit: alici dondukten sonra surec oldurulebilir.
                prefs.edit().putString(FocusLiveNotifier.PHASE_KEY, paused).commit()
                cancelSessionEnd(context)
                FocusLiveNotifier.renderFromStore(context, now)
            }
            ACTION_RESUME -> {
                val resumed = raw?.let { FocusPhaseMath.resume(it, now) } ?: return refresh(context)
                prefs.edit().putString(FocusLiveNotifier.PHASE_KEY, resumed).commit()
                FocusPhaseMath.parse(resumed)?.let { FocusLiveNotifier.armEndAlarm(context, it.endAtMillis()) }
                FocusLiveNotifier.renderFromStore(context, now)
            }
            ACTION_STOP -> {
                if (FocusPhaseMath.parse(raw) == null) return refresh(context)
                prefs.edit().putString(FocusLiveNotifier.EXTERNAL_STOP_KEY, Instant.ofEpochMilli(now).toString()).commit()
                cancelSessionEnd(context)
                FocusLiveNotifier.cancel(context)
                FocusLiveNotifier.writeWidgetSession(context, null, now)
            }
        }
    }

    /** Kayit beklenen fazda degilse (ornegin uygulama seansi bitirdi) yalnizca yeniden ciz. */
    private fun refresh(context: Context) = FocusLiveNotifier.renderFromStore(context)

    private fun cancelSessionEnd(context: Context) {
        OdaqFlnBridge.cancelScheduled(context, FocusLiveNotifier.SESSION_END_NOTIFICATION_ID)
        FocusLiveNotifier.cancelEndAlarm(context)
    }

    companion object {
        const val ACTION_PAUSE = "com.app.odaq.live.PAUSE"
        const val ACTION_RESUME = "com.app.odaq.live.RESUME"
        const val ACTION_STOP = "com.app.odaq.live.STOP"
    }
}
