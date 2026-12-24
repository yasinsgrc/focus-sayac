package com.app.odaq.live

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Odak bildiriminin dakikalik tazelemesi: halka ve ilerleme cubugu durgun
 * ciziliyor, bu alici onlari ilerletiyor. Uyandirmayan alarmla geliyor
 * (FocusLiveNotifier.armTick); kayit artik calisan bir odak degilse bir sey
 * cizmeden duruyor.
 */
class FocusTickReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_TICK) return
        val phase = FocusPhaseMath.parse(
            FocusLiveNotifier.flutterPrefs(context).getString(FocusLiveNotifier.PHASE_KEY, null),
        ) ?: return
        if (!phase.running) return
        FocusLiveNotifier.renderFromStore(context)
    }

    companion object {
        const val ACTION_TICK = "com.app.odaq.live.TICK"
    }
}
