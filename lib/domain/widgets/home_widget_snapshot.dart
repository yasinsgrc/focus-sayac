import 'dart:ui' show Color;

/// Ana ekran widget'larının tek veri sözleşmesi. Saf model — IO yok, platform
/// yok; `HomeWidgetService` bunu paylaşılan `SharedPreferences`e yazar,
/// Kotlin tarafı (`FocusWidgetSnapshot.kt`) aynı anahtarlarla okur.
///
/// **Kalan gün burada yok, bilinçli olarak.** Yazılan şey hedef zaman
/// damgasıdır; gün/saat/oran her çizimde Kotlin tarafında yeniden hesaplanır.
/// Aksi hâlde uygulama birkaç gün açılmadığında widget bayat bir sayı
/// gösterirdi.
class HomeWidgetSnapshot {
  const HomeWidgetSnapshot({
    required this.examName,
    required this.examSubtitle,
    required this.targetUtc,
    required this.accentColor,
    required this.streak,
    required this.todayMinutes,
    required this.todayPomodoros,
    required this.weeklyMinutes,
    required this.sessionActive,
    required this.cumulativeFocusSeconds,
    required this.weeklyGoalSeconds,
    required this.weeklyFocusedSeconds,
    required this.updatedAtUtc,
    this.session = WidgetSession.idle,
  }) : assert(weeklyMinutes.length == weeklyLength, 'weeklyMinutes 7 elemanlı olmalı');

  /// Aktif sınav yokken yazılan anlık görüntü. Widget'lar bu durumda
  /// "sınav seç" gövdesini çizer — boş bir kutu değil.
  factory HomeWidgetSnapshot.noExam({
    required int streak,
    required int todayMinutes,
    required int todayPomodoros,
    required List<int> weeklyMinutes,
    required bool sessionActive,
    required int cumulativeFocusSeconds,
    required int weeklyGoalSeconds,
    required int weeklyFocusedSeconds,
    required DateTime updatedAtUtc,
    WidgetSession session = WidgetSession.idle,
  }) {
    return HomeWidgetSnapshot(
      examName: null,
      examSubtitle: null,
      targetUtc: null,
      accentColor: null,
      streak: streak,
      todayMinutes: todayMinutes,
      todayPomodoros: todayPomodoros,
      weeklyMinutes: weeklyMinutes,
      sessionActive: sessionActive,
      cumulativeFocusSeconds: cumulativeFocusSeconds,
      weeklyGoalSeconds: weeklyGoalSeconds,
      weeklyFocusedSeconds: weeklyFocusedSeconds,
      updatedAtUtc: updatedAtUtc,
      session: session,
    );
  }

  /// `FocusStats.lastWeek` ile aynı uzunluk (`kStatsWeekLength`). Sabit burada
  /// tekrar tanımlanıyor çünkü bu model `domain/stats`e bağımlı değil —
  /// bağımlılık tek yönlü kalsın diye (çağıran listeyi hazır verir).
  static const int weeklyLength = 7;

  /// Aktif sınavın adı; sınav yoksa `null`.
  final String? examName;
  final String? examSubtitle;

  /// Sınav anı (UTC); sınav yoksa `null`. Widget'ın tek zaman kaynağı.
  final DateTime? targetUtc;

  /// `Exam.accentRole`'ün çözülmüş rengi; sınav yoksa `null`.
  final Color? accentColor;

  final int streak;

  /// Bugün (04:00 TSİ sınırlı uygulama günü) tamamlanan odak dakikası.
  final int todayMinutes;

  /// Bugün tamamlanan pomodoro **sayısı**. Dakikadan ayrı bir alan, çünkü
  /// ikisinden biri diğerinden türetilemiyor: odak süresi ayardan geliyor ve
  /// kullanıcı onu değiştirebiliyor, dolayısıyla "dakika ÷ 25" yanlış sayı
  /// verirdi.
  ///
  /// Halka widget'ı bunu döngü konumu (`n/4`) olarak çiziyor — widget böylece
  /// yalnızca "kaç gün kaldı" değil "bugün ne yaptım" da söylüyor.
  final int todayPomodoros;

