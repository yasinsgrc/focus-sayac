package com.app.odaq.widget

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Widget'larin canli seans alanlari (DECISIONS R12). Saf fonksiyonlar;
 * Robolectric gerekmiyor.
 */
class LiveSessionTest {

    private val now = 1_800_000_000_000L

    private fun session(phase: String, end: Long = 0L, remaining: Int = 0) =
        FocusWidgetSnapshot.Session(
            phase = phase,
            endUtcMillis = end,
            remainingSec = remaining,
            plannedSec = 1500,
            cyclePosition = 2,
        )

    @Test
    fun `calisan odak kronometreyle sayar, ilerleme kalandan`() {
        val s = session(FocusWidgetSnapshot.Session.PHASE_FOCUS_RUNNING, end = now + 750_000L)
        assertTrue(s.counting(now))
        assertEquals(750, s.remainingSec(now))
        assertEquals(0.5f, s.progress(now), 0.001f)
    }

    @Test
    fun `duraklatilmis odak saymaz, kalan sabit`() {
        val s = session(FocusWidgetSnapshot.Session.PHASE_FOCUS_PAUSED, remaining = 300)
        assertFalse(s.counting(now))
        assertEquals(300, s.remainingSec(now + 999_999L))
        assertTrue(s.isFocus)
    }

    @Test
    fun `bitisi gecen seans eksiye dusmez`() {
        val s = session(FocusWidgetSnapshot.Session.PHASE_FOCUS_RUNNING, end = now - 5_000L)
        assertFalse(s.counting(now))
        assertEquals(0, s.remainingSec(now))
        assertEquals(1f, s.progress(now), 0.0001f)
    }

    @Test
    fun `saat bicimi iki basamakli`() {
        assertEquals("12:05", LiveSessionBinder.clock(725))
        assertEquals("00:00", LiveSessionBinder.clock(-3))
    }

    @Test
    fun `bos seans aktif degil`() {
        assertFalse(FocusWidgetSnapshot.Session.IDLE.isActive)
    }
}
