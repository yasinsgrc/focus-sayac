package com.app.odaq.widget

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Tazeleme ani, gosterilen sayinin degistigi ana denk gelmeli - DECISIONS R14.
 */
class RefreshSchedulerTest {

    // 12 Eylul 2027 07:15 UTC = 10:15 TSI (KPSS).
    private val target = 1_820_733_300_000L

    private fun snapshot(
        hasExam: Boolean = true,
        session: FocusWidgetSnapshot.Session = FocusWidgetSnapshot.Session.IDLE,
    ) = FocusWidgetSnapshot(
        hasActiveExam = hasExam,
        examName = "KPSS",
        examSubtitle = "",
        targetUtcMillis = if (hasExam) target else 0L,
        accentColor = null,
        streak = 0,
        todayMinutes = 0,
        todayPomodoros = 0,
        weeklyMinutes = List(FocusWidgetSnapshot.WEEKLY_LENGTH) { 0 },
        sessionActive = false,
        cumulativeFocusSeconds = 0,
        weeklyGoalSeconds = 0,
        weeklyFocusedSeconds = 0,
        session = session,
    )

    @Test
    fun `gun dusunce tazeleme bir saniye sonra`() {
        // Sinava 261 gun + 5 dakika: sayi 5 dakika sonra 260 olacak.
        val now = target - 261 * DAY - 5 * MINUTE
        val exam = snapshot()
        val next = RefreshScheduler.nextRefreshMillis(exam, now)

        assertEquals(now + 5 * MINUTE + 1_000L, next)
        assertEquals(261, exam.daysLeft(now))
        assertEquals(260, exam.daysLeft(next))
    }

    @Test
    fun `tazeleme aninda her zaman yeni saat gorunur ve hedef ileridedir`() {
        val exam = snapshot()
        for (offset in 0L until 26 * HOUR step 7 * MINUTE + 13_000L) {
            val now = target - 30 * DAY + offset
            val next = RefreshScheduler.nextRefreshMillis(exam, now)
            assertTrue(next > now)
            assertTrue(next - now <= HOUR + 1_000L)
            assertTrue(exam.remainingMillis(next) / HOUR < exam.remainingMillis(now) / HOUR)
        }
    }

    @Test
    fun `sinav yokken ya da gecmisken saat basi`() {
        val now = target + 20 * MINUTE
        val nextHour = now - now % HOUR + HOUR
        assertEquals(nextHour, RefreshScheduler.nextRefreshMillis(snapshot(hasExam = false), now))
        assertEquals(nextHour, RefreshScheduler.nextRefreshMillis(snapshot(), now))
    }

    @Test
    fun `seans sayarken dakika basi, bitise yakinsa bitis`() {
        val now = target - 10 * DAY + 20_000L
        fun running(end: Long) = snapshot(
            session = FocusWidgetSnapshot.Session("focusRunning", end, 0, 1500, 1),
        )
        val nextMinute = now - now % MINUTE + MINUTE
        assertEquals(nextMinute, RefreshScheduler.nextRefreshMillis(running(now + 20 * MINUTE), now))
        assertEquals(now + 6_000L, RefreshScheduler.nextRefreshMillis(running(now + 5_000L), now))
    }

    private companion object {
        const val MINUTE = 60_000L
        const val HOUR = 3_600_000L
        const val DAY = 86_400_000L
    }
}