  /// Eskiden yeniye 7 gün; son eleman bugün. `FocusStats.lastWeek` ile aynı sıra.
  final List<int> weeklyMinutes;

  /// Odak veya mola seansı şu an çalışıyor mu — Hızlı Odak widget'ının
  /// butonu buna göre "başlat" ya da "devam et" olur.
  final bool sessionActive;

  /// Tüm zamanların tamamlanmış odak süresi (saniye) — meşale widget'ının tek
  /// girdisi. **Kademe, kalan saat ve oran burada yok, bilinçli olarak:**
  /// üçü de Kotlin tarafında merdivenden yeniden hesaplanıyor
  /// (`FlameTierLadder.kt`). Merdiven zaten çizim için orada bulunmak zorunda;
  /// türetilmiş değeri ayrıca göndermek ikinci bir gerçek kaynağı olurdu.
  final int cumulativeFocusSeconds;

  /// Haftalık hedef (saniye); `0` = hedef kapalı. `WeeklyGoalProgress`in iki
  /// alanı **ham** gönderiliyor, oran gönderilmiyor: halka widget'ının emek
  /// yayı (ROADMAP madde 41) oranı da "hedef doldu" kararını da Kotlin tarafında
  /// aynı formülle türetiyor. Oranı hazır yollasaydık `isReached` ayrıca
  /// gerekirdi — oran 1.0'da kırpılı, hedefi aşmakla tam tutturmak aynı sayı.
  final int weeklyGoalSeconds;

  /// Hedefin penceresinde tamamlanmış odak süresi (saniye) —
  /// `WeeklySummary.seconds`. [weeklyMinutes]'ın toplamı **değil**: o liste gün
  /// başına `saniye ~/ 60` taşıyor, yani tam dakika olmayan bir seansta widget
  /// ile Ekran 02 sessizce farklı bir yay çizerdi.
  final int weeklyFocusedSeconds;

  final DateTime updatedAtUtc;

  /// Süren seansın canlı alanları — widget'lar kalan süreyi Android'in kendi
  /// `Chronometer`ıyla sayıyor (bitiş anından), uygulama saniye başı hiçbir
  /// şey yazmıyor. Kilit ekranındaki Duraklat / Devam aynı anahtarları yerel
  /// taraftan güncelliyor (`FocusLiveNotifier.writeWidgetSession`).
  final WidgetSession session;

  bool get hasActiveExam => targetUtc != null;

  /// `HomeWidget.saveWidgetData` yalnızca `String`/`int`/`double`/`bool`
  /// kabul ediyor; haftalık liste virgülle birleştirilir.
  Map<String, Object> toPayload() {
    return <String, Object>{
      keyHasActiveExam: hasActiveExam,
      keyExamName: examName ?? '',
      keyExamSubtitle: examSubtitle ?? '',
      keyTargetUtcMillis: targetUtc?.millisecondsSinceEpoch ?? 0,
      keyAccentHex: accentColor == null ? '' : toHex(accentColor!),
      keyStreak: streak,
      keyTodayMinutes: todayMinutes,
      keyTodayPomodoros: todayPomodoros,
      keyWeeklyMinutes: weeklyMinutes.join(','),
      keySessionActive: sessionActive,
      keyCumulativeFocusSeconds: cumulativeFocusSeconds,
      keyWeeklyGoalSeconds: weeklyGoalSeconds,
      keyWeeklyFocusedSeconds: weeklyFocusedSeconds,
      keyUpdatedAtMillis: updatedAtUtc.millisecondsSinceEpoch,
      keySessionPhase: session.phase,
      keySessionEndUtcMillis: session.endAtUtc?.millisecondsSinceEpoch ?? 0,
      keySessionRemainingSec: session.remainingSec,
      keySessionPlannedSec: session.plannedSec,
      keySessionCycle: session.cyclePosition,
    };
  }

