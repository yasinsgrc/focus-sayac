import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/ads/interstitial_manager.dart';
import '../../services/notifications/notification_service.dart';
import '../../services/storage/app_database.dart';
import '../../services/storage/storage_enums.dart';
import '../../services/storage/storage_providers.dart';
import '../badges/badge_providers.dart';
import '../celebration/session_celebration.dart';
import '../exams/exam_providers.dart';
import '../flame/flame_tier.dart';
import '../review/app_review_service.dart';
import '../stats/weekly_summary.dart';
import '../streak/comeback_status.dart';
import '../streak/streak_calculator.dart';
import '../subjects/subject_catalog.dart';
import 'pomodoro_math.dart';
import 'pomodoro_phase.dart';
import 'pomodoro_stats_providers.dart';

/// Kalıcı faz kaydının `SharedPreferences` anahtarı — SPEC.md DoD "Uygulama
/// öldürülüp açıldığında aktif seans kurtarılıyor" gereği.
const String kPomodoroPhasePrefsKey = 'pomodoro_active_phase_v1';

/// Kilit ekranındaki "Bitir" düğmesinin bıraktığı an (ISO-8601, UTC).
/// Yerel alıcı (`FocusActionReceiver.kt`) veritabanına dokunamıyor; seansı
/// [PomodoroController.syncExternalChanges] bu anla kapatıyor.
const String kPomodoroExternalStopPrefsKey = 'pomodoro_external_stop_v1';

/// Molada en fazla kaç kez "5 dk ekle" kullanılabilir (SPEC.md Ekran 09).
const int kMaxBreakExtensions = 2;

/// Onboarding'in bitişinde açılan **ilk** seansın süresi (dakika).
///
/// Ayardaki 25 dakika değil: alışkanlık, ilk seans o oturumda **tamamlanırsa**
/// kuruluyor. Uygulamayı yeni kurmuş birinden 25 dakika istemek, ilk seansın
/// yarıda kalma olasılığını baştan yüksek tutuyordu. Sonraki tüm seanslar yine
/// `AppSettings.focusMinutes` süresinde (`startFocus()` argümansız çağrılır).
///
/// Ekran 01 bu sayıyı metninde de söylüyor (`onboardingFirstSessionNote`), yani
/// kullanıcı 05:00'ı sürpriz olarak görmüyor.
const int kFirstSessionMinutes = 5;

final NotifierProvider<PomodoroController, PomodoroPhase> pomodoroControllerProvider =
    NotifierProvider<PomodoroController, PomodoroPhase>(PomodoroController.new);

/// Pomodoro durum makinesinin tek sahibi — SPEC.md §5.2. Faz geçişlerini
/// yönetir, her geçişte `PomodoroSessionDao`'ya yazar ve aktif fazı
/// `SharedPreferences`'a yansıtır (soğuk başlangıç kurtarması için).
///
/// Zaman her zaman `phaseRemaining`/`phaseProgress` ile `startedAtUtc`'den
/// hesaplanır (SPEC §5.1) — bu sınıf hiçbir yerde azalan bir sayaç tutmaz.
/// Ekranlar canlı saniye görüntüsü için kendi yerel `Timer.periodic`'ini
/// tutar (Ekran 02'nin Faz 4'te kurduğu kalıpla aynı) ve her tikte bu
/// controller'ın [tick] metodunu çağırır; bu metot yalnızca "tamamlandı mı"
/// kontrolü yapar, ekranın kendi görsel yenilemesi ekranın sorumluluğudur.
class PomodoroController extends Notifier<PomodoroPhase> {
  DateTime? _lastCheckedNowUtc;
  bool _ticking = false;

  @override
  PomodoroPhase build() {
    final PomodoroPhase restored = _restoreFromPrefs() ?? const PomodoroPhase.idle();
    _lastCheckedNowUtc = DateTime.now().toUtc();
    // Uygulama kapalıyken kilit ekranından bitirilmiş bir seans: satır ilk
    // fırsatta kapatılıyor (build senkron, yazım değil).
    if (_prefs.containsKey(kPomodoroExternalStopPrefsKey)) {
      Future<void>.microtask(syncExternalChanges);
    } else if (restored is PomodoroFocusRunning || restored is PomodoroFocusPaused) {
      // Güncelleme ya da yeniden başlatma bildirimi siler; kurtarılan seans
      // kilit ekranından kaybolmasın (R13).
      Future<void>.microtask(() => _repostOngoing(restored));
    }
    return restored;
  }

  SharedPreferences get _prefs => ref.read(sharedPreferencesProvider);

  NotificationService get _notifications => ref.read(notificationServiceProvider);

