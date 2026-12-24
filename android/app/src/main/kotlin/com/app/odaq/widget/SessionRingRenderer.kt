package com.app.odaq.widget

import android.content.Context
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import kotlin.math.cos
import kotlin.math.sin

/**
 * Seans surerken halka widget'inin govdesi - Ekran 03'un `SessionRingPainter`
 * portu (DECISIONS R12): 60 dakika centigi, gecilenler kozle boyanmis;
 * gradyanli ilerleme yayi ve parlayan uc; ortada odak ekranindaki alev.
 *
 * Bitmap durgun: ilerleme cizim anindaki deger. Kalan saniye widget'in
 * altindaki kronometrede akiyor, halka ise RefreshScheduler'in seans boyunca
 * kurdugu dakikalik (uyandirmayan) tazelemeyle ilerliyor.
 */
object SessionRingRenderer {

    private const val VIEW_BOX = 330f
    private const val TRACK_RADIUS = 135f
    private const val TRACK_STROKE = 10f
    private const val TICK_COUNT = 60
    private const val TICK_INNER = 146f
    private const val TICK_OUTER_MINOR = 151f
    private const val TICK_OUTER_MAJOR = 156f
    private const val HEAD_CORE = 0xFFFFF3D8.toInt()

    enum class Mode { FOCUS, PAUSED, BREAK }

    fun render(context: Context, sizePx: Int, progress: Float, mode: Mode): Bitmap {
        val bitmap = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val palette = FocusPalette(context)
        val dark = (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
            Configuration.UI_MODE_NIGHT_YES
        val scale = sizePx / VIEW_BOX
        val cx = sizePx / 2f
        val cy = sizePx / 2f
        val clamped = progress.coerceIn(0f, 1f)

        val tickTone = when (mode) {
            Mode.FOCUS -> palette.ember
            Mode.BREAK -> palette.mint
            Mode.PAUSED -> palette.neutral500
        }
        val tick = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeCap = Paint.Cap.ROUND
        }
        for (i in 0 until TICK_COUNT) {
            val major = i % 5 == 0
            val passed = i.toFloat() / TICK_COUNT < clamped
            val angle = -Math.PI / 2 + i.toDouble() / TICK_COUNT * 2 * Math.PI
            val dx = cos(angle).toFloat()
            val dy = sin(angle).toFloat()
            tick.color = if (passed) tickTone else if (major) palette.fillSubtle else palette.hairline
            tick.strokeWidth = (if (major) 2.2f else 1.4f) * scale
            val outer = if (major) TICK_OUTER_MAJOR else TICK_OUTER_MINOR
            canvas.drawLine(
                cx + dx * TICK_INNER * scale, cy + dy * TICK_INNER * scale,
                cx + dx * outer * scale, cy + dy * outer * scale,
                tick,
            )
        }

        val radius = TRACK_RADIUS * scale
        canvas.drawCircle(
            cx, cy, radius,
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = palette.hairline
                style = Paint.Style.STROKE
                strokeWidth = TRACK_STROKE * scale
            },
        )

        val rect = RectF(cx - radius, cy - radius, cx + radius, cy + radius)
        val arc = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = TRACK_STROKE * scale
            strokeCap = Paint.Cap.ROUND
        }
        val gradient = gradientFor(mode, dark, palette)
        if (gradient == null) {
            arc.color = palette.neutral700
        } else {
            // Dart: Alignment.bottomLeft -> topRight.
            arc.shader = LinearGradient(
                rect.left, rect.bottom, rect.right, rect.top,
                gradient, floatArrayOf(0f, if (mode == Mode.BREAK) 0.7f else 0.62f, 1f),
                Shader.TileMode.CLAMP,
            )
        }
        if (clamped > 0f) canvas.drawArc(rect, -90f, 360f * clamped, false, arc)

        if (mode == Mode.FOCUS && clamped > 0f && clamped < 1f) {
            val a = -Math.PI / 2 + 2 * Math.PI * clamped
            val tx = cx + cos(a).toFloat() * radius
            val ty = cy + sin(a).toFloat() * radius
            val halo = 22f * scale
            canvas.drawCircle(
                tx, ty, halo,
                Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    shader = RadialGradient(
                        tx, ty, halo,
                        withAlpha(palette.ember, 0x8C), withAlpha(palette.ember, 0),
                        Shader.TileMode.CLAMP,
                    )
                },
            )
            canvas.drawCircle(tx, ty, 3.6f * scale, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = HEAD_CORE })
        }

        // Ortadaki alev: odak ekranindaki silueti, halkanin icine oturan
        // olcekte. Duraklatilmisken soluk (Ekran 03: "Mesale soldu").
        val flameHeight = 150f * scale
        val flameWidth = flameHeight * (44f / 86f)
        val flamePaint = Paint(Paint.ANTI_ALIAS_FLAG)
        val layer = canvas.saveLayerAlpha(
            0f, 0f, sizePx.toFloat(), sizePx.toFloat(),
            if (mode == Mode.PAUSED) 0x73 else 0xFF,
        )
        FlameRenderer.drawTongues(canvas, flamePaint, cx, cy + flameHeight * 0.55f, flameWidth, flameHeight)
        canvas.restoreToCount(layer)
        return bitmap
    }

    private fun gradientFor(mode: Mode, dark: Boolean, palette: FocusPalette): IntArray? = when (mode) {
        Mode.PAUSED -> null
        Mode.FOCUS -> if (dark) {
            intArrayOf(0xFF8A4F14.toInt(), 0xFFFFB03A.toInt(), 0xFFFFF1D0.toInt())
        } else {
            intArrayOf(palette.emberDim, 0xFFF0A32E.toInt(), palette.ember)
        }
        Mode.BREAK -> if (dark) {
            intArrayOf(0xFF0D3A31.toInt(), 0xFF4FE0B4.toInt(), 0xFFD6FFF2.toInt())
        } else {
            intArrayOf(palette.mintDeep, 0xFF3FC79E.toInt(), palette.mint)
        }
    }

    private fun withAlpha(color: Int, alpha: Int): Int =
        Color.argb(alpha, Color.red(color), Color.green(color), Color.blue(color))
}
