package com.app.odaq.widget

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader

/**
 * Kademe alevini cizer - lib/core/widgets/flame_widget.dart icindeki
 * _FlameShape mantiginin widget olcegine indirilmis hali.
 *
 * Seans ekseni burada YOK: widget suren seansi gostermiyor, kimligi
 * gosteriyor. Alev her zaman kademenin dinlenme halinde.
 */
object FlameRenderer {

    // Dart tarafindaki _darkBody duraklari. Alevin gradyani dekoratif ve kendi
    // kutusunda duruyor; Dart'taki `_lightBody` duzeltmesi METIN kontrasti
    // icindi, burada karsiligi yok.
    private const val BODY_ROOT = 0xFF7A2F0C.toInt()
    private const val BODY_MID = 0xFFFFB03A.toInt()
    private const val BODY_TIP = 0xFFFFF3D8.toInt()
    private const val CORE = 0xFFFFFAF0.toInt()
    private const val EMBER = 0xFFCC5A10.toInt()
    private const val INNER_ROOT = 0xFFE5640F.toInt()
    private const val INNER_MID = 0xFFFF9A2E.toInt()
    private const val INNER_TIP = 0x00FFC566

    fun render(
        context: Context,
        widthPx: Int,
        heightPx: Int,
        tier: FlameTier,
    ): Bitmap {
        val bitmap = Bitmap.createBitmap(widthPx, heightPx, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)

        // Dart'taki 64x98 kutunun oranlari korunuyor; kademe olcegi kutunun
        // icinde uygulaniyor (Transform.scale'in karsiligi).
        val bodyHeight = heightPx * tier.scale
        val bodyWidth = bodyHeight * (44f / 86f)
        val centerX = widthPx / 2f
        val bottom = heightPx.toFloat()
        val top = bottom - bodyHeight

        if (tier.haloOpacity > 0f) {
            val haloY = bottom - bodyHeight * 0.45f
            val haloR = bodyHeight * 0.75f
            paint.shader = RadialGradient(
                centerX,
                haloY,
                haloR,
                withAlpha(BODY_MID, (tier.haloOpacity * 255).toInt()),
                Color.TRANSPARENT,
                Shader.TileMode.CLAMP,
            )
            canvas.drawCircle(centerX, haloY, haloR, paint)
            paint.shader = null
        }

        if (tier.emberBase) {
            paint.color = withAlpha(EMBER, 0xB3)
            val emberWidth = bodyWidth * 0.92f
            val emberHeight = bodyHeight * 0.11f
            canvas.drawOval(
                RectF(centerX - emberWidth / 2f, bottom - emberHeight, centerX + emberWidth / 2f, bottom),
                paint,
            )
        }

        drawTongues(canvas, paint, centerX, bottom, bodyWidth, bodyHeight)

        // Ic cekirdek - govdenin icinde kaldigi icin her iki temada da ayni.
        paint.color = withAlpha(CORE, 0xF2)
        val coreWidth = bodyWidth * (18f / 44f)
        val coreHeight = bodyHeight * (46f / 86f)
        val coreBottom = bottom - bodyHeight * 0.14f
        canvas.drawRoundRect(
            RectF(centerX - coreWidth / 2f, coreBottom - coreHeight, centerX + coreWidth / 2f, coreBottom),
            coreWidth / 2f,
            coreHeight * 0.4f,
            paint,
        )

        return bitmap
    }

    /**
     * Alev silueti - `flame_widget.dart` icindeki `_FlameBodyPainter`in birebir
     * portu (dis dil + ic sicak dil). Odak ekraninin alevi ile widget'inki ayni
     * kontur: eskiden burada yuvarlak koseli bir dikdortgen vardi.
     *
     * [bottom] kutunun tabani, [bodyWidth] x [bodyHeight] kutunun olcusu.
     */
    fun drawTongues(
        canvas: Canvas,
        paint: Paint,
        centerX: Float,
        bottom: Float,
        bodyWidth: Float,
        bodyHeight: Float,
    ) {
        val left = centerX - bodyWidth / 2f
        val top = bottom - bodyHeight
        paint.shader = LinearGradient(
            centerX, bottom, centerX, top,
            intArrayOf(BODY_ROOT, BODY_MID, BODY_TIP),
            floatArrayOf(0f, 0.56f, 1f),
            Shader.TileMode.CLAMP,
        )
        canvas.drawPath(tongue(left, top, bodyWidth, bodyHeight, inset = 0f, lean = -0.06f), paint)
        paint.shader = LinearGradient(
            centerX, bottom, centerX, top,
            intArrayOf(INNER_ROOT, INNER_MID, INNER_TIP),
            floatArrayOf(0f, 0.55f, 1f),
            Shader.TileMode.CLAMP,
        )
        canvas.drawPath(tongue(left, top, bodyWidth, bodyHeight, inset = 0.2f, lean = 0.04f), paint)
        paint.shader = null
    }

    private fun tongue(left: Float, top: Float, w: Float, h: Float, inset: Float, lean: Float): Path {
        fun x(v: Float) = left + w * (inset + v * (1 - 2 * inset))
        fun y(v: Float) = top + h * (inset * 1.6f + v * (1 - inset * 1.6f))
        return Path().apply {
            moveTo(x(0.5f), y(1f))
            cubicTo(x(0.06f), y(1f), x(-0.02f), y(0.66f), x(0.16f), y(0.44f))
            cubicTo(x(0.28f), y(0.29f), x(0.3f + lean), y(0.17f), x(0.47f + lean), y(0f))
            cubicTo(x(0.6f + lean), y(0.18f), x(0.95f), y(0.36f), x(0.94f), y(0.66f))
            cubicTo(x(0.93f), y(0.88f), x(0.76f), y(1f), x(0.5f), y(1f))
            close()
        }
    }

    private fun withAlpha(color: Int, alpha: Int): Int =
        Color.argb(alpha, Color.red(color), Color.green(color), Color.blue(color))
}