  PomodoroPhase? _restoreFromPrefs() {
    final String? raw = _prefs.getString(kPomodoroPhasePrefsKey);
    if (raw == null) return null;
    try {
      final Map<String, Object?> json = jsonDecode(raw) as Map<String, Object?>;
      return _decodePhase(json);
    } catch (_) {
      // Bozuk/eski biçimli kayıt uygulamayı açtırmamalı: burada yutulmayan
      // her hata `build()` içinde patlar. `FormatException`'ın yanı sıra
      // eksik/yanlış tipteki alanlar `_decodePhase`'de `TypeError` fırlatır.
      return null;
    }
  }

  Future<void> _persist() async {
    final Map<String, Object?>? json = _encodePhase(state);
    if (json == null) {
      await _prefs.remove(kPomodoroPhasePrefsKey);
    } else {
      await _prefs.setString(kPomodoroPhasePrefsKey, jsonEncode(json));
    }
  }

  Future<void> _clearPersisted() => _prefs.remove(kPomodoroPhasePrefsKey);

  Future<bool> _hapticEnabled() async {
    final AppSettingsTableData settings = await ref.read(appSettingsDaoProvider).getSettings();
    return settings.hapticEnabled;
  }

  Future<void> _haptic() async {
    if (await _hapticEnabled()) {
      unawaited(HapticFeedback.mediumImpact());
    }
  }

  /// Ekran 02'nin "… DAKİKA ODAKLAN" butonu (süre `settings.focusMinutes`).
  /// Yalnızca `idle`'dan çağrılabilir.
  ///
  /// [minutesOverride] yalnızca onboarding'in bitirdiği ilk seans için veriliyor
  /// ([kFirstSessionMinutes]); ayarı **yazmıyor**, sadece bu seansın süresini
  /// belirliyor. Diğer tüm çağıranlar (Ekran 02 butonu, Hızlı Odak widget'ı)
  /// argümansız çağırıp ayardaki süreyi kullanıyor.
  Future<void> startFocus({int? minutesOverride}) async {
    if (state is! PomodoroIdle) return;
    final AppSettingsTableData settings = await ref.read(appSettingsDaoProvider).getSettings();
    final int focusMinutes = minutesOverride ?? settings.focusMinutes;
    final Exam? exam = ref.read(activeExamProvider).value;
    final TodayFocusStats stats = ref.read(todayFocusStatsProvider);
    final int completedInCycle = stats.completedCount % 4;
    final int cyclePosition = completedInCycle + 1;
    final DateTime startedAt = DateTime.now().toUtc();
    final int plannedSec = focusMinutes * 60;
    // Ders (ROADMAP madde 30): ayardaki seçim aktif sınavın katalogunda
    // doğrulanıyor. Sınav değiştikten sonra kalmış bir anahtar burada `null`a
    // düşüyor — seans yanlış bir derse değil, dersiz yazılıyor.
    //
    // Hızlı Odak widget'ı ve onboarding'in ilk seansı da bu yoldan geçiyor:
    // ikisi de `startFocus()` çağırdığı için ders seçiliyse onlarda da yazılıyor.
    //
    // Katalogu belirleyen sınav, yukarıdaki `exam` **olmayabilir**: o değer
    // `activeExamProvider` akışından geliyor ve soğuk başlangıçta (widget'tan
    // açılan seans, ekran hiç kurulmadan) henüz yayın yapmamış olabiliyor.
    // O anda katalog genel listeye düşer ve geçerli bir ders sessizce
    // kaybolurdu; bu yüzden ders seçiliyken sınav DAO'dan okunuyor. Seçim yokken
    // fazladan sorgu da yok.
    String? subjectKey;
    if (settings.activeSubjectKey != null) {
      final Exam? subjectExam = exam ?? await ref.read(examDaoProvider).getActiveExam();
      subjectKey = resolveActiveSubject(
        settings.activeSubjectKey,
        subjectsForExam(subjectExam?.presetKey),
      );
    }
    final int sessionId = await ref.read(pomodoroSessionDaoProvider).startSession(
          examId: exam?.id,
          type: SessionType.focus,
          startedAt: startedAt,
          plannedDurationSec: plannedSec,
          subjectKey: subjectKey,
        );
    state = PomodoroPhase.focusRunning(
      sessionId: sessionId,
      examId: exam?.id,
      startedAtUtc: startedAt,
      plannedDurationSec: plannedSec,
      cyclePosition: cyclePosition,
    );
    _lastCheckedNowUtc = startedAt;
    await _persist();
    final int breakMinutes =
        isLongBreakFor(cyclePosition) ? settings.longBreakMinutes : settings.shortBreakMinutes;
    // Kilit ekranı bildirimi **önce**: alarm kurulumu cihaza göre
    // başarısız olabiliyor ve görünen bildirimi de götürmemeli (R16).
    await _notifications.showOngoingFocus(
      cyclePosition: cyclePosition,
      endAtUtc: startedAt.add(Duration(seconds: plannedSec)),
      focusMinutes: focusMinutes,
      breakMinutes: breakMinutes,
    );
    await _notifications.scheduleFocusSessionEnd(
      endAtUtc: startedAt.add(Duration(seconds: plannedSec)),
      // Bildirim metni bu seansın gerçek süresini söylemeli, ayardakini değil:
      // ilk seansta ikisi farklı (bkz. [kFirstSessionMinutes]).
      focusMinutes: focusMinutes,
      breakMinutes: breakMinutes,
    );
    await _haptic();
  }

