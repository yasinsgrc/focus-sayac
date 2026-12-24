import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/l10n/l10n_providers.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'core/time/app_day.dart';
import 'domain/settings/settings_providers.dart';
import 'domain/stats/weekly_summary.dart';
import 'domain/streak/comeback_status.dart';
import 'domain/streak/streak_calculator.dart';
import 'l10n/gen/app_localizations.dart';
import 'services/ads/ad_service.dart';
import 'services/consent/consent_service.dart';
import 'services/notifications/notification_launch_handler.dart';
import 'services/notifications/notification_service.dart';
import 'services/purchase/purchase_service.dart';
import 'services/storage/app_database.dart';
import 'services/storage/exam_source_service.dart';
import 'services/storage/storage_enums.dart';
import 'services/storage/storage_providers.dart';
import 'services/widgets/home_widget_sync.dart';
import 'services/widgets/widget_launch_handler.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Ekran 02/08/11'in Türkçe tarih biçimleri (`DateFormat('d MMMM y', 'tr')`)
  // için gerekli — olmadan 'tr' locale verisi eksik hatası fırlatır.
  await initializeDateFormatting('tr_TR');
  final AppDatabase database = AppDatabase();
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  // SPEC.md §4: uzak override sessizce dener, hata/URL boşsa yerel seed
  // korunur — açılışı bloklamadan arka planda tetiklenir.
  // Önce uygulamayla gelen seed tarihleri eski seed satırlarına taşınır,
  // ardından uzak override (varsa) bunun üzerine yazar. Sıra önemli: tersi
  // olsaydı seed tazeleme `remote` satırlara zaten dokunmaz ama ilk açılışta
  // eski tarih bir an görünebilirdi. Açılışı bloklamaz.
  unawaited(
    refreshSeedPresetsFromAsset(database)
        .then((_) => ExamSourceService(database: database, prefs: prefs).syncIfNeeded()),
  );
  // Bildirim metinleri de ARB'den (SPEC.md Ekran 12 "metinler birebir ARB'ye").
  // Servisin bağlamı yok, bu yüzden `AppLocalizations` örneği kurulumda
  // veriliyor — `appLocalizationsProvider` ile aynı kaynak.
  final AppLocalizations l10n = lookupAppLocalizations(kAppLocale);
  final NotificationService notificationService = NotificationService(
    l10n: l10n,
    readPreferences: () => _readNotificationPreferences(database),
  );
  // Yalnızca platform kanalını açar. İzinler (POST_NOTIFICATIONS →
  // SCHEDULE_EXACT_ALARM) artık burada değil, Ekran 01'in "İZİN VER VE BAŞLA"
  // dokunuşuyla isteniyor: açılışta bağlamsız bir sistem diyaloğu açmak
  // SPEC.md Ekran 01'in anlattığı gerekçeyi atlıyordu. Ekran 01 aynı servisi
  // tekrar kullanıyor (Faz 6 kararı, DECISIONS.md).
  // Bildirim kanalı açılamazsa uygulama YİNE de açılmalı. Bu `await`
  // korumasızken `@drawable/` önekli ikon adı `invalid_icon` fırlatmış,
  // istisna `runApp()`tan önce `main()`i kopardığı için uygulama kurulduğu
  // hâlde hiç açılmamıştı. İkon adı düzeltildi (`kNotificationIconResource`,
  // `notification_icon_sync_test`); koruma, aynı sınıftan başka bir platform
  // hatasının (OEM kısıtı, saat dilimi verisi) tek başına açılışı
  // engellememesi için duruyor. Bildirim SPEC.md Ekran 12'de zaten isteğe
  // bağlı: izinler reddedilse de "uygulama tam çalışmaya devam" ediyor.
  // Yutulmuyor, günlüğe yazılıyor — sessiz başarısızlık değil.
  try {
    await notificationService.initialize();
  } catch (error, stackTrace) {
    debugPrint('NotificationService.initialize başarısız: $error');
    debugPrintStack(stackTrace: stackTrace);
  }
  unawaited(_rescheduleStreakRiskReminder(database, notificationService));
  unawaited(_rescheduleWeeklySummary(database, notificationService));
  unawaited(_rescheduleComebackReminder(database, notificationService));
  // SPEC.md §7: UMP onayı Ekran 01'de toplanıyor, reklam isteğinin kapısı
  // `AdService.canRequestAds` (onay + `isPremium`). SDK'nın başlatılması
  // reklam istemek değil, o yüzden açılışta ve onaydan bağımsız yapılıyor;
  // ilk istek her hâlükârda kapıdan geçiyor.
  final ConsentService consentService = ConsentService();
  final AdService adService = AdService(
    readIsPremium: () async => (await database.appSettingsDao.getSettings()).isPremium,
    readConsentAllowsAds: consentService.canRequestAds,
  );
  unawaited(adService.initialize());
  // SPEC.md §7.3: satın alma akışı açılışta dinlenmeli — mağaza tarafından
  // başlatılan ve önceki oturumdan tamamlanmamış işlemler buradan geliyor
  // (eklentinin şartı). Ardından geri yükleme, cihaz değiştiren kullanıcının
  // hakkını sessizce geri verir. Açılışı bloklamıyor.
  final PurchaseService purchaseService = PurchaseService(appSettingsDao: database.appSettingsDao);
  unawaited(() async {
    await purchaseService.start();
    await purchaseService.restorePurchases();
  }());
  // Başlangıç rotasının (Ekran 01 mi Ekran 02 mi) senkron bilmesi gereken tek
  // değer; `appSettingsDaoProvider` yerine `database` doğrudan okunuyor çünkü
  // Riverpod ağacı henüz kurulmadı (`_rescheduleStreakRiskReminder` ile aynı
  // gerekçe).
  final AppSettingsTableData launchSettings = await database.appSettingsDao.getSettings();
  runApp(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        sharedPreferencesProvider.overrideWithValue(prefs),
        notificationServiceProvider.overrideWithValue(notificationService),
        consentServiceProvider.overrideWithValue(consentService),
        adServiceProvider.overrideWithValue(adService),
        purchaseServiceProvider.overrideWithValue(purchaseService),
        onboardingCompletedAtLaunchProvider.overrideWithValue(launchSettings.onboardingCompleted),
        themeModeAtLaunchProvider.overrideWithValue(launchSettings.themeMode),
      ],
      // Ana ekran widgetlari iki gorunmez kabuk kullaniyor (Faz 16):
      // `HomeWidgetSyncScope` anlik goruntuyu paylasilan depoya yazar,
      // `WidgetLaunchScope` widget dokunuslarini rotalara cevirir. Ikisi de
      // `ProviderScope` altinda, `MaterialApp`in ustunde duruyor: yonlendirici
      // saglayicisina erisip hicbir sey cizmiyorlar.
      // `NotificationLaunchScope` üçüncü görünmez kabuk: haftalık kapanış
      // bildirimine basınca Ekran 06'ya götürüyor. `WidgetLaunchScope` ile
      // kardeş, ikisi de yalnızca dinliyor ve hiçbir şey çizmiyor.
      child: const HomeWidgetSyncScope(
        child: WidgetLaunchScope(
          child: NotificationLaunchScope(
            child: FocusSayacApp(),
          ),
        ),
      ),
    ),
  );
  // H3: UMP onayı her açılışta tazelenmeli (Google şartı). Onboarding'i
  // bitirmemiş kullanıcının onayı Ekran 01'de toplanıyor; burada yalnızca
  // dönen kullanıcı. Onboarding çevrimdışı geçildiyse `canRequestAds` ilk
  // bağlantılı açılışta böylece düzeliyor. `runApp`tan sonra: form gerekirse
  // çizilmiş bir pencerenin üstünde açılıyor.
  if (launchSettings.onboardingCompleted) {
    unawaited(consentService.gatherConsent());
  }
}

