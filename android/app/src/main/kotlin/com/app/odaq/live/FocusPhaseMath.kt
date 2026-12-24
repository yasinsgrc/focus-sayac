package com.app.odaq.live

import org.json.JSONObject
import java.time.Instant
import kotlin.math.max

/**
 * Kilit ekranindaki Duraklat / Devam dugmelerinin saf faz hesabi.
 *
 * `lib/domain/pomodoro/pomodoro_controller.dart` icindeki `_encodePhase`
 * bicimini birebir okur ve yazar: uygulama one geldiginde Dart tarafi ayni
 * kaydi `SharedPreferences`tan geri okuyup durumunu ona esitliyor
 * (`PomodoroController.syncExternalChanges`). Iki tarafin ayni formulu
 * kullanmasi sart - kalan sure her zaman `startedAtUtc`den hesaplaniyor
 * (SPEC 5.1), ayri bir sayac yok.
 *
 * Android'e bagimli tek sey org.json; Robolectric olmadan da test ediliyor.
 */
object FocusPhaseMath {

    const val TYPE_RUNNING = "focusRunning"
    const val TYPE_PAUSED = "focusPaused"

    data class Phase(
        val type: String,
        val cyclePosition: Int,
        val startedAtMillis: Long,
        val plannedDurationSec: Int,
        /** Yalnizca duraklatilmis fazda anlamli. */
        val remainingAtPauseSec: Int,
    ) {
        val running: Boolean get() = type == TYPE_RUNNING
        val paused: Boolean get() = type == TYPE_PAUSED

        fun endAtMillis(): Long = startedAtMillis + plannedDurationSec * 1000L

        /** Seansin dolulugu 0..1 - odak halkasi ve ilerleme cubugu. */
        fun progress(nowMillis: Long): Float {
            if (plannedDurationSec <= 0) return 0f
            return (1f - remainingSec(nowMillis).toFloat() / plannedDurationSec).coerceIn(0f, 1f)
        }

        /** Dart `phaseRemaining` ile ayni: asla negatif degil. */
        fun remainingSec(nowMillis: Long): Int = when {
            paused -> remainingAtPauseSec
            else -> max(0L, (endAtMillis() - nowMillis + 999L) / 1000L).toInt()
        }
    }

    /** Odak disindaki fazlar (mola, bozuk kayit) icin `null`. */
    fun parse(raw: String?): Phase? {
        if (raw.isNullOrBlank()) return null
        return try {
            val json = JSONObject(raw)
            val type = json.optString("type")
            if (type != TYPE_RUNNING && type != TYPE_PAUSED) return null
            Phase(
                type = type,
                cyclePosition = json.getInt("cyclePosition"),
                startedAtMillis = Instant.parse(json.getString("startedAtUtc")).toEpochMilli(),
                plannedDurationSec = json.getInt("plannedDurationSec"),
                remainingAtPauseSec = json.optInt("remainingAtPauseSec", 0),
            )
        } catch (_: Exception) {
            null
        }
    }

    /**
     * Calisan odagi duraklatir. Kalan sure tam saniyeye YUKARI yuvarlaniyor:
     * Dart'in `Duration.inSeconds` asagi yuvarlamasiyla ayni sayiyi verseydik
     * her duraklat/devam bir saniye calardi; yukari yuvarlama kullanicinin
     * aleyhine degil.
     */
    fun pause(raw: String, nowMillis: Long): String? {
        val phase = parse(raw) ?: return null
        if (!phase.running) return null
        val json = JSONObject(raw)
        json.put("type", TYPE_PAUSED)
        json.put("remainingAtPauseSec", phase.remainingSec(nowMillis))
        return json.toString()
    }

    /**
     * Duraklatilmis odagi surdurur. Dart'taki `resumeVirtualStart` ile ayni:
     * baslangic, kalan sure tam o anda kalacak sekilde geriye kaydiriliyor.
     */
    fun resume(raw: String, nowMillis: Long): String? {
        val phase = parse(raw) ?: return null
        if (!phase.paused) return null
        val virtualStart = nowMillis - (phase.plannedDurationSec - phase.remainingAtPauseSec) * 1000L
        val json = JSONObject(raw)
        json.put("type", TYPE_RUNNING)
        json.remove("remainingAtPauseSec")
        json.put("startedAtUtc", Instant.ofEpochMilli(virtualStart).toString())
        return json.toString()
    }

    /** "12:05" - kalan sure, dakika:saniye. Saat basamagi odakta gerekmiyor. */
    fun clock(seconds: Int): String {
        val safe = max(0, seconds)
        return String.format(java.util.Locale.ROOT, "%02d:%02d", safe / 60, safe % 60)
    }
}
