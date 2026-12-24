package com.app.odaq.widget

import android.content.SharedPreferences
import android.graphics.Color
import kotlin.math.max

/**
 * Dart'in `HomeWidgetSnapshot`'inin Kotlin tarafindaki okuyucusu. Anahtarlar
 * `lib/domain/widgets/home_widget_snapshot.dart` ile birebir ayni.
 *
 * Kalan gun ve oran BURADA hesaplanir, Dart'tan okunmaz: uygulama gunlerce
 * acilmasa bile widget dogru sayiyi gosterir.
 */
data class FocusWidgetSnapshot(
    val hasActiveExam: Boolean,
    val examName: String,
    val examSubtitle: String,
    val targetUtcMillis: Long,
    val accentColor: Int?,
    val streak: Int,
    val todayMinutes: Int,
    /**
     * Bugun tamamlanan pomodoro sayisi. Dakikadan turetilemez: odak suresi
     * ayardan geliyor ve kullanici onu degistirebiliyor, yani "dakika / 25"
     * yanlis sayi verirdi.
     */
    val todayPomodoros: Int,
    val weeklyMinutes: List<Int>,
    val sessionActive: Boolean,
    /** Tum zamanlarin tamamlanmis odak suresi (saniye) - mesale widget'inin girdisi. */
    val cumulativeFocusSeconds: Int,
    /**
     * Haftalik hedef (saniye); 0 = hedef kapali. Dart'taki
     * `WeeklyGoalProgress.goalSeconds`in ikizi.
     */
    val weeklyGoalSeconds: Int,
    /**
     * Hedefin penceresinde tamamlanmis odak suresi (saniye) -
     * `WeeklyGoalProgress.focusedSeconds`. [weeklyMinutes]'in toplami DEGIL:
     * o liste gun basina `saniye / 60` tasiyor ve tam dakika olmayan bir
     * seansta widget ile Ekran 02 farkli bir yay cizerdi.
     */
    val weeklyFocusedSeconds: Int,
    /**
     * Suren seans - `WidgetSession` (Dart) ile ayni anahtarlar. Kilit
     * ekranindan Duraklat / Devam yerel taraftan da yaziyor.
     */
    val session: Session = Session.IDLE,
) {
    data class Session(
        val phase: String,
        val endUtcMillis: Long,
        val remainingSec: Int,
        val plannedSec: Int,
        val cyclePosition: Int,
    ) {
        val isFocusRunning: Boolean get() = phase == PHASE_FOCUS_RUNNING
        val isPaused: Boolean get() = phase == PHASE_FOCUS_PAUSED
        val isBreak: Boolean get() = phase == PHASE_BREAK_RUNNING
        val isFocus: Boolean get() = isFocusRunning || isPaused
        val isActive: Boolean get() = isFocus || isBreak

        /** Sayan fazda sistem kronometresinin bitis ani; duraklatilmissa yok. */
        fun counting(nowMillis: Long): Boolean =
            (isFocusRunning || isBreak) && endUtcMillis > nowMillis

        fun remainingSec(nowMillis: Long): Int = when {
            isPaused -> remainingSec
            endUtcMillis > nowMillis -> ((endUtcMillis - nowMillis + 999L) / 1000L).toInt()
            else -> 0
        }

        /** Halkanin dolulugu 0..1 - Ekran 03'teki `phaseProgress` ile ayni. */
        fun progress(nowMillis: Long): Float {
            if (plannedSec <= 0) return 0f
            return (1f - remainingSec(nowMillis).toFloat() / plannedSec).coerceIn(0f, 1f)
        }

        companion object {
            const val PHASE_IDLE = "idle"
            const val PHASE_FOCUS_RUNNING = "focusRunning"
            const val PHASE_FOCUS_PAUSED = "focusPaused"
            const val PHASE_BREAK_RUNNING = "breakRunning"
            val IDLE = Session(PHASE_IDLE, 0L, 0, 0, 0)
        }
    }

    enum class State { NO_EXAM, COUNTING, TODAY, EXPIRED }

    /** Sayac asla negatife dusmez - Dart'taki `remainingDuration` ile ayni kural. */
    fun remainingMillis(nowMillis: Long): Long = max(0L, targetUtcMillis - nowMillis)

    fun daysLeft(nowMillis: Long): Int = (remainingMillis(nowMillis) / DAY_MS).toInt()

    /** Gun artigindan kalan tam saat - Serit widget'inin ikinci sayisi. */
    fun hoursLeft(nowMillis: Long): Int =
        ((remainingMillis(nowMillis) % DAY_MS) / HOUR_MS).toInt()

    /**
     * `lib/domain/countdown/countdown_math.dart` ile birebir ayni formul:
     * `clamp(1 - days/400, 0.06, 1)`.
     */
    fun progressRatio(nowMillis: Long): Float =
        (1f - daysLeft(nowMillis) / 400f).coerceIn(0.06f, 1f)

    /**
     * Haftalik hedefin dolulugu (0..1), hedef kapaliyken `null` - halka
     * widgetinin emek yayi (ROADMAP madde 41).
     *
     * `0f` DEGIL `null`: bos bir yay "hedefinin %0'indasin" derdi, oysa
     * kullanicinin koydugu bir hedef yok. `CountdownRingPainter.effortRatio`in
     * ayni karari.
     */
    fun weeklyEffortRatio(): Float? {
        if (weeklyGoalSeconds <= 0) return null
        return (weeklyFocusedSeconds.toFloat() / weeklyGoalSeconds).coerceIn(0f, 1f)
    }

    /**
     * Sinir DAHIL: hedefi tam karsilayan hafta tamamlanmis sayiliyor
     * (`WeeklyGoalProgress.isReached` ile ayni kural). Oranin kendisinden
     * okunamaz - oran 1.0'da kirpili.
     */
    fun weeklyGoalReached(): Boolean =
        weeklyGoalSeconds > 0 && weeklyFocusedSeconds >= weeklyGoalSeconds

    fun state(nowMillis: Long): State = when {
        !hasActiveExam -> State.NO_EXAM
        targetUtcMillis <= nowMillis -> State.EXPIRED
        daysLeft(nowMillis) == 0 -> State.TODAY
        else -> State.COUNTING
    }

    companion object {
        private const val DAY_MS = 86_400_000L
        private const val HOUR_MS = 3_600_000L
        const val WEEKLY_LENGTH = 7

        /**
         * [widgetData] home_widget eklentisinin paylasilan tercihleri -
         * HomeWidgetProvider.onUpdate tarafindan hazir veriliyor.
         */
        fun load(widgetData: SharedPreferences): FocusWidgetSnapshot {
            // prefs.all uzerinden okunuyor cunku Dart int degeri platform
            // kanalindan Integer ya da Long olarak gelebiliyor (32 bite
            // sigip sigmadigina gore). Number uzerinden coerce etmek ikisini
            // de guvenle karsiliyor; getInt/getLong biri icin
            // ClassCastException atardi.
            val all: Map<String, Any?> = widgetData.all

            return FocusWidgetSnapshot(
                hasActiveExam = all.bool("hasActiveExam"),
                examName = all.str("examName"),
                examSubtitle = all.str("examSubtitle"),
                targetUtcMillis = all.long("targetUtcMillis"),
                accentColor = parseColorOrNull(all.str("accentHex")),
                streak = all.int("streak"),
                todayMinutes = all.int("todayMinutes"),
                todayPomodoros = all.int("todayPomodoros"),
                weeklyMinutes = parseWeekly(all.str("weeklyMinutes")),
                sessionActive = all.bool("sessionActive"),
                cumulativeFocusSeconds = all.int("cumulativeFocusSeconds"),
                weeklyGoalSeconds = all.int("weeklyGoalSeconds"),
                weeklyFocusedSeconds = all.int("weeklyFocusedSeconds"),
                session = Session(
                    // Eski surumun anlik goruntusunde alan yok: "aktif" bayragi
                    // varsa en azindan odak sayilsin, kronometre cizilmesin.
                    phase = all.str("sessionPhase").ifBlank {
                        if (all.bool("sessionActive")) Session.PHASE_FOCUS_PAUSED else Session.PHASE_IDLE
                    },
                    endUtcMillis = all.long("sessionEndUtcMillis"),
                    remainingSec = all.int("sessionRemainingSec"),
                    plannedSec = all.int("sessionPlannedSec"),
                    cyclePosition = all.int("sessionCycle"),
                ),
            )
        }

        private fun parseColorOrNull(hex: String): Int? = try {
            if (hex.isBlank()) null else Color.parseColor(hex)
        } catch (_: IllegalArgumentException) {
            // Bozuk hex widget'i cizilmez yapmamali; cagiran notr renge duser.
            null
        }

        /** Her zaman 7 elemana normalize edilir - cizici sabit uzunluk bekler. */
        private fun parseWeekly(raw: String): List<Int> {
            val parsed = raw.split(',').mapNotNull { it.trim().toIntOrNull() }
            return List(WEEKLY_LENGTH) { index ->
                val offset = parsed.size - WEEKLY_LENGTH + index
                if (offset in parsed.indices) parsed[offset] else 0
            }
        }

        private fun Map<String, Any?>.str(key: String): String = this[key] as? String ?: ""
        private fun Map<String, Any?>.bool(key: String): Boolean = this[key] as? Boolean ?: false
        private fun Map<String, Any?>.int(key: String): Int = (this[key] as? Number)?.toInt() ?: 0
        private fun Map<String, Any?>.long(key: String): Long = (this[key] as? Number)?.toLong() ?: 0L
    }
}