  /// Oynat/duraklat düğmesi — yalnızca odak fazında var (Ekran 03).
  Future<void> togglePause() async {
    final PomodoroPhase current = state;
    if (current is PomodoroFocusRunning) {
      final DateTime now = DateTime.now().toUtc();
      final Duration remaining = phaseRemaining(
        startedAtUtc: current.startedAtUtc,
        plannedDurationSec: current.plannedDurationSec,
        nowUtc: now,
      );
      state = PomodoroPhase.focusPaused(
        sessionId: current.sessionId,
        examId: current.examId,
        startedAtUtc: current.startedAtUtc,
        plannedDurationSec: current.plannedDurationSec,
        cyclePosition: current.cyclePosition,
        remainingAtPause: remaining,
      );
      await _persist();
      await _notifications.cancelFocusSessionEnd();
      // Duraklatılan seans kilit ekranından kaybolmuyor: kalan süre ve
      // "Devam" düğmesiyle kalıyor (DECISIONS R12).
      final AppSettingsTableData settings = await ref.read(appSettingsDaoProvider).getSettings();
      await _notifications.showPausedFocus(
        cyclePosition: current.cyclePosition,
        focusMinutes: current.plannedDurationSec ~/ 60,
        breakMinutes: isLongBreakFor(current.cyclePosition) ? settings.longBreakMinutes : settings.shortBreakMinutes,
      );
      await _haptic();
      return;
    }
    if (current is PomodoroFocusPaused) {
      final DateTime now = DateTime.now().toUtc();
      final DateTime virtualStart = resumeVirtualStart(
        nowUtc: now,
        plannedDurationSec: current.plannedDurationSec,
        remainingAtPause: current.remainingAtPause,
      );
      state = PomodoroPhase.focusRunning(
        sessionId: current.sessionId,
        examId: current.examId,
        startedAtUtc: virtualStart,
        plannedDurationSec: current.plannedDurationSec,
        cyclePosition: current.cyclePosition,
      );
      _lastCheckedNowUtc = now;
      await _persist();
      final AppSettingsTableData settings = await ref.read(appSettingsDaoProvider).getSettings();
      final int breakMinutes = isLongBreakFor(current.cyclePosition)
          ? settings.longBreakMinutes
          : settings.shortBreakMinutes;
      await _notifications.scheduleFocusSessionEnd(
        endAtUtc: virtualStart.add(Duration(seconds: current.plannedDurationSec)),
        focusMinutes: current.plannedDurationSec ~/ 60,
        breakMinutes: breakMinutes,
      );
      await _notifications.showOngoingFocus(
        cyclePosition: current.cyclePosition,
        endAtUtc: virtualStart.add(Duration(seconds: current.plannedDurationSec)),
        focusMinutes: current.plannedDurationSec ~/ 60,
        breakMinutes: breakMinutes,
      );
      await _haptic();
    }
  }

  /// Bildirim izni seans **sürerken** verildiğinde kilit ekranındaki sayacı
  /// hemen çizer; bir sonraki duraklat/devam'ı beklemez (R16).
  Future<void> repostOngoing() => _repostOngoing(state);

  Future<void> _repostOngoing(PomodoroPhase phase) async {
    final AppSettingsTableData settings = await ref.read(appSettingsDaoProvider).getSettings();
    switch (phase) {
      case final PomodoroFocusRunning r:
        await _notifications.showOngoingFocus(
          cyclePosition: r.cyclePosition,
          endAtUtc: r.startedAtUtc.add(Duration(seconds: r.plannedDurationSec)),
          focusMinutes: r.plannedDurationSec ~/ 60,
          breakMinutes: isLongBreakFor(r.cyclePosition) ? settings.longBreakMinutes : settings.shortBreakMinutes,
        );
      case final PomodoroFocusPaused p:
        await _notifications.showPausedFocus(
          cyclePosition: p.cyclePosition,
          focusMinutes: p.plannedDurationSec ~/ 60,
          breakMinutes: isLongBreakFor(p.cyclePosition) ? settings.longBreakMinutes : settings.shortBreakMinutes,
        );
      default:
        break;
    }
  }

