package com.app.odaq.live

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Dart `FocusLiveChannel` ile kopru. Uc yontem:
 * - `render`: metinleri kaydeder, kalici faz kaydindan bildirimi cizer
 *   (Dart once kaydi yaziyor, sonra bunu cagiriyor - tek gercek kaynagi kayit).
 * - `cancel`: bildirimi kaldirir.
 * - `cancelEndAlarm`: kilit ekranindan kurulmus bitis alarmini kaldirir.
 */
object FocusLiveChannel {

    const val NAME = "com.app.odaq/focus_live"

    fun register(context: Context, messenger: BinaryMessenger) {
        val appContext = context.applicationContext
        MethodChannel(messenger, NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                "render" -> {
                    @Suppress("UNCHECKED_CAST")
                    (call.arguments as? Map<String, Any?>)?.let { FocusLiveNotifier.saveTexts(appContext, it) }
                    FocusLiveNotifier.renderFromStore(appContext)
                    result.success(null)
                }
                "cancel" -> {
                    FocusLiveNotifier.cancel(appContext)
                    result.success(null)
                }
                "cancelEndAlarm" -> {
                    FocusLiveNotifier.cancelEndAlarm(appContext)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }
}