/// `AppSettings` → [NotificationPreferences] eşlemesinin tek yeri. Servis
/// depolama katmanına bağlanmasın diye `AppSettingsTableData`yı burada
/// çeviriyoruz (SPEC.md Ekran 07 anahtarları). Riverpod ağacı kurulmadan
/// önce de gerekli olduğu için `appSettingsDaoProvider` yerine `database`
/// doğrudan okunuyor — `_rescheduleStreakRiskReminder` ile aynı gerekçe.
Future<NotificationPreferences> _readNotificationPreferences(AppDatabase database) async {
  final AppSettingsTableData settings = await database.appSettingsDao.getSettings();
  return NotificationPreferences(
    notificationsEnabled: settings.notificationsEnabled,
    soundEnabled: settings.soundEnabled,
    streakReminderEnabled: settings.streakReminderEnabled,
    weeklySummaryEnabled: settings.weeklySummaryEnabled,
  );
}

/// SPEC.md Ekran 12 "seri riski" — açılışta bugünün durumunu hesaplayıp
/// [NotificationService.rescheduleStreakRiskReminder]'ı tetikler. Riverpod
/// ağacı henüz kurulmadığı için `PomodoroSessionDao` doğrudan okunur, aynı
/// hesap `pomodoro_stats_providers.dart`'ın `todayFocusStatsProvider`/
/// `streakProvider`'ıyla birebir aynı (Faz 6 kararı).
Future<void> _rescheduleStreakRiskReminder(AppDatabase database, NotificationService notificationService) async {
  final List<PomodoroSession> sessions = await database.pomodoroSessionDao.watchAllSessions().first;
  final DateTime nowUtc = DateTime.now().toUtc();
  final DateTime today = currentAppDayKey(nowUtc);
  final List<DateTime> completedFocusStarts = <DateTime>[];
  bool completedToday = false;
  for (final PomodoroSession session in sessions) {
    if (!session.completed || session.type != SessionType.focus) continue;
    completedFocusStarts.add(session.startedAt);
    if (appDayKey(session.startedAt) == today) completedToday = true;
  }
  final int streak = calculateStreak(completedFocusStartedAtUtc: completedFocusStarts, nowUtc: nowUtc);
  await notificationService.rescheduleStreakRiskReminder(completedToday: completedToday, streak: streak);
}