  /// `#AARRGGBB` — Kotlin `Color.parseColor` bu biçimi doğrudan okur.
  /// Palet senkron testi de aynı biçimi üretip `focus_colors.xml` ile
  /// karşılaştırdığı için `public`.
  static String toHex(Color color) {
    final int argb = (_channel(color.a) << 24) |
        (_channel(color.r) << 16) |
        (_channel(color.g) << 8) |
        _channel(color.b);
    return '#${argb.toRadixString(16).padLeft(8, '0').toUpperCase()}';
  }

  static int _channel(double value) => (value * 255).round().clamp(0, 255);

  static const String keyHasActiveExam = 'hasActiveExam';
  static const String keyExamName = 'examName';
  static const String keyExamSubtitle = 'examSubtitle';
  static const String keyTargetUtcMillis = 'targetUtcMillis';
  static const String keyAccentHex = 'accentHex';
  static const String keyStreak = 'streak';
  static const String keyTodayMinutes = 'todayMinutes';
  static const String keyTodayPomodoros = 'todayPomodoros';
  static const String keyWeeklyMinutes = 'weeklyMinutes';
  static const String keySessionActive = 'sessionActive';
  static const String keyCumulativeFocusSeconds = 'cumulativeFocusSeconds';
  static const String keyWeeklyGoalSeconds = 'weeklyGoalSeconds';
  static const String keyWeeklyFocusedSeconds = 'weeklyFocusedSeconds';
  static const String keyUpdatedAtMillis = 'updatedAtMillis';
  static const String keySessionPhase = 'sessionPhase';
  static const String keySessionEndUtcMillis = 'sessionEndUtcMillis';
  static const String keySessionRemainingSec = 'sessionRemainingSec';
  static const String keySessionPlannedSec = 'sessionPlannedSec';
  static const String keySessionCycle = 'sessionCycle';

  /// Payload'ın tüm anahtarları — servis testinin eksik anahtar yakalaması için.
  static const List<String> payloadKeys = <String>[
    keyHasActiveExam,
    keyExamName,
    keyExamSubtitle,
    keyTargetUtcMillis,
    keyAccentHex,
    keyStreak,
    keyTodayMinutes,
    keyTodayPomodoros,
    keyWeeklyMinutes,
    keySessionActive,
    keyCumulativeFocusSeconds,
    keyWeeklyGoalSeconds,
    keyWeeklyFocusedSeconds,
    keyUpdatedAtMillis,
    keySessionPhase,
    keySessionEndUtcMillis,
    keySessionRemainingSec,
    keySessionPlannedSec,
    keySessionCycle,
  ];
}

/// Widget'a giden seans durumu. `phase` değerleri kalıcı faz kaydının `type`
/// alanıyla aynı (`focusRunning` / `focusPaused` / `breakRunning`), seans
/// yoksa `idle` — yerel taraf iki kaynağı tek sözlükle okuyor.
class WidgetSession {
  const WidgetSession({
    required this.phase,
    this.endAtUtc,
    this.remainingSec = 0,
    this.plannedSec = 0,
    this.cyclePosition = 0,
  });

  static const WidgetSession idle = WidgetSession(phase: phaseIdle);

  static const String phaseIdle = 'idle';
  static const String phaseFocusRunning = 'focusRunning';
  static const String phaseFocusPaused = 'focusPaused';
  static const String phaseBreakRunning = 'breakRunning';

  final String phase;

  /// Çalışan fazın bitişi; duraklatılmışken `null`.
  final DateTime? endAtUtc;

  /// Duraklatılmışken kalan süre; çalışırken yazım anındaki kalan (bilgi).
  final int remainingSec;
  final int plannedSec;
  final int cyclePosition;
}
