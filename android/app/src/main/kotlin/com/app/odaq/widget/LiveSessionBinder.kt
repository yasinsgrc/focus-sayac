package com.app.odaq.widget

import android.os.SystemClock
import android.view.Gravity
import android.view.View
import android.widget.RemoteViews
import com.app.odaq.R

/**
 * `widget_live_strip.xml` satirini doldurur - alti widget'in ortak "seans
 * suruyor" dili (DECISIONS R12).
 *
 * Kalan sure RemoteViews `Chronometer`iyla sayiliyor: taban
 * `elapsedRealtime + (bitis - simdi)`, geri sayim acik. Widget saniye basina
 * yeniden cizilmiyor; launcher metni kendisi guncelliyor. Bitis anini gecen
 * bir seans (uygulama kapaliyken biten odak) eksiye dusmesin diye kronometre
 * yerine "BITTI" yaziliyor - RefreshScheduler bitis anina bir tazeleme
 * kuruyor.
 */
object LiveSessionBinder {

    /**
     * Satir gorundu mu. Cagiran, gorunurken yerini aldigi gorunumu (sinav adi,
     * aliskanlik satiri...) kendisi gizliyor.
     */
    fun bind(render: WidgetRenderContext, views: RemoteViews, centered: Boolean): Boolean {
        val session = render.snapshot.session
        if (!session.isActive) {
            views.setViewVisibility(R.id.widget_live, View.GONE)
            return false
        }
        val context = render.context
        val now = render.nowMillis
        views.setViewVisibility(R.id.widget_live, View.VISIBLE)
        views.setInt(
            R.id.widget_live,
            "setGravity",
            (if (centered) Gravity.CENTER_HORIZONTAL else Gravity.START) or Gravity.CENTER_VERTICAL,
        )

        val finished = !session.isPaused && !session.counting(now)
        val labelRes = when {
            finished -> R.string.widget_live_done
            session.isPaused -> R.string.widget_live_paused
            session.isBreak -> R.string.widget_live_break
            else -> R.string.widget_live_focus
        }
        val tone = when {
            session.isPaused -> render.palette.rose
            session.isBreak || finished -> render.palette.mint
            else -> render.palette.ember
        }
        views.setTextViewText(R.id.widget_live_label, context.getString(labelRes))
        views.setTextColor(R.id.widget_live_label, tone)
        views.setInt(R.id.widget_live_dot, "setColorFilter", tone)

        if (session.counting(now)) {
            val base = SystemClock.elapsedRealtime() + (session.endUtcMillis - now)
            views.setChronometer(R.id.widget_live_timer, base, null, true)
            if (android.os.Build.VERSION.SDK_INT >= 24) {
                views.setChronometerCountDown(R.id.widget_live_timer, true)
            }
            views.setViewVisibility(R.id.widget_live_timer, View.VISIBLE)
            views.setViewVisibility(R.id.widget_live_static, View.GONE)
        } else {
            views.setChronometer(R.id.widget_live_timer, SystemClock.elapsedRealtime(), null, false)
            views.setViewVisibility(R.id.widget_live_timer, View.GONE)
            views.setViewVisibility(R.id.widget_live_static, View.VISIBLE)
            views.setTextViewText(
                R.id.widget_live_static,
                if (finished) context.getString(R.string.widget_live_done_value) else clock(session.remainingSec),
            )
        }
        return true
    }

    fun clock(seconds: Int): String {
        val safe = seconds.coerceAtLeast(0)
        return String.format(java.util.Locale.ROOT, "%02d:%02d", safe / 60, safe % 60)
    }
}
