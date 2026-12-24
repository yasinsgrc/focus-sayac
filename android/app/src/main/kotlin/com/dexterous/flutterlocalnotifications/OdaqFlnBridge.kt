package com.dexterous.flutterlocalnotifications

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationManagerCompat

/**
 * Eklentinin kurdugu zamanlanmis bildirimi uygulama motoru olmadan iptal
 * eder - `FlutterLocalNotificationsPlugin.cancelNotification`in birebir
 * karsiligi (alarm + gosterilen bildirim + yeniden baslatmada geri kurulan
 * onbellek kaydi). Eklentinin paketinde duruyor cunku onbellek temizligi
 * paket ici bir metot; eklenti bu metodu kaldirirsa derleme burada kirilir,
 * sessizce yanlis calismaz.
 */
object OdaqFlnBridge {

    fun cancelScheduled(context: Context, id: Int) {
        val intent = Intent(context, ScheduledNotificationReceiver::class.java)
        var flags = PendingIntent.FLAG_UPDATE_CURRENT
        if (Build.VERSION.SDK_INT >= 23) flags = flags or PendingIntent.FLAG_IMMUTABLE
        val pending = PendingIntent.getBroadcast(context, id, intent, flags)
        (context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager)?.cancel(pending)
        NotificationManagerCompat.from(context).cancel(id)
        FlutterLocalNotificationsPlugin.removeNotificationFromCache(context, id)
    }
}