  /// Kilit ekranındaki Duraklat / Devam / Bitir düğmeleri faz kaydını
  /// uygulamanın dışında değiştiriyor (`FocusActionReceiver.kt`). Uygulama
  /// öne geldiğinde bu metot kaydı yeniden okuyup durumu ona eşitliyor;
  /// "Bitir" bırakılmışsa seansı o anla, tamamlanmamış olarak kapatıyor.
  ///
  /// `reload()` şart: `SharedPreferences` değerleri bellekte önbellekliyor ve
  /// yerel tarafın yazdığını kendiliğinden görmüyor.
  Future<void> syncExternalChanges() async {
    await _prefs.reload();
    final String? stopRaw = _prefs.getString(kPomodoroExternalStopPrefsKey);
    if (stopRaw != null) {
      await _prefs.remove(kPomodoroExternalStopPrefsKey);
      final PomodoroPhase persisted = _restoreFromPrefs() ?? state;
      if (persisted is PomodoroFocusRunning || persisted is PomodoroFocusPaused) {
        state = persisted;
        await cancelFocusSession(endedAtUtc: DateTime.tryParse(stopRaw)?.toUtc());
      }
      return;
    }
    final PomodoroPhase? persisted = _restoreFromPrefs();
    if (persisted == null || persisted == state) return;
    // Yalnızca odak ↔ odak geçişleri dışarıdan gelebilir (Duraklat / Devam);
    // başka bir fark uygulamanın kendi yazımıdır ve ezilmemeli.
    final bool externalFocusChange = (persisted is PomodoroFocusRunning || persisted is PomodoroFocusPaused) &&
        (state is PomodoroFocusRunning || state is PomodoroFocusPaused);
    if (!externalFocusChange) return;
    state = persisted;
    _lastCheckedNowUtc = DateTime.now().toUtc();
  }

  /// Ekran 03'ün "X" düğmesi → Ekran 10 onayından sonra çağrılır. Seans
  /// `completed = false` ile kapanır; rozet/seri sayılmaz (SPEC Ekran 10).
  Future<void> cancelFocusSession({DateTime? endedAtUtc}) async {
    final PomodoroPhase current = state;
    final int? sessionId = switch (current) {
      final PomodoroFocusRunning r => r.sessionId,
      final PomodoroFocusPaused p => p.sessionId,
      _ => null,
    };
    if (sessionId == null) return;
    await ref.read(pomodoroSessionDaoProvider).finishSession(
          id: sessionId,
          completed: false,
          endedAt: endedAtUtc ?? DateTime.now().toUtc(),
        );
    state = const PomodoroPhase.idle();
    await _clearPersisted();
    await _notifications.cancelFocusSessionEnd();
    await _notifications.cancelOngoingFocus();
    await _haptic();
  }

  /// Ekran 09'un "ODAĞA DÖN" düğmesi — molayı erken bitirir ve geri sayım
  /// ekranına döner (SPEC durum diyagramı: `breakCompleted → idle`; erken
  /// bitirme de aynı hedefe gider, yalnızca beklemeden).
  Future<void> endBreakEarly() async {
    final PomodoroPhase current = state;
    if (current is! PomodoroBreakRunning) return;
    await ref.read(pomodoroSessionDaoProvider).finishSession(
          id: current.sessionId,
          completed: false,
          endedAt: DateTime.now().toUtc(),
        );
    state = const PomodoroPhase.idle();
    await _clearPersisted();
    await _notifications.cancelBreakEnd();
    await _haptic();
  }

  /// Ekran 09'un "5 dk ekle" düğmesi — molada en fazla [kMaxBreakExtensions]
  /// kez kullanılabilir (SPEC.md Ekran 09). Mola bitiş bildirimi de yeni
  /// bitiş anına taşınır; aksi hâlde uzatılan mola eski (artık yanlış) anda
  /// haber verirdi.
  Future<void> extendBreak() async {
    final PomodoroPhase current = state;
    if (current is! PomodoroBreakRunning) return;
    if (current.extensionsUsed >= kMaxBreakExtensions) return;
    await ref.read(pomodoroSessionDaoProvider).incrementBreakExtension(current.sessionId);
    final PomodoroBreakRunning extended = current.copyWith(
      plannedDurationSec: current.plannedDurationSec + (5 * 60),
      extensionsUsed: current.extensionsUsed + 1,
    );
    state = extended;
    await _persist();
    await _scheduleBreakEndFor(extended);
  }

  Future<void> _scheduleBreakEndFor(PomodoroBreakRunning b) async {
    await _notifications.scheduleBreakEnd(
      endAtUtc: b.startedAtUtc.add(Duration(seconds: b.plannedDurationSec)),
      breakMinutes: b.plannedDurationSec ~/ 60,
    );
  }

