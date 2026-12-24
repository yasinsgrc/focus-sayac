package com.app.odaq.live

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.time.Instant

/**
 * Kilit ekranindaki Duraklat / Devam'in faz hesabi. Kayit bicimi Dart'in
 * `_encodePhase`i ile ayni olmak ZORUNDA: uygulama one gelince ayni kaydi
 * okuyup durumuna esitliyor. org.json Android'in; Robolectric kosucusu sart.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class FocusPhaseMathTest {

    private val start = Instant.parse("2026-12-24T10:00:00.000Z").toEpochMilli()

    /** Dart'in yazdigi bicim - mikro saniyeli ISO dahil. */
    private val running = """
        {"type":"focusRunning","sessionId":7,"examId":null,
         "startedAtUtc":"2026-12-24T10:00:00.000123Z","plannedDurationSec":1500,"cyclePosition":2}
    """.trimIndent()

    @Test
    fun `calisan odak duraklatilinca kalan sure yazilir, kimlik korunur`() {
        val now = start + 600_000L // 10 dk sonra
        val paused = JSONObject(FocusPhaseMath.pause(running, now)!!)
        assertEquals("focusPaused", paused.getString("type"))
        assertEquals(900, paused.getInt("remainingAtPauseSec"))
        assertEquals(7, paused.getInt("sessionId"))
        assertEquals(2, paused.getInt("cyclePosition"))
        assertTrue(paused.isNull("examId"))
    }

    @Test
    fun `devam baslangici kalan sure tam o anda kalacak sekilde kaydirir`() {
        val pauseAt = start + 600_000L
        val paused = FocusPhaseMath.pause(running, pauseAt)!!
        val resumeAt = pauseAt + 3_600_000L // bir saat sonra
        val resumed = FocusPhaseMath.parse(FocusPhaseMath.resume(paused, resumeAt))!!
        assertTrue(resumed.running)
        assertEquals(900, resumed.remainingSec(resumeAt))
        assertEquals(resumeAt + 900_000L, resumed.endAtMillis())
        assertTrue(!JSONObject(FocusPhaseMath.resume(paused, resumeAt)!!).has("remainingAtPauseSec"))
    }

    @Test
    fun `yanlis fazda eylem kaydi degistirmez`() {
        assertNull(FocusPhaseMath.resume(running, start))
        val paused = FocusPhaseMath.pause(running, start)!!
        assertNull(FocusPhaseMath.pause(paused, start))
        val brk = """{"type":"breakRunning","sessionId":1,"isLong":false,
            "startedAtUtc":"2026-12-24T10:00:00.000Z","plannedDurationSec":300,"cyclePosition":1,"extensionsUsed":0}"""
        assertNull(FocusPhaseMath.parse(brk))
        assertNull(FocusPhaseMath.parse("bozuk"))
        assertNull(FocusPhaseMath.parse(null))
    }

    @Test
    fun `kalan sure asla negatif degil ve saat bicimi iki basamakli`() {
        val phase = FocusPhaseMath.parse(running)!!
        assertEquals(0, phase.remainingSec(start + 2_000_000L))
        assertEquals("05:07", FocusPhaseMath.clock(307))
        assertEquals("00:00", FocusPhaseMath.clock(-4))
    }
}
