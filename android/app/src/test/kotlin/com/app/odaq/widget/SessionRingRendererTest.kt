package com.app.odaq.widget

import android.graphics.Color
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** Seans halkasinin cizim yolu - centikler, ilerleme ve ortadaki alev. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
@GraphicsMode(GraphicsMode.Mode.NATIVE)
class SessionRingRendererTest {

    private val context = ApplicationProvider.getApplicationContext<android.content.Context>()

    @Test
    fun `odak halkasi centik, yay ve alev ciziyor`() {
        val size = 300
        val bitmap = SessionRingRenderer.render(context, size, 0.25f, SessionRingRenderer.Mode.FOCUS)
        assertEquals(size, bitmap.width)
        // Ortada alev var.
        assertTrue(Color.alpha(bitmap.getPixel(size / 2, size / 2 + 10)) > 0x80)
        // 12 yonundeki buyuk centik gecildi (ilerleme > 0): dolu.
        val scale = size / 330f
        val tickY = (size / 2f - 150f * scale).toInt()
        assertTrue(Color.alpha(bitmap.getPixel(size / 2, tickY)) > 0x40)
        // Halkanin ic bosluk bandi (alev ile iz arasi) bos: bantlanan hale yok.
        val gapX = (size / 2f + 110f * scale).toInt()
        assertEquals(0, Color.alpha(bitmap.getPixel(gapX, size / 2)))
    }

    @Test
    fun `uc kip de cizilebiliyor`() {
        SessionRingRenderer.Mode.values().forEach { mode ->
            val bitmap = SessionRingRenderer.render(context, 120, 0.6f, mode)
            assertTrue(mode.name, Color.alpha(bitmap.getPixel(60, 64)) > 0)
        }
    }
}