  /// Ekranın yerel saniye tikleyicisinin her çağırdığı kontrol noktası:
  /// tamamlanmayı ve cihaz saati geri alma anomalisini yakalar.
  ///
  /// Tikleyici uygulama arka plandayken duruyor (Ekran 03) ve uygulama
  /// öldürülüp açıldığında hiç çalışmamış oluyor; bu yüzden tek bir tik
  /// gecikmeli gelebilir ve o aralıkta birden fazla fazın süresi dolmuş
  /// olabilir. Dolan fazlar burada sırayla, her biri kendi **planlanan bitiş
  /// anıyla** kapatılır — tikin geldiği anla değil. Böylece geç dönmek ne
  /// `completedAt`'i bozar ne de molayı sıfırdan, tam süreyle başlatır.
  Future<void> tick() async {
    // Gecikmeli bir yakalama tiki birkaç DB yazımı sürebiliyor; bu sırada
    // gelen bir sonraki saniye tiki aynı fazı ikinci kez tamamlamamalı.
    if (_ticking) return;
    _ticking = true;
    try {
      final DateTime now = DateTime.now().toUtc();
      final DateTime? last = _lastCheckedNowUtc;
      final PomodoroPhase current = state;
      final bool isRunningPhase = current is PomodoroFocusRunning || current is PomodoroBreakRunning;

      if (isRunningPhase && last != null && now.isBefore(last)) {
        // Cihaz saati geriye alındı: SPEC §5.1 — seans anında "tamamlanmış"
        // sayılmaz, completed=false ile kapatılır (bir sonraki now() okuması
        // ile tutarlı bir taban oluşturmak için de idle'a dönülür).
        _lastCheckedNowUtc = now;
        await _forceCancelForClockRollback(current, now);
        return;
      }
      _lastCheckedNowUtc = now;

      // Zincir en fazla iki geçiş sürer (odak → mola → idle): her adım ya
      // fazı tamamlayıp durumu ilerletir ya da döngüden çıkar.
      while (true) {
        final PomodoroPhase phase = state;
        switch (phase) {
          case final PomodoroFocusRunning r:
            final DateTime endsAtUtc = r.startedAtUtc.add(Duration(seconds: r.plannedDurationSec));
            if (now.isBefore(endsAtUtc)) return;
            await _completeFocus(r, endsAtUtc);
          case final PomodoroBreakRunning b:
            final DateTime endsAtUtc = b.startedAtUtc.add(Duration(seconds: b.plannedDurationSec));
            if (now.isBefore(endsAtUtc)) return;
            await _completeBreak(b, endsAtUtc);
          case PomodoroIdle _:
          case PomodoroFocusPaused _:
            return;
        }
      }
    } finally {
      _ticking = false;
    }
  }

  Future<void> _forceCancelForClockRollback(PomodoroPhase current, DateTime now) async {
    final int? sessionId = switch (current) {
      final PomodoroFocusRunning r => r.sessionId,
      final PomodoroBreakRunning b => b.sessionId,
      _ => null,
    };
    if (sessionId != null) {
      await ref.read(pomodoroSessionDaoProvider).finishSession(
            id: sessionId,
            completed: false,
            endedAt: now,
          );
    }
    if (current is PomodoroFocusRunning) {
      await _notifications.cancelFocusSessionEnd();
      await _notifications.cancelOngoingFocus();
    } else if (current is PomodoroBreakRunning) {
      await _notifications.cancelBreakEnd();
    }
    state = const PomodoroPhase.idle();
    await _clearPersisted();
  }

