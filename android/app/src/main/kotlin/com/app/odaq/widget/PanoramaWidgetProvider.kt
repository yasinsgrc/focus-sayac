package com.app.odaq.widget

import android.view.View
import android.widget.RemoteViews
import com.app.odaq.R

/**
 * Panorama widget (4x2) - halka, sinav tarihi, seri ve haftalik sutunlar
 * tek kartta. Ana ekranda tek widget isteyenler icin butun hikaye.
 */
class PanoramaWidgetProvider : BaseFocusWidgetProvider() {

    override val layoutId: Int = R.layout.widget_panorama
    override val rootId: Int = R.id.widget_panorama_root

    override fun bind(render: WidgetRenderContext, views: RemoteViews) {
        val session = render.snapshot.session
        views.setImageViewBitmap(
            R.id.widget_panorama_ring,
            if (session.isActive) {
                // Seans surerken halka odak ekraninin halkasi (R12).
                SessionRingRenderer.render(
                    context = render.context,
                    sizePx = render.px(RING_SIZE_DP),
                    progress = session.progress(render.nowMillis),
                    mode = sessionRingMode(session),
                )
            } else RingRenderer.render(
                context = render.context,
                sizePx = render.px(RING_SIZE_DP),
                progressRatio = render.ratio,
                accentColor = render.accent,
                centerText = render.dayText(),
                labelText = render.statusLabel(),
                muted = render.muted,
                // Panoramanin halkasi da gunun dongusunu tasiyor: kart zaten
                // seriyi ve haftalik sutunlari gosteriyor, "bugun" eksik olan
                // tek parcaydi.
                todayRatio = render.todayRatio,
                habitColor = render.palette.mint,
                // Emek yayi burada da var (ROADMAP madde 41): halka ayni
                // halka. Panoramada `null` gecmek, tam da bu maddenin
                // kapattigi ayrismayi -ayni halka iki yuzeyde iki farkli sey-
                // widget'larin arasinda yeniden kurardi.
                effortRatio = render.effortRatio,
                effortColor = render.effortColor,
            ),
        )
        views.setTextViewText(R.id.widget_panorama_name, render.examLine())
        views.setTextViewText(R.id.widget_panorama_date, render.examDateLine())
        val live = LiveSessionBinder.bind(render, views, centered = false)
        views.setViewVisibility(R.id.widget_panorama_date, if (live) View.GONE else View.VISIBLE)
        views.setTextViewText(R.id.widget_panorama_streak, render.streakLine())
        views.setImageViewBitmap(
            R.id.widget_panorama_spark,
            SparkRenderer.render(
                context = render.context,
                widthPx = render.px(SPARK_WIDTH_DP),
                heightPx = render.px(SPARK_HEIGHT_DP),
                values = render.snapshot.weeklyMinutes,
                accentColor = render.palette.ember,
            ),
        )
    }

    private companion object {
        const val RING_SIZE_DP = 84f
        const val SPARK_WIDTH_DP = 140f
        const val SPARK_HEIGHT_DP = 22f
    }
}
