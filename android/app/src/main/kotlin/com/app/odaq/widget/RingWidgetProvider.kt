package com.app.odaq.widget

import android.view.View
import android.widget.RemoteViews
import com.app.odaq.R

/**
 * Halka widget (2x2) - kac gun kaldi sorusunun en kisa cevabi.
 * Govde tek bitmap; altta sinav adi.
 */
class RingWidgetProvider : BaseFocusWidgetProvider() {

    override val layoutId: Int = R.layout.widget_ring
    override val rootId: Int = R.id.widget_ring_root

    override fun bind(render: WidgetRenderContext, views: RemoteViews) {
        val session = render.snapshot.session
        if (session.isActive) {
            // Seans surerken govde odak ekraninin halkasi + alevi; altta canli
            // sayac. Sinav adi ve aliskanlik satiri yer acmak icin gizleniyor.
            views.setImageViewBitmap(
                R.id.widget_ring_image,
                SessionRingRenderer.render(
                    context = render.context,
                    sizePx = render.px(RING_SIZE_DP),
                    progress = session.progress(render.nowMillis),
                    mode = sessionRingMode(session),
                ),
            )
            views.setContentDescription(
                R.id.widget_ring_image,
                render.context.getString(R.string.widget_live_ring_label),
            )
            LiveSessionBinder.bind(render, views, centered = true)
            views.setViewVisibility(R.id.widget_ring_exam, View.GONE)
            views.setViewVisibility(R.id.widget_ring_habit, View.GONE)
            return
        }
        LiveSessionBinder.bind(render, views, centered = true)
        views.setViewVisibility(R.id.widget_ring_exam, View.VISIBLE)
        views.setViewVisibility(R.id.widget_ring_habit, View.VISIBLE)
        views.setContentDescription(
            R.id.widget_ring_image,
            render.context.getString(R.string.widget_ring_label),
        )
        views.setImageViewBitmap(
            R.id.widget_ring_image,
            RingRenderer.render(
                context = render.context,
                sizePx = render.px(RING_SIZE_DP),
                progressRatio = render.ratio,
                accentColor = render.accent,
                centerText = render.dayText(),
                labelText = render.statusLabel(),
                muted = render.muted,
                todayRatio = render.todayRatio,
                habitColor = render.palette.mint,
                effortRatio = render.effortRatio,
                effortColor = render.effortColor,
            ),
        )
        views.setTextViewText(R.id.widget_ring_exam, render.examLine())
        views.setTextColor(
            R.id.widget_ring_exam,
            if (render.muted) render.palette.neutral500 else render.palette.neutral300,
        )
        views.setTextViewText(R.id.widget_ring_habit, render.habitLine())
    }

    private companion object {
        /**
         * Bitmap her zaman sabit dp cizilip ImageView icinde olceklenir.
         * RemoteViews islem sinirinda (yaklasik 1 MB) kalmak icin cozunurluk
         * ekran yogunlugundan bagimsiz tutuluyor.
         */
        const val RING_SIZE_DP = 104f
    }
}