  /// [endedAtUtc] odağın **planlanan bitiş anı**dır, tikin geldiği an değil
  /// (bkz. [tick]): mola da tam o andan itibaren başlatılır, aksi hâlde geç
  /// gelen bir tik molayı baştan ve tam süreyle kurardı.
  Future<void> _completeFocus(PomodoroFocusRunning r, DateTime endedAtUtc) async {
    await ref.read(pomodoroSessionDaoProvider).finishSession(
          id: r.sessionId,
          completed: true,
          endedAt: endedAtUtc,
        );
    await _notifications.cancelFocusSessionEnd();
    await _notifications.cancelOngoingFocus();
    final bool isLong = isLongBreakFor(r.cyclePosition);
    final AppSettingsTableData settings = await ref.read(appSettingsDaoProvider).getSettings();
    final int breakSec = (isLong ? settings.longBreakMinutes : settings.shortBreakMinutes) * 60;
    final int breakSessionId = await ref.read(pomodoroSessionDaoProvider).startSession(
          examId: r.examId,
          type: isLong ? SessionType.longBreak : SessionType.shortBreak,
          startedAt: endedAtUtc,
          plannedDurationSec: breakSec,
        );
    final PomodoroBreakRunning breakPhase = PomodoroBreakRunning(
      sessionId: breakSessionId,
      examId: r.examId,
      isLong: isLong,
      startedAtUtc: endedAtUtc,
      plannedDurationSec: breakSec,
      cyclePosition: r.cyclePosition,
      extensionsUsed: 0,
    );
    state = breakPhase;
    await _persist();
    // Molanın bitişi de zamanlanır: ekranın tikleyicisi arka planda durduğu
    // için (Ekran 03) molada telefonu bırakan kullanıcıyı uyandıracak tek
    // şey bu. Faz kapanışı yine dönüşteki yakalama tikinde, planlanan bitiş
    // anıyla yapılıyor (bkz. [tick]).
    await _scheduleBreakEndFor(breakPhase);
    await _notifications.rescheduleStreakRiskReminder(completedToday: true, streak: ref.read(streakProvider));
    final Set<String> unlockedBadges =
        await ref.read(badgeUnlockServiceProvider).evaluateAfterFocusCompletion();
    // Tamamlanmış odak geçmişi iki iş için de gerekiyor (haftalık özet +
    // seri eşiği); tek sorguyla okunup ikisine de veriliyor. Akış
    // (`allSessionsProvider`) yerine DAO: bu satır henüz yazıldığı için akış
    // bir tik geride olabilir ve eşik kutlaması bir gün şaşardı.
    final List<PomodoroSession> completedFocus =
        await ref.read(pomodoroSessionDaoProvider).getAllCompletedFocusSessions();
    await _rescheduleWeeklySummary(completedFocus, settings.weeklyGoalMinutes);
    await _rescheduleComebackReminder(completedFocus);
    await _offerCelebration(unlockedBadges, completedFocus);
    await _haptic();
    // Interstitial burada **değil**: yol haritası madde 25 ile mola
    // başlangıcından döngü kapanışına ([_completeBreak]) alındı. Molanın ilk
    // saniyesi ürünün korumayı vaat ettiği andı ve tam ekran bir reklam onu
    // kesiyordu; kutlamanın (rozet/seri) sunulduğu an da burası, yani reklam
    // hem molayı hem kutlamayı aynı anda basıyordu. Burada yalnızca
    // **yükleniyor** (inceleme H2): kapanışta yüklemek reklamı yeni odak
    // ekranının üstüne düşürebiliyordu.
    await ref.read(interstitialManagerProvider).preloadForCycleEnd();
  }

  /// Haftalık kapanışı hedef pazarın penceresiyle yeniden kurar. Her odak
  /// tamamlanışında çağrılıyor: odak yalnızca uygulama içinde birikebildiği
  /// için bildirimdeki sayı böylece hiç bayatlamıyor (bkz.
  /// [NotificationService.rescheduleWeeklySummary]).
  ///
  /// [goalMinutes] çağıranın elindeki ayardan geliyor ([_completeFocus] onu
  /// mola süresi için zaten okumuş): hedef de bildirimin sayıları kadar taze
  /// olsun diye, ikinci bir sorgu açmadan (ROADMAP madde 42).
  Future<void> _rescheduleWeeklySummary(List<PomodoroSession> completedFocus, int goalMinutes) async {
    final DateTime sendAtUtc = nextWeeklySummaryUtc(DateTime.now().toUtc());
    final WeeklySummary summary = calculateWeeklySummary(
      sessions: completedFocus,
      weekEndDayKey: weeklySummaryWindowEnd(sendAtUtc),
    );
    await _notifications.rescheduleWeeklySummary(
      sendAtUtc: sendAtUtc,
      seconds: summary.seconds,
      previousSeconds: summary.previousSeconds,
      // Kolon dakika tutuyor (`tables.dart`), hedefin geri kalanı saniye konuşuyor.
      goalSeconds: goalMinutes * 60,
    );
  }

  /// Dönüş bildirimini ileriye yeniden kurar (ROADMAP madde 26). Her odak
  /// tamamlanışında çağrılıyor: yokluk sayacı bu anla sıfırlandığı için hedef
  /// an da üç gün ileri kayıyor.
  Future<void> _rescheduleComebackReminder(List<PomodoroSession> completedFocus) async {
    final ComebackStatus comeback = calculateComebackStatus(
      completedFocusStartedAtUtc:
          completedFocus.map((PomodoroSession s) => s.startedAt).toList(growable: false),
      nowUtc: DateTime.now().toUtc(),
    );
    await _notifications.rescheduleComebackReminder(
      reminderAtUtc: comeback.reminderAtUtc,
      cumulativeFocusSeconds: _cumulativeFocusSeconds(completedFocus),
    );
  }

