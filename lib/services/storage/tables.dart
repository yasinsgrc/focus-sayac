import 'package:drift/drift.dart';

import 'storage_enums.dart';

/// Sınav kaydı — kullanıcı sınavı, uzak override veya yerel seed'den gelir.
/// SPEC.md §4 `Exam` şeması.
class Exams extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text()();
  TextColumn get subtitle => text().nullable()();
  DateTimeColumn get dateUtc => dateTime()();

  /// "HH:mm" biçiminde saat — `drift` yerel bir `TimeOfDay` türü sunmuyor.
  TextColumn get timeOfDay => text()();
  TextColumn get accentRole => textEnum<ExamAccentRole>()();
  BoolColumn get isPreset => boolean().withDefault(const Constant(false))();

  /// Yerel seed ve uzak override JSON'undaki kararlı anahtar (ör. `yks`).
  /// Uzak override preset'leri bu anahtarla eşler — sınavın adı değişse bile
  /// aynı satır güncellenir. Kullanıcı sınavlarında `null`.
  TextColumn get presetKey => text().nullable()();
  BoolColumn get isActive => boolean().withDefault(const Constant(false))();
  TextColumn get source => textEnum<ExamSourceType>()();
  DateTimeColumn get verifiedAt => dateTime().nullable()();
}

/// Tek bir pomodoro/mola seansı. SPEC.md §4 `PomodoroSession` şeması.
class PomodoroSessions extends Table {
  IntColumn get id => integer().autoIncrement()();
  IntColumn get examId => integer().nullable().references(Exams, #id)();
  TextColumn get type => textEnum<SessionType>()();
  DateTimeColumn get startedAt => dateTime()();
  DateTimeColumn get completedAt => dateTime().nullable()();
  IntColumn get plannedDurationSec => integer()();
  BoolColumn get completed => boolean().withDefault(const Constant(false))();
  IntColumn get breakExtensions => integer().withDefault(const Constant(0))();

  /// Seansın dersi (ROADMAP madde 30). Katalog koddadır
  /// (`domain/subjects/subject_catalog.dart`), burada yalnızca anahtar durur —
  /// `UserBadges.badgeKey` ile aynı kalıp, yani bir kez yayınlanan anahtar
  /// değişmemeli.
  ///
  /// Varsayılansız nullable: `null` = "belirtilmemiş" ve ekranlarda kendi
  /// dilimi var. Göç alan kullanıcının eski seansları gerçekten dersiz;
  /// onlara kolon varsayılanıyla bir ders atamak veri uydurmak olurdu.
  ///
  /// Yalnızca **odak** seanslarına yazılıyor; mola satırları `null` kalıyor.
  /// Dağılım zaten tamamlanmış odak seanslarını sayıyor, molanın dersi hiçbir
  /// yüzeye veri vermezdi.
  TextColumn get subjectKey => text().nullable()();
}

/// Açılmış rozetler. Yalnızca açılan rozet için satır yazılır — statik
/// rozet kataloğu (ad/kural) koddadır (SPEC.md §5.4), burada saklanmaz.
class UserBadges extends Table {
  TextColumn get badgeKey => text()();
  DateTimeColumn get unlockedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => <Column<Object>>{badgeKey};
}

/// Tek satırlık ayar tablosu. SPEC.md §4 `AppSettings` şeması.
class AppSettingsTable extends Table {
  IntColumn get id => integer().withDefault(const Constant(0))();
  IntColumn get focusMinutes => integer().withDefault(const Constant(25))();
  IntColumn get shortBreakMinutes => integer().withDefault(const Constant(5))();
  IntColumn get longBreakMinutes => integer().withDefault(const Constant(15))();
  BoolColumn get notificationsEnabled => boolean().withDefault(const Constant(true))();
  BoolColumn get soundEnabled => boolean().withDefault(const Constant(true))();
  BoolColumn get hapticEnabled => boolean().withDefault(const Constant(true))();
  BoolColumn get isPremium => boolean().withDefault(const Constant(false))();
  IntColumn get selectedTemplateIndex => integer().withDefault(const Constant(0))();
  IntColumn get activeExamId => integer().nullable().references(Exams, #id)();
  BoolColumn get onboardingCompleted => boolean().withDefault(const Constant(false))();
  BoolColumn get streakReminderEnabled => boolean().withDefault(const Constant(true))();

  /// Pazar akşamı gönderilen haftalık kapanış özeti (Ekran 06'nın kartıyla
  /// aynı sayılar). `streakReminderEnabled` ile aynı kalıp: ana "Bildirimler"
  /// anahtarının altında, yalnızca bu tipi kapatan ikinci bir kapı — haftalık
  /// bir rapor istemeyen kullanıcı seans bitişi bildirimlerinden de vazgeçmek
  /// zorunda kalmasın.
  BoolColumn get weeklySummaryEnabled => boolean().withDefault(const Constant(true))();

  /// Haftalık odak hedefi (dakika). 0 = kapalı: Ekran 02'deki ilerleme satırı
  /// hiç çizilmez. Hedefi olmayan kullanıcıyı kapatılamayan bir çubukla
  /// karşılamak "eşlik eden" tonu "ölçen" tona çevirirdi
  /// (`domain/stats/weekly_summary.dart`'ın yüzde yerine farkı seçme gerekçesi).
  ///
  /// Birim dakika — tablodaki diğer üç süre alanıyla aynı. Kullanıcıya saat
  /// gösteriliyor (haftalık bir hedefi dakikayla konuşmak okunmaz), ama iki
  /// birim kavramı çıkmasın diye depolama tabloyla tutarlı kalıyor.
  ///
  /// Varsayılan 300 dk = 5 sa/hafta, günde ~45 dk: ulaşılabilir hedef
  /// ulaşılamaz hedeften daha çok seans başlatır.
  IntColumn get weeklyGoalMinutes => integer().withDefault(const Constant(300))();

  /// Varsayılan `system`: ilk kurulumda cihazın tercihine uyulur. Mevcut
  /// kurulumlar migration'da aynı varsayılanı alır — v2'ye kadar uygulama
  /// zaten tek koyu temaydı, cihazı koyu olan kullanıcı hiçbir değişiklik
  /// görmez.
  TextColumn get themeMode => textEnum<AppThemeMode>().withDefault(const Constant('system'))();

  /// Ekran 02'nin ders hapında duran, bir sonraki seansa yazılacak ders
  /// (ROADMAP madde 30). `activeExamId` ile aynı yerde: ikisi `startFocus()`ta
  /// aynı anda okunuyor ve sınav değiştiğinde ikisi aynı anda geçersizleşiyor.
  ///
  /// Sınav değişince **sıfırlanmıyor**; okuma anında aktif sınavın katalogunda
  /// doğrulanıyor (`resolveActiveSubject`). Böylece YKS'de Kimya seçip LGS'ye
  /// bakan kullanıcı YKS'ye dönünce dersini geri buluyor.
  TextColumn get activeSubjectKey => text().nullable()();

  /// Odak seansı sürerken ekran açık kalsın mı (wakelock). Varsayılan
  /// **kapalı** (DECISIONS R12): 25 dakika açık bir ekran şarjı ve
  /// parlaklıkla pili yiyor; kalan süre kilit ekranındaki kalıcı bildirimde
  /// sistemin kendi geri sayımıyla görünüyor. Masada telefonu açık tutmak
  /// isteyen kullanıcı Ekran 07'den açıyor.
  BoolColumn get keepScreenOn => boolean().withDefault(const Constant(false))();

  @override
  Set<Column<Object>> get primaryKey => <Column<Object>>{id};
}
