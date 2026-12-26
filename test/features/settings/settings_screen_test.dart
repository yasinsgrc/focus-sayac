import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:focussayac/core/icons/app_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:focussayac/core/router/app_router.dart';
import 'package:focussayac/features/settings/settings_screen.dart';
import 'package:focussayac/main.dart';
import 'package:focussayac/services/ads/ad_service.dart';
import 'package:focussayac/services/consent/consent_service.dart';
import 'package:focussayac/services/notifications/notification_service.dart';
import 'package:focussayac/services/purchase/purchase_service.dart';
import 'package:focussayac/services/storage/app_database.dart';
import 'package:focussayac/services/storage/storage_enums.dart';
import 'package:focussayac/services/storage/storage_providers.dart';

import '../../support/localized_test_app.dart';

/// `testWidgets` gövdesi sahte bir saat altında koşuyor; drift sorguları ve
/// `onCreate`in `rootBundle` okuması ise **gerçek** zamanda tamamlanıyor.
/// `pump` yalnızca sahte saati ilerlettiği için tek başına yeterli değil:
/// gerçek işlerin ilerlemesi `runAsync` penceresi gerektiriyor, ardından
/// gelen kare yeni durumu çiziyor.
Future<void> _settle(WidgetTester tester, {int rounds = 4}) async {
  for (int i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Veritabanı okumaları da aynı nedenle gerçek zaman penceresinde yapılıyor.
Future<T> _read<T>(WidgetTester tester, Future<T> Function() query) async {
  return (await tester.runAsync(query)) as T;
}

Future<AppDatabase> _newDatabase(WidgetTester tester) {
  return _read(tester, () async {
    final AppDatabase database = AppDatabase.forTesting(NativeDatabase.memory());
    // `onCreate` (4 preset sınav + varsayılan ayar satırı) burada tetiklenip
    // tamamlanıyor, böylece ekran ilk karesinde hazır veriyle karşılaşıyor.
    await database.appSettingsDao.getSettings();
    return database;
  });
}

Widget _appWith(
  AppDatabase database,
  SharedPreferences prefs,
  Widget home, {
  ConsentService? consent,
  PurchaseService? purchase,
}) {
  return ProviderScope(
    overrides: [
      appDatabaseProvider.overrideWithValue(database),
      sharedPreferencesProvider.overrideWithValue(prefs),
      adServiceProvider.overrideWithValue(AdService.disabled()),
      consentServiceProvider.overrideWithValue(consent ?? ConsentService.disabled()),
      notificationServiceProvider.overrideWithValue(NotificationService.disabled()),
      purchaseServiceProvider.overrideWithValue(purchase ?? _FakePurchaseService(database)),
      // Faz 10: başlangıç rotası `onboardingCompleted` bayrağına bakıyor —
      // bu dosyanın testleri onboarding'i tamamlamış kullanıcıyı doğruluyor.
      onboardingCompletedAtLaunchProvider.overrideWithValue(true),
    ],
    child: home,
  );
}

void _usePhoneSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// Ekran 07'yi tek başına (router olmadan) ayağa kaldırır.
Future<AppDatabase> _pumpSettings(
  WidgetTester tester, {
  ConsentService? consent,
  PurchaseService Function(AppDatabase database)? purchase,
  bool premium = false,
}) async {
  _usePhoneSurface(tester);
  final AppDatabase database = await _newDatabase(tester);
  if (premium) {
    final AppDatabase db = database;
    await _read(
      tester,
      () => db.appSettingsDao.updateSettings(const AppSettingsTableCompanion(isPremium: Value<bool>(true))),
    );
  }
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final SharedPreferences prefs = await SharedPreferences.getInstance();

  await tester.pumpWidget(
    _appWith(
      database,
      prefs,
      localizedTestApp(const SettingsScreen()),
      consent: consent,
      purchase: purchase?.call(database),
    ),
  );
  await _settle(tester);
  return database;
}

Future<void> _disposeTree(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
}

/// `watchAllSessions().first` yerine tek atışlık sorgu — akışın ilk yayınını
/// beklemek yerine doğrudan sorgulamak, testi sahte saate bağımlı olmaktan
/// çıkarıyor.
Future<List<PomodoroSession>> _allSessions(WidgetTester tester, AppDatabase database) {
  return _read(
    tester,
    () => database.pomodoroSessionDao.getSessionsBetween(DateTime.utc(2000), DateTime.utc(2100)),
  );
}

/// UMP'nin "gizlilik seçenekleri gerekli" dediği AEA kullanıcısı (H3).
class _PrivacyRequiredConsentService extends ConsentService {
  _PrivacyRequiredConsentService() : super.disabled();

  int formShown = 0;

  @override
  Future<bool> isPrivacyOptionsRequired() async => true;

  @override
  Future<void> showPrivacyOptionsForm() async => formShown++;
}

/// `InAppPurchase.instance` testte billing bağlantısı açmaya çalışıyor;
/// sahte servis mağazaya hiç dokunmuyor.
class _NoStore implements InAppPurchase {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Mağaza kanalı olmadan ayarlar satırlarının durumlarını süren sahte
/// servis. Varsayılanı "mağaza yok" (ürün `null`).
class _FakePurchaseService extends PurchaseService {
  _FakePurchaseService(this.database, {this.product, this.ownedOnRestore = false})
      : super(appSettingsDao: database.appSettingsDao, inAppPurchase: _NoStore());

  final AppDatabase database;
  final ProductDetails? product;
  final bool ownedOnRestore;

  /// Tamamlanana kadar satın alma isteği "gönderiliyor" durumunda kalır.
  Completer<bool>? buyGate;
  int buyCalls = 0;
  int restoreCalls = 0;

  @override
  Future<ProductDetails?> loadProLifetimeProduct() async => product;

  @override
  Future<bool> buyProLifetime() {
    buyCalls++;
    return buyGate?.future ?? Future<bool>.value(true);
  }

  @override
  Future<void> restorePurchases() async {
    restoreCalls++;
    if (ownedOnRestore) {
      await database.appSettingsDao.updateSettings(const AppSettingsTableCompanion(isPremium: Value<bool>(true)));
    }
  }
}

/// Mağazanın biçimlediği fiyat metni; ekran bunu olduğu gibi göstermeli.
final ProductDetails _proProduct = ProductDetails(
  id: kProLifetimeProductId,
  title: 'Reklamsız',
  description: 'Kalıcı reklamsız sürüm',
  price: 'TRY 12.34',
  rawPrice: 12.34,
  currencyCode: 'TRY',
);

void main() {
  testWidgets('süre slider\'ı değişince ayar veritabanına yazılıyor', (WidgetTester tester) async {
    final AppDatabase database = await _pumpSettings(tester);

    expect(find.text('25 dk'), findsOneWidget);

    // Sürükleme jesti yerine `onChangeEnd` doğrudan çağrılıyor: test edilen
    // şey dokunmanın piksel matematiği değil, "parmak kalkınca ayar yazılıyor
    // mu" davranışı.
    final Slider focusSlider = tester.widget<Slider>(find.byType(Slider).first);
    focusSlider.onChangeEnd!(40);
    await _settle(tester);

    final AppSettingsTableData settings = await _read(tester, database.appSettingsDao.getSettings);
    expect(settings.focusMinutes, 40);
    // Diğer iki süre etkilenmemeli (her slider yalnızca kendi kolonunu yazar).
    expect(settings.shortBreakMinutes, 5);
    expect(settings.longBreakMinutes, 15);
    expect(find.text('40 dk'), findsOneWidget);

    await _disposeTree(tester);
  });

  testWidgets('haftalık hedef saat seçiliyor, 0 "Kapalı" yazıyor',
      (WidgetTester tester) async {
    final AppDatabase database = await _pumpSettings(tester);

    // Varsayılan 300 dk kullanıcıya saat olarak gösteriliyor.
    expect(find.text('5 sa'), findsOneWidget);

    final Slider goalSlider = tester.widgetList<Slider>(find.byType(Slider)).elementAt(3);
    goalSlider.onChangeEnd!(12);
    await _settle(tester);

    // Slider saat veriyor, kolon dakika tutuyor: çeviri ekranda yapılıyor.
    AppSettingsTableData settings = await _read(tester, database.appSettingsDao.getSettings);
    expect(settings.weeklyGoalMinutes, 12 * 60);
    expect(find.text('12 sa'), findsOneWidget);
    // Süre kolonları etkilenmiyor — her slider yalnızca kendi kolonunu yazar.
    expect(settings.focusMinutes, 25);
    expect(settings.longBreakMinutes, 15);

    // 0 gerçek bir seçim: hedef kapalı. Değer alanı sayı değil "Kapalı" yazıyor
    // ki slider "0 saat hedefle" karıştırılmasın.
    goalSlider.onChangeEnd!(0);
    await _settle(tester);

    settings = await _read(tester, database.appSettingsDao.getSettings);
    expect(settings.weeklyGoalMinutes, 0);
    expect(find.text('Kapalı'), findsOneWidget);
    expect(find.text('0 sa'), findsNothing);

    await _disposeTree(tester);
  });

  testWidgets('slider sınırları SPEC\'teki aralıklar', (WidgetTester tester) async {
    await _pumpSettings(tester);

    final List<Slider> sliders = tester.widgetList<Slider>(find.byType(Slider)).toList();
    expect(sliders, hasLength(4));
    expect(sliders[0].min, kFocusMinutesMin.toDouble());
    expect(sliders[0].max, kFocusMinutesMax.toDouble());
    for (final Slider breakSlider in sliders.sublist(1, 3)) {
      expect(breakSlider.min, kBreakMinutesMin.toDouble());
      expect(breakSlider.max, kBreakMinutesMax.toDouble());
    }
    // Dördüncü slider haftalık hedef (ROADMAP madde 24) ve birimi **saat**,
    // diğer üçü gibi dakika değil; tabanı 0 çünkü 0 = hedef kapalı.
    expect(sliders[3].min, kWeeklyGoalHoursMin.toDouble());
    expect(sliders[3].max, kWeeklyGoalHoursMax.toDouble());
    expect(kWeeklyGoalHoursMin, 0);

    await _disposeTree(tester);
  });

  testWidgets('bildirim anahtarı kapatılınca ayar yazılıyor', (WidgetTester tester) async {
    final AppDatabase database = await _pumpSettings(tester);

    expect(
      (await _read(tester, database.appSettingsDao.getSettings)).notificationsEnabled,
      isTrue,
    );

    await tester.tap(find.text('Bildirimler'));
    await _settle(tester);

    final AppSettingsTableData settings = await _read(tester, database.appSettingsDao.getSettings);
    expect(settings.notificationsEnabled, isFalse);
    // Diğer anahtarlar aynı dokunuştan etkilenmiyor.
    expect(settings.soundEnabled, isTrue);
    expect(settings.hapticEnabled, isTrue);
    // Satırın anahtarı da yeni durumu gösteriyor (gerçek `Switch`,
    // PROJE_INCELEME §5.5). Sıra: Bildirimler, Ses, Titreşim, Ekran açık,
    // Seri hatırlatması, Haftalık kapanış. "Ekran açık" varsayılan kapalı
    // (DECISIONS R12); dokunuş yalnızca Bildirimler'i kapattı.
    final List<bool> values = tester.widgetList<Switch>(find.byType(Switch)).map((Switch s) => s.value).toList();
    expect(values, <bool>[false, true, true, false, true, true]);

    await _disposeTree(tester);
  });

  testWidgets('anahtarın kendisine dokunmak da ayarı yazıyor', (WidgetTester tester) async {
    final AppDatabase database = await _pumpSettings(tester);

    // Sıra: Bildirimler, Ses, Titreşim, Ekran açık, Seri hatırlatması,
    // Haftalık kapanış.
    await tester.tap(find.byType(Switch).at(1));
    await _settle(tester);

    final AppSettingsTableData settings = await _read(tester, database.appSettingsDao.getSettings);
    expect(settings.soundEnabled, isFalse);
    expect(settings.notificationsEnabled, isTrue);

    await _disposeTree(tester);
  });

  // DECISIONS R12: odakta ekranı açık tutmak bir tercih, varsayılanı kapalı —
  // sayaç kilit ekranında akıyor, 25 dakika açık ekran pili yemiyor.
  testWidgets('ekranı açık tut varsayılan kapalı, dokununca açılıyor', (WidgetTester tester) async {
    final AppDatabase database = await _pumpSettings(tester);

    expect((await _read(tester, database.appSettingsDao.getSettings)).keepScreenOn, isFalse);

    await tester.tap(find.text('Odakta ekran açık kalsın'));
    await _settle(tester);

    expect((await _read(tester, database.appSettingsDao.getSettings)).keepScreenOn, isTrue);
    await _disposeTree(tester);
  });

  testWidgets('tema satırı Sistem → Açık → Koyu → Sistem sırasıyla dönüyor', (WidgetTester tester) async {
    final AppDatabase database = await _pumpSettings(tester);

    // Kolon varsayılanı: cihazın tercihine uyulur.
    expect((await _read(tester, database.appSettingsDao.getSettings)).themeMode, AppThemeMode.system);
    expect(find.text('Sistem'), findsOneWidget);

    // Ara adımın etiketi ("Açık") üstteki anahtarların metniyle çakıştığı için
    // satırdan değil doğrudan ayardan doğrulanıyor.
    await tester.tap(find.text('Tema'));
    await _settle(tester);
    expect((await _read(tester, database.appSettingsDao.getSettings)).themeMode, AppThemeMode.light);

    await tester.tap(find.text('Tema'));
    await _settle(tester);
    expect((await _read(tester, database.appSettingsDao.getSettings)).themeMode, AppThemeMode.dark);
    expect(find.text('Koyu'), findsOneWidget);

    // Üçüncü dokunuş başa dönüyor: kullanıcı sistem tercihine geri
    // dönebilmeli, yoksa seçim tek yönlü bir kapan olurdu.
    await tester.tap(find.text('Tema'));
    await _settle(tester);
    expect((await _read(tester, database.appSettingsDao.getSettings)).themeMode, AppThemeMode.system);

    await _disposeTree(tester);
  });

  testWidgets('verileri sıfırla onaylanınca geçmiş ve rozetler siliniyor, sınavlar kalıyor',
      (WidgetTester tester) async {
    final AppDatabase database = await _pumpSettings(tester);

    await _read(tester, () async {
      await database.pomodoroSessionDao.startSession(
        examId: null,
        type: SessionType.focus,
        startedAt: DateTime.utc(2026, 1, 1, 9),
        plannedDurationSec: 25 * 60,
      );
      await database.userBadgeDao.unlockBadge(
        badgeKey: 'first_focus',
        unlockedAt: DateTime.utc(2026, 1, 1, 9, 25),
      );
    });
    final int examCountBefore = (await _read(tester, database.examDao.getPresetExams)).length;
    expect(examCountBefore, greaterThan(0));

    // Satır listenin sonunda, telefon yüzeyinde kaydırmadan görünmüyor.
    final Finder resetRow = find.text('Verileri sıfırla');
    await tester.ensureVisible(resetRow);
    await tester.pumpAndSettle();

    // Onay verilmeden hiçbir şey silinmemeli — önce vazgeçiliyor.
    await tester.tap(resetRow);
    await tester.pumpAndSettle();
    await tester.tap(find.text('VAZGEÇ'));
    await tester.pumpAndSettle();
    expect(await _allSessions(tester, database), hasLength(1));

    await tester.ensureVisible(resetRow);
    await tester.pumpAndSettle();
    await tester.tap(resetRow);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(Dialog), matching: find.text('Verileri sıfırla')),
    );
    await _settle(tester);

    expect(await _allSessions(tester, database), isEmpty);
    expect(await _read(tester, database.userBadgeDao.getUnlockedBadges), isEmpty);
    // SPEC: sıfırlama ilerlemeyi siler, sınavları ve ayarları değil.
    expect(await _read(tester, database.examDao.getPresetExams), hasLength(examCountBefore));
    expect((await _read(tester, database.appSettingsDao.getSettings)).focusMinutes, 25);

    await _disposeTree(tester);
  });

  testWidgets('alt çubuktaki dişli sekmesi ayarlar ekranını açıyor', (WidgetTester tester) async {
    _usePhoneSurface(tester);
    await initializeDateFormatting('tr_TR');
    final AppDatabase database = await _newDatabase(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final SharedPreferences prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(_appWith(database, prefs, const FocusSayacApp()));
    await _settle(tester);
    expect(find.text('GÜN KALDI'), findsOneWidget);

    await tester.tap(find.byIcon(AppIconsRegular.gear));
    // Ekran 02'nin sonsuz-tekrarlı halka animasyonu yüzünden `pumpAndSettle`
    // kullanılamıyor (widget_test.dart'taki gerekçe); rota geçişi + ayar
    // akışının ilk yayını için birkaç tur pompalanıyor.
    await _settle(tester, rounds: 8);

    // Başlık metnine bakılamıyor: alt çubuk beş ekranda birden göründüğünden
    // beri aktif sekmenin hapı da "AYARLAR" yazıyor, yani metin ekranda iki
    // kez var. Aranan olgu zaten ekranın açılmış olması.
    expect(find.byType(SettingsScreen), findsOneWidget);

    await _disposeTree(tester);
  });

  testWidgets('ayarlar ekranı seçili sınavın adını gösteriyor', (WidgetTester tester) async {
    final AppDatabase database = await _pumpSettings(tester);

    final Exam? active = await _read(tester, database.examDao.getActiveExam);
    await _settle(tester);

    expect(active, isNotNull);
    expect(find.text(active!.name), findsOneWidget);

    await _disposeTree(tester);
  });

  testWidgets('kayıtlı süreler ekranda okunuyor', (WidgetTester tester) async {
    // SPEC DoD "demo sayıları kodda yok": ekran kolon varsayılanını değil,
    // kayıtlı değeri göstermeli — bu yüzden varsayılandan farklı yazılıyor.
    _usePhoneSurface(tester);
    final AppDatabase database = await _newDatabase(tester);
    await _read(
      tester,
      () => database.appSettingsDao.updateSettings(
        const AppSettingsTableCompanion(focusMinutes: Value<int>(50), shortBreakMinutes: Value<int>(7)),
      ),
    );
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final SharedPreferences prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      _appWith(database, prefs, localizedTestApp(const SettingsScreen())),
    );
    await _settle(tester);

    expect(find.text('50 dk'), findsOneWidget);
    expect(find.text('7 dk'), findsOneWidget);
    expect(find.text('25 dk'), findsNothing);

    await _disposeTree(tester);
  });

  testWidgets('gizlilik metni reklamları anlatıyor ve taşmıyor', (WidgetTester tester) async {
    // Faz 11 reklamları eklendiğinde metin hâlâ "kişisel veri toplamaz"
    // diyordu. Uygulama içi özet, Play'in veri güvenliği beyanı ve
    // `docs/privacy-policy.md` aynı olguları anlatmak zorunda.
    await _pumpSettings(tester);

    // Satır listenin dibinde ve yüzen alt çubuk onun üstünü örtebiliyor;
    // `ensureVisible` olmadan dokunuş çubuğa düşüp dialog hiç açılmıyordu.
    await tester.ensureVisible(find.text('Gizlilik politikası'));
    await _settle(tester);
    await tester.tap(find.text('Gizlilik politikası'));
    await _settle(tester);

    expect(find.text('GİZLİLİK POLİTİKASI'), findsOneWidget);
    final String body = tester
        .widget<Text>(find.byWidgetPredicate(
          (Widget w) => w is Text && (w.data?.contains('AdMob') ?? false),
        ))
        .data!;
    expect(body, contains('yaş kısıtlı'));
    expect(body, contains('yasinsgrc.github.io/odaq/gizlilik.html'));
    // Reklamlar geldiğinden beri yanlış olan iddia geri gelmesin.
    expect(body, isNot(contains('kişisel veri toplamaz')));
    // Uzun metin `_InfoDialog`u taşırmıyor (kaydırılabilir gövde).
    expect(tester.takeException(), isNull);

    await _disposeTree(tester);
  });

  testWidgets('UMP gerekli demiyorsa gizlilik seçenekleri satırı yok', (WidgetTester tester) async {
    await _pumpSettings(tester);
    expect(find.text('Reklam gizlilik seçenekleri'), findsNothing);
    await _disposeTree(tester);
  });

  testWidgets('UMP gerekli diyorsa satır görünüyor ve formu açıyor', (WidgetTester tester) async {
    final _PrivacyRequiredConsentService consent = _PrivacyRequiredConsentService();
    await _pumpSettings(tester, consent: consent);

    await tester.ensureVisible(find.text('Reklam gizlilik seçenekleri'));
    await _settle(tester);
    await tester.tap(find.text('Reklam gizlilik seçenekleri'));
    await _settle(tester);
    expect(consent.formShown, 1);

    await _disposeTree(tester);
  });

  group('Reklamları kaldır satırı', () {
    testWidgets('ürün yüklenmediyse satır gizli', (WidgetTester tester) async {
      await _pumpSettings(tester);
      expect(find.text('Reklamları kaldır'), findsNothing);
      await _disposeTree(tester);
    });

    testWidgets('ürün hazırsa etiket ve mağazanın fiyatı', (WidgetTester tester) async {
      await _pumpSettings(tester, purchase: (AppDatabase db) => _FakePurchaseService(db, product: _proProduct));
      expect(find.text('Reklamları kaldır'), findsOneWidget);
      expect(find.text('TRY 12.34'), findsOneWidget);
      await _disposeTree(tester);
    });

    testWidgets('istek gönderilirken spinner, çift dokunuş engelli', (WidgetTester tester) async {
      late _FakePurchaseService purchase;
      await _pumpSettings(
        tester,
        purchase: (AppDatabase db) =>
            purchase = _FakePurchaseService(db, product: _proProduct)..buyGate = Completer<bool>(),
      );

      await tester.ensureVisible(find.byKey(kRemoveAdsRowKey));
      await tester.tap(find.byKey(kRemoveAdsRowKey));
      await tester.pump();
      expect(
        find.descendant(of: find.byKey(kRemoveAdsRowKey), matching: find.byType(CircularProgressIndicator)),
        findsOneWidget,
      );
      expect(find.text('TRY 12.34'), findsNothing);

      await tester.tap(find.byKey(kRemoveAdsRowKey));
      await tester.pump();
      expect(purchase.buyCalls, 1);

      purchase.buyGate!.complete(true);
      await _settle(tester);
      expect(find.text('TRY 12.34'), findsOneWidget);
      await _disposeTree(tester);
    });

    testWidgets('premium ise PRO ve satır pasif', (WidgetTester tester) async {
      late _FakePurchaseService purchase;
      await _pumpSettings(
        tester,
        premium: true,
        purchase: (AppDatabase db) => purchase = _FakePurchaseService(db, product: _proProduct),
      );

      expect(find.text('PRO'), findsOneWidget);
      expect(find.text('TRY 12.34'), findsNothing);
      await tester.ensureVisible(find.byKey(kRemoveAdsRowKey));
      await tester.tap(find.byKey(kRemoveAdsRowKey));
      await tester.pump();
      expect(purchase.buyCalls, 0);
      await _disposeTree(tester);
    });
  });

  group('Satın almayı geri yükle', () {
    testWidgets('zaten premium ise doğrudan "Zaten Pro\'sun"', (WidgetTester tester) async {
      late _FakePurchaseService purchase;
      await _pumpSettings(
        tester,
        premium: true,
        purchase: (AppDatabase db) => purchase = _FakePurchaseService(db),
      );

      await tester.ensureVisible(find.byKey(kRestorePurchasesRowKey));
      await tester.tap(find.byKey(kRestorePurchasesRowKey));
      await _settle(tester);

      expect(purchase.restoreCalls, 0);
      expect(find.text("Zaten Pro'sun"), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await _disposeTree(tester);
    });

    testWidgets('hak geri gelirse "Pro geri yüklendi"', (WidgetTester tester) async {
      late _FakePurchaseService purchase;
      await _pumpSettings(
        tester,
        purchase: (AppDatabase db) => purchase = _FakePurchaseService(db, ownedOnRestore: true),
      );

      await tester.ensureVisible(find.byKey(kRestorePurchasesRowKey));
      await tester.tap(find.byKey(kRestorePurchasesRowKey));
      await _settle(tester);

      expect(purchase.restoreCalls, 1);
      expect(find.text('Pro geri yüklendi'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await _disposeTree(tester);
    });

    testWidgets('zaman aşımında kesin olumsuz değil nötr mesaj', (WidgetTester tester) async {
      await _pumpSettings(tester);

      await tester.ensureVisible(find.byKey(kRestorePurchasesRowKey));
      await tester.tap(find.byKey(kRestorePurchasesRowKey));
      await _settle(tester);
      await tester.pump(kRestoreResultTimeout);
      await tester.pump();

      expect(find.text('Kontrol sürüyor, hakkın varsa birazdan görünecek.'), findsOneWidget);
      expect(find.textContaining('bulunamadı'), findsNothing);
      await tester.pump(const Duration(seconds: 3));
      await _disposeTree(tester);
    });
  });
}