  /// `focus_stats.dart`'ın `cumulativeSeconds` kuralıyla birebir aynı:
  /// tamamlanan seans planlanan süresini tam çalışmıştır. İki çağıranı var
  /// (dönüş bildirimi ve kademe kutlaması) ve ikisinin aynı sayıyı görmesi
  /// şart — kademe eşiği bildirimdekinden farklı bir toplamdan hesaplansaydı
  /// bildirimin söylediği kademe ile kutlanan kademe ayrışırdı.
  static int _cumulativeFocusSeconds(List<PomodoroSession> completedFocus) =>
      completedFocus.fold<int>(0, (int sum, PomodoroSession s) => sum + s.plannedDurationSec);

  /// Kutlamayı `sessionCelebrationProvider`a bırakır.
  ///
  /// Eskiden "bir kutlama sunuldu mu" bilgisini döndürüyordu; interstitial
  /// artık aynı anda tetiklenmediği için (madde 25) o dönüş değerinin tek
  /// tüketicisi kalmadı.
  ///
  /// Sıra **rozet → kademe → seri** (ROADMAP madde 34). Üçü aynı anda
  /// düşebiliyor (7. günde "Haftalık Seri" rozeti ile 7 günlük seri eşiği;
  /// K4/K6/K7/K9 ise 10/50/100/250 saatlik rozetlerle birebir aynı eşikte) ve
  /// dialogları üst üste açmak kutlamayı kesintiye çevirirdi.
  ///
  /// Rozetin kademenin de önüne geçmesi bilinçli: saat rozetleri **yalnızca** o
  /// anda kutlanabilir, kademenin görünür ödülü ise kalıcı — alev o andan sonra
  /// her ekranda büyümüş duruyor ve Ekran 04'ün kahraman kartı onu adıyla
  /// söylüyor. Çakışan seansta rozet aynı kazanımı (kümülatif saati) zaten
  /// kutluyor, yani kutlamasız kalan bir an yok.
  Future<void> _offerCelebration(
    Set<String> unlockedBadges,
    List<PomodoroSession> completedFocus,
  ) async {
    // Kademe, gösterilsin ya da gösterilmesin **her hâlde** işaretleniyor: aynı
    // kademede kalındığı sürece her seans yeniden aday olurdu ve rozetin yuttuğu
    // kutlama bir sonraki seansta, artık atlanmamış bir kademe için açılırdı.
    final FlameTierCelebration? tierCelebration = await _consumeFlameTierCelebration(completedFocus);

    if (unlockedBadges.isNotEmpty) {
      ref.read(sessionCelebrationProvider.notifier).offer(
            BadgeCelebration(unlockedBadges.toList(growable: false)),
          );
      return;
    }

    if (tierCelebration != null) {
      ref.read(sessionCelebrationProvider.notifier).offer(tierCelebration);
      return;
    }

    final int days = calculateStreak(
      completedFocusStartedAtUtc:
          completedFocus.map((PomodoroSession s) => s.startedAt).toList(growable: false),
      nowUtc: DateTime.now().toUtc(),
    );
    final int? milestone = streakMilestoneToCelebrate(
      days: days,
      lastCelebrated: _prefs.getInt(kCelebratedStreakMilestonePrefsKey) ?? 0,
    );
    if (milestone == null) return;
    // Eşik, dialog gösterilmeden **önce** işaretleniyor: kullanıcı kutlamayı
    // kapatmadan uygulamayı öldürse bile aynı eşik bir daha açılmıyor. Kaçırılan
    // bir kutlama, her seans sonunda tekrar eden bir kutlamadan iyi.
    await _prefs.setInt(kCelebratedStreakMilestonePrefsKey, milestone);
    ref.read(sessionCelebrationProvider.notifier).offer(StreakCelebration(days: days));
  }

  /// Bu tamamlanışta kademe atlandıysa kutlamasını üretir, atlanmadıysa `null`.
  ///
  /// "Consume": işareti **okuyup hemen ilerletiyor**, yani çağrı bir kez bir
  /// kademe döndürdükten sonra aynı kademe için bir daha hiç dönmüyor. Seri
  /// eşiğindeki gerekçenin aynısı: kutlama kapatılmadan uygulama öldürülse bile
  /// aynı kademe tekrar açılmamalı — kaçırılan bir kutlama, her seans sonunda
  /// tekrar eden bir kutlamadan iyi.
  Future<FlameTierCelebration?> _consumeFlameTierCelebration(
    List<PomodoroSession> completedFocus,
  ) async {
    final FlameTier tier = flameTierFor(_cumulativeFocusSeconds(completedFocus)).tier;
    final int? index = flameTierToCelebrate(
      tierIndex: tier.index,
      lastCelebrated: _prefs.getInt(kCelebratedFlameTierPrefsKey) ?? 1,
    );
    if (index == null) return null;
    await _prefs.setInt(kCelebratedFlameTierPrefsKey, index);
    return FlameTierCelebration(tier: tier);
  }

