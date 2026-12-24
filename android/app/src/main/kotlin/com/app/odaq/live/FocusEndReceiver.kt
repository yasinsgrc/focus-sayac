package com.app.odaq.live

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/**
 * Kilit ekranindan surdurulen seansin bitis alarmi. Uygulamanin kendi
 * zamanlamasi (eklentinin 1001'i) duraklatmada iptal edildigi icin bitis
 * haberini bu alici veriyor. Kayit bu arada degistiyse (uygulama seansi
 * kapatti ya da yeniden duraklatildi) hicbir sey gostermiyor.
 */
class FocusEndReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_END) return
        val phase = FocusPhaseMath.parse(
            FocusLiveNotifier.flutterPrefs(context).getString(FocusLiveNotifier.PHASE_KEY, null),
        ) ?: return
        if (!phase.running) return
        // Saat kaymalarina karsi birkac saniyelik pay.
        if (phase.endAtMillis() - System.currentTimeMillis() > 5_000L) return
        FocusLiveNotifier.postSessionEnd(context)
    }

    companion object {
        const val ACTION_END = "com.app.odaq.live.END"
    }
}