/// Haftalık kapanış özetini açılışta kurar — `PomodoroController` her odak
/// tamamlanışında aynı işi tekrar yapıyor, bu çağrı uygulamayı açıp hiç seans
/// yapmayan günleri kapsıyor.
///
/// Riverpod ağacı kurulmadığı için DAO doğrudan okunuyor
/// (`_rescheduleStreakRiskReminder` ile aynı gerekçe). Pencere **hedef pazara**
/// göre hesaplanıyor, bugüne göre değil: bildirim o pazarın yedi gününü
/// anlatmalı (bkz. `domain/stats/weekly_summary.dart`).
///
/// Haftalık hedef de buradan geçiyor (ROADMAP madde 42): servis ayarı kendisi
/// okumuyor, `NotificationPreferences` dışındaki her ayar çağıranın işi.
Future<void> _rescheduleWeeklySummary(
  AppDatabase database,
  NotificationService notificationService,
) async {
  final List<PomodoroSession> sessions = await database.pomodoroSessionDao.getAllCompletedFocusSessions();
  final AppSettingsTableData settings = await database.appSettingsDao.getSettings();
  final DateTime sendAtUtc = nextWeeklySummaryUtc(DateTime.now().toUtc());
  final WeeklySummary summary = calculateWeeklySummary(
    sessions: sessions,
    weekEndDayKey: weeklySummaryWindowEnd(sendAtUtc),
  );
  await notificationService.rescheduleWeeklySummary(
    sendAtUtc: sendAtUtc,
    seconds: summary.seconds,
    previousSeconds: summary.previousSeconds,
    // Kolon dakika tutuyor (`tables.dart`), hedefin geri kalanı saniye konuşuyor.
    goalSeconds: settings.weeklyGoalMinutes * 60,
  );
}

/// Dönüş bildirimini açılışta kurar (ROADMAP madde 26) — `PomodoroController`
/// her odak tamamlanışında aynı işi tekrar yapıyor, bu çağrı uygulamayı açıp
/// hiç seans yapmayan günleri kapsıyor. Diğer ikisinden farkı hedefin ileride
/// olması: bildirim tanımı gereği kullanıcı uygulamayı açmazken düşmeli, o
/// yüzden burada önden kurulur.
///
/// Riverpod ağacı kurulmadığı için DAO doğrudan okunuyor
/// (`_rescheduleStreakRiskReminder` ile aynı gerekçe).
Future<void> _rescheduleComebackReminder(
  AppDatabase database,
  NotificationService notificationService,
) async {
  final List<PomodoroSession> sessions = await database.pomodoroSessionDao.getAllCompletedFocusSessions();
  final ComebackStatus comeback = calculateComebackStatus(
    completedFocusStartedAtUtc:
        sessions.map((PomodoroSession s) => s.startedAt).toList(growable: false),
    nowUtc: DateTime.now().toUtc(),
  );
  await notificationService.rescheduleComebackReminder(
    reminderAtUtc: comeback.reminderAtUtc,
    cumulativeFocusSeconds: sessions.fold<int>(
      0,
      (int sum, PomodoroSession s) => sum + s.plannedDurationSec,
    ),
  );
}

class FocusSayacApp extends ConsumerWidget {
  const FocusSayacApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final GoRouter router = ref.watch(appRouterProvider);
    return MaterialApp.router(
      onGenerateTitle: (BuildContext context) => AppLocalizations.of(context).appTitle,
      debugShowCheckedModeBanner: false,
      // `theme` Material'ın açık yuvası, `darkTheme` koyu yuvası — isimlendirme
      // framework'ten geliyor. Uygulamanın tasarım referansı olan koyu tema
      // `darkTheme`e, Faz 17'de eklenen açık tema `theme`e gidiyor.
      theme: buildAppLightTheme(),
      darkTheme: buildAppTheme(),
      themeMode: ref.watch(themeModeProvider),
      // Tek dil sabitleniyor: cihaz Türkçe değilken de uygulama Türkçe kalır
      // (ARB'de yalnızca `tr` var). Delegeler Material'ın kendi metinlerini
      // (tarih/saat seçici, `showDatePicker`) de Türkçeye çeviriyor.
      locale: kAppLocale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      routerConfig: router,
    );
  }
}