  /// [endedAtUtc] molanın **planlanan bitiş anı**dır — bkz. [_completeFocus].
  Future<void> _completeBreak(PomodoroBreakRunning b, DateTime endedAtUtc) async {
    await ref.read(pomodoroSessionDaoProvider).finishSession(
          id: b.sessionId,
          completed: true,
          endedAt: endedAtUtc,
        );
    state = const PomodoroPhase.idle();
    await _clearPersisted();
    // Mola zaten dolduğu için bildirim ya atıldı ya da bu tik ona yetişti;
    // her iki durumda da bekleyen/duran kaydı temizle.
    await _notifications.cancelBreakEnd();
    // SPEC.md Ekran 07: değerlendirme istemi 3. tamamlanan seanstan sonra bir
    // kez. Tetikleme noktası burası — döngü kapandı, ekranda süren bir sayaç
    // yok; eşiği ve "bir kez" bayrağını servis kendi kontrol ediyor.
    final bool reviewRequested = await ref.read(appReviewServiceProvider).requestIfEligible();
    // SPEC.md §7.2: interstitial de burada (madde 25'te mola başlangıcından
    // taşındı). Kurallar (3'te 1, 180 sn, uzak bayrak, premium/onay kapısı)
    // `InterstitialManager`da; burada yalnızca an veriliyor.
    //
    // Sıra önemli: değerlendirme istemi **önce** soruluyor ve çıktıysa reklam
    // bastırılıyor. İkisi de tam 3. tamamlanan odak seansında düşüyor, yani
    // bu çakışma istisna değil kural — ve bir kez sorulabilen değerlendirme
    // istemi, üç seansta bir tekrar gelecek reklamdan önceliklidir.
    await ref.read(interstitialManagerProvider).maybeShowOnCycleComplete(
          otherPromptShown: reviewRequested,
          canShowNow: () => state is PomodoroIdle,
        );
    await _haptic();
  }
}

Map<String, Object?>? _encodePhase(PomodoroPhase phase) {
  return switch (phase) {
    PomodoroIdle _ => null,
    final PomodoroFocusRunning r => <String, Object?>{
        'type': 'focusRunning',
        'sessionId': r.sessionId,
        'examId': r.examId,
        'startedAtUtc': r.startedAtUtc.toIso8601String(),
        'plannedDurationSec': r.plannedDurationSec,
        'cyclePosition': r.cyclePosition,
      },
    final PomodoroFocusPaused p => <String, Object?>{
        'type': 'focusPaused',
        'sessionId': p.sessionId,
        'examId': p.examId,
        'startedAtUtc': p.startedAtUtc.toIso8601String(),
        'plannedDurationSec': p.plannedDurationSec,
        'cyclePosition': p.cyclePosition,
        'remainingAtPauseSec': p.remainingAtPause.inSeconds,
      },
    final PomodoroBreakRunning b => <String, Object?>{
        'type': 'breakRunning',
        'sessionId': b.sessionId,
        'examId': b.examId,
        'isLong': b.isLong,
        'startedAtUtc': b.startedAtUtc.toIso8601String(),
        'plannedDurationSec': b.plannedDurationSec,
        'cyclePosition': b.cyclePosition,
        'extensionsUsed': b.extensionsUsed,
      },
  };
}

PomodoroPhase? _decodePhase(Map<String, Object?> json) {
  final String? type = json['type'] as String?;
  switch (type) {
    case 'focusRunning':
      return PomodoroPhase.focusRunning(
        sessionId: json['sessionId']! as int,
        examId: json['examId'] as int?,
        startedAtUtc: DateTime.parse(json['startedAtUtc']! as String),
        plannedDurationSec: json['plannedDurationSec']! as int,
        cyclePosition: json['cyclePosition']! as int,
      );
    case 'focusPaused':
      return PomodoroPhase.focusPaused(
        sessionId: json['sessionId']! as int,
        examId: json['examId'] as int?,
        startedAtUtc: DateTime.parse(json['startedAtUtc']! as String),
        plannedDurationSec: json['plannedDurationSec']! as int,
        cyclePosition: json['cyclePosition']! as int,
        remainingAtPause: Duration(seconds: json['remainingAtPauseSec']! as int),
      );
    case 'breakRunning':
      return PomodoroPhase.breakRunning(
        sessionId: json['sessionId']! as int,
        examId: json['examId'] as int?,
        isLong: json['isLong']! as bool,
        startedAtUtc: DateTime.parse(json['startedAtUtc']! as String),
        plannedDurationSec: json['plannedDurationSec']! as int,
        cyclePosition: json['cyclePosition']! as int,
        extensionsUsed: json['extensionsUsed']! as int,
      );
    default:
      return null;
  }
}
