import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:focussayac/core/router/app_router.dart';
import 'package:focussayac/core/theme/app_motion.dart';
import 'package:focussayac/core/widgets/flame_widget.dart';
import 'package:focussayac/domain/flame/flame_tier.dart';
import 'package:focussayac/domain/pomodoro/pomodoro_controller.dart';
import 'package:focussayac/domain/pomodoro/pomodoro_phase.dart';
import 'package:focussayac/domain/pomodoro/pomodoro_stats_providers.dart';
import 'package:focussayac/features/focus_session/focus_session_screen.dart';
import 'package:focussayac/features/focus_session/widgets/session_ring_painter.dart';
import 'package:focussayac/main.dart';
import 'package:focussayac/services/ads/ad_service.dart';
import 'package:focussayac/services/ads/banner_ad_slot.dart';
import 'package:focussayac/services/notifications/notification_service.dart';
import 'package:focussayac/services/storage/app_database.dart';
import 'package:focussayac/services/storage/storage_enums.dart';
import 'package:focussayac/services/storage/storage_providers.dart';

import '../../support/recording_ad_service.dart';

int _id = 0;

/// [count] saatlik tamamlanmış odak geçmişi — `badge_progress_test.dart`daki
/// kalıbın aynısı; alev kademesinin bu geçmişten türediğini kanıtlamak için.
List<PomodoroSession> _hours(int count) => <PomodoroSession>[
      for (int i = 0; i < count; i++)
        PomodoroSession(
          id: ++_id,
          type: SessionType.focus,
          startedAt: DateTime.utc(2026, 3, 1 + i ~/ 3, 6 + i % 3),
          plannedDurationSec: 3600,
          completed: true,
          breakExtensions: 0,
        ),
    ];

/// Fazı sabit tutan ve `tick()` çağrılarını sayan sahte controller. İki işi
/// var: (1) ekran testin ortasında `idle`'a düşüp kendini kapatmasın,
/// (2) tikleyicinin gerçekten durup başladığı gözlemlenebilsin — gerçek
/// controller'da tik yan etkisiz kaldığı için dışarıdan görünmüyor.
class _CountingPomodoroController extends PomodoroController {
  _CountingPomodoroController(this._initialPhase);

  final PomodoroPhase _initialPhase;
  int tickCount = 0;

  @override
  PomodoroPhase build() => _initialPhase;

  @override
  Future<void> tick() async {
    tickCount++;
  }
}

/// `FocusSessionScreen` ağaca girer girmez `WakelockPlus.enable()` çağırıyor;
/// gerçek eklenti testte kayıtlı olmadığı için pigeon kanalı cevapsız kalıyor
/// ve `unawaited` çağrı yakalanmamış asenkron hataya dönüşüyor
/// (`countdown_navigation_test.dart`'taki aynı stub).
void _stubWakelockChannel() {
  const String channel = 'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle';
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
    channel,
    (ByteData? message) async => const StandardMessageCodec().encodeMessage(<Object?>[null]),
  );
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(channel, null),
  );
}

/// Uygulamayı gerçek router'ıyla ayağa kaldırır ve verilen fazla Ekran 03'e
/// gider: Ekran 02 açılışta `idle` olmayan fazı görüp odak ekranını `push`
/// ediyor (aktif seans kurtarma yolu). `pumpAndSettle` kullanılamıyor —
/// geri sayım halkasının `repeat()` animasyonu hiç durmuyor.
Future<_CountingPomodoroController> _pumpFocusSession(
  WidgetTester tester, {
  required PomodoroPhase phase,
  AdService? adService,
  // Alev kademesi taşıma testi için: verilirse `allSessionsProvider` bu
  // geçmişle geçersiz kılınır (badge_progress_test.dart'taki kalıp), yoksa
  // gerçek (boş) veritabanı akışı kullanılır — mevcut testler bu eksene hiç
  // dokunmuyor.
  List<PomodoroSession>? sessions,
}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  _stubWakelockChannel();

  await initializeDateFormatting('tr_TR');
  final AppDatabase database = AppDatabase.forTesting(NativeDatabase.memory());
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  final _CountingPomodoroController controller = _CountingPomodoroController(phase);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        sharedPreferencesProvider.overrideWithValue(prefs),
        adServiceProvider.overrideWithValue(adService ?? AdService.disabled()),
        notificationServiceProvider.overrideWithValue(NotificationService.disabled()),
        onboardingCompletedAtLaunchProvider.overrideWithValue(true),
        pomodoroControllerProvider.overrideWith(() => controller),
        if (sessions != null)
          allSessionsProvider.overrideWith((Ref ref) => Stream<List<PomodoroSession>>.value(sessions)),
      ],
      child: const FocusSayacApp(),
    ),
  );
  await tester.pump();
  for (int i = 0; i < 3; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(find.byType(FocusSessionScreen, skipOffstage: false), findsOneWidget);
  return controller;
}

/// Ekranların `Timer.periodic` tikleyicilerini `dispose()` ile durdurur.
Future<void> _disposeTree(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
}

/// Sistem geri tuşu — `flutter/navigation` kanalının `popRoute` bildirimi,
/// gerçek cihazdaki yolun aynısı (`WidgetsBinding.handlePopRoute`).
Future<void> _pressSystemBack(WidgetTester tester) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute')),
    (ByteData? _) {},
  );
}

/// Her ölçümde yeni bir `Finder`: `FinderBase` sonucunu önbelleklediği için
/// paylaşılan tek bir örnek, ikinci testte ilk testin çöpe gitmiş ağacını
/// döndürüyor.
Finder get _flame => find.byType(FlameWidget, skipOffstage: false);

/// Alevin titreşim dönüşümü — `FlameWidget` içindeki **en içteki** `Transform`
/// (dıştaki `Transform.scale` yalnızca `progress` ile değişiyor, kare kare
/// değil).
Matrix4 _flameFlickTransform(WidgetTester tester) {
  return tester
      .widgetList<Transform>(find.descendant(of: _flame, matching: find.byType(Transform, skipOffstage: false)))
      .last
      .transform;
}

SessionRingPainter _ringPainter(WidgetTester tester) {
  final CustomPaint ring = tester
      .widgetList<CustomPaint>(find.byType(CustomPaint, skipOffstage: false))
      .firstWhere((CustomPaint paint) => paint.painter is SessionRingPainter);
  return ring.painter! as SessionRingPainter;
}

void main() {
  // Regresyon: halka bir dönem sabit `progress` ile çiziliyordu — dolan
  // süreyi göstermiyordu. Süresinin yarısı geçmiş bir odak fazı, halkanın
  // yarısı kadar dolu olmalı.
  testWidgets('odak halkası gerçek ilerlemeyi alıyor', (WidgetTester tester) async {
    await _pumpFocusSession(
      tester,
      phase: PomodoroPhase.focusRunning(
        sessionId: 1,
        examId: null,
        startedAtUtc: DateTime.now().toUtc().subtract(const Duration(minutes: 12, seconds: 30)),
        plannedDurationSec: 25 * 60,
        cyclePosition: 1,
      ),
    );

    // Halka ilk değerine bir kez akıyor (`SettlingProgress`); ölçüm o geçiş
    // bittikten sonra. Saniye tikleyicisi 1sn'de bir kez çalıştığı için bu
    // bekleme ilerlemeyi kayda değer biçimde büyütmüyor.
    await tester.pump(AppMotion.slow);
    expect(_ringPainter(tester).progress, closeTo(0.5, 0.01));

    await _disposeTree(tester);
  });

  // Duraklatılmış faz ilerlemeyi "planlanan − duraklamadaki kalan" üzerinden
  // türetiyor; halka duraklatma anındaki doluluğunda kalmalı (gerçek zaman
  // akmaya devam ederken bile).
  testWidgets('duraklatılmış halka duraklama anındaki doluluğu koruyor', (WidgetTester tester) async {
    await _pumpFocusSession(
      tester,
      phase: PomodoroPhase.focusPaused(
        sessionId: 1,
        examId: null,
        startedAtUtc: DateTime.now().toUtc().subtract(const Duration(minutes: 20)),
        plannedDurationSec: 25 * 60,
        cyclePosition: 1,
        remainingAtPause: const Duration(minutes: 5),
      ),
    );

    await tester.pump(AppMotion.slow);
    final SessionRingPainter painter = _ringPainter(tester);
    expect(painter.progress, closeTo(0.8, 0.001));
    // Duraklatılmışken halka gradyan değil, düz renk (Ekran 03 "meşale soldu").
    expect(painter.gradientColors, isNull);
    expect(painter.solidColor, isNotNull);

    await _disposeTree(tester);
  });

  // Regresyon: tikleyici yalnızca `paused` durumunda durduruluyordu; iOS'ta
  // `inactive`te (uygulama değiştirici, gelen arama) ve pencere gizlendiğinde
  // (`hidden`) boşuna çalışmaya devam ediyordu. `resumed`de ise dönüş anında
  // bir "yakalama tiki" atılmalı — arka planda dolan faz orada kapanıyor.
  testWidgets('tikleyici resumed dışındaki durumlarda duruyor, dönüşte yakalama tiki atıyor',
      (WidgetTester tester) async {
    final _CountingPomodoroController controller = await _pumpFocusSession(
      tester,
      phase: PomodoroPhase.focusRunning(
        sessionId: 1,
        examId: null,
        startedAtUtc: DateTime.now().toUtc(),
        plannedDurationSec: 25 * 60,
        cyclePosition: 1,
      ),
    );

    final int beforeTicks = controller.tickCount;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(controller.tickCount, beforeTicks + 2, reason: 'ön planda her saniye bir tik');

    for (final AppLifecycleState state in <AppLifecycleState>[
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
      await tester.pump();
      final int stopped = controller.tickCount;
      await tester.pump(const Duration(seconds: 3));
      expect(controller.tickCount, stopped, reason: '$state durumunda tikleyici durmalı');

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(controller.tickCount, stopped + 1, reason: '$state → resumed dönüşünde yakalama tiki');
      await tester.pump(const Duration(seconds: 1));
      expect(controller.tickCount, stopped + 2, reason: 'dönüşte tikleyici yeniden kuruluyor');
    }

    await _disposeTree(tester);
  });

  // Geri tuşu seansı ekrandan düşürseydi Ekran 02'nin kurtarma yönlendirmesi
  // yalnızca `initState`te çalıştığı için süren seansa dönüş yolu kalmazdı.
  testWidgets('odak sürerken geri tuşu ekranı kapatmıyor, iptal onayını açıyor',
      (WidgetTester tester) async {
    await _pumpFocusSession(
      tester,
      phase: PomodoroPhase.focusRunning(
        sessionId: 1,
        examId: null,
        startedAtUtc: DateTime.now().toUtc(),
        plannedDurationSec: 25 * 60,
        cyclePosition: 1,
      ),
    );

    await _pressSystemBack(tester);
    for (int i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.byType(FocusSessionScreen, skipOffstage: false), findsOneWidget);
    expect(find.text('SERİYİ KIRIYORSUN'), findsOneWidget);

    await _disposeTree(tester);
  });

  // Molanın kendi çıkışı var ("ODAĞA DÖN"); geri tuşu molayı da ekrandan
  // düşürmemeli, ama odak fazının iptal onayını da açmamalı.
  testWidgets('molada geri tuşu ekranı kapatmıyor', (WidgetTester tester) async {
    await _pumpFocusSession(
      tester,
      phase: PomodoroPhase.breakRunning(
        sessionId: 2,
        examId: null,
        isLong: false,
        startedAtUtc: DateTime.now().toUtc(),
        plannedDurationSec: 5 * 60,
        cyclePosition: 1,
        extensionsUsed: 0,
      ),
    );

    await _pressSystemBack(tester);
    for (int i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.byType(FocusSessionScreen, skipOffstage: false), findsOneWidget);
    expect(find.text('SERİYİ KIRIYORSUN'), findsNothing);

    await _disposeTree(tester);
  });

  // SPEC.md §7.1 + §10 DoD: "Ekran 03'te hiçbir reklam isteği atılmıyor" —
  // banner gizlenmiyor, **hiç istenmiyor**.
  //
  // Ekran 03'e Ekran 02 üzerinden geliniyor (aktif seans kurtarma yolu) ve
  // Ekran 02 `push` edildiği için yığında kalıyor; oradaki yuvanın **bir**
  // isteği meşru (SPEC §7.1 banner'a izin verilen iki ekrandan biri). Bu
  // yüzden ölçüt "sıfır istek" değil, odak ekranının kendisinin hiç yuva
  // içermemesi ve geldikten sonra sayının artmaması.
  testWidgets("Ekran 03'te hiçbir reklam isteği atılmıyor", (WidgetTester tester) async {
    final RecordingAdService adService = RecordingAdService();

    await _pumpFocusSession(
      tester,
      adService: adService,
      phase: PomodoroPhase.focusRunning(
        sessionId: 1,
        examId: null,
        startedAtUtc: DateTime.now().toUtc(),
        plannedDurationSec: 25 * 60,
        cyclePosition: 1,
      ),
    );

    expect(
      find.descendant(
        of: find.byType(FocusSessionScreen, skipOffstage: false),
        matching: find.byType(BannerAdSlot, skipOffstage: false),
      ),
      findsNothing,
    );
    // Prototipin `interstitial · 3 pomodoroda 1` yer tutucusu da kalktı;
    // gerçek interstitial ekranın üstünde değil, tam ekran açılıyor.
    expect(find.textContaining('interstitial', skipOffstage: false), findsNothing);
    expect(adService.interstitialRequests, 0);

    final int bannerRequestsOnArrival = adService.bannerRequests;
    for (int i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(adService.bannerRequests, bannerRequestsOnArrival);

    await _disposeTree(tester);
  });

  // "reklam gizli" = "reklam gösterilebilirdi ama odakta göstermiyoruz".
  // Reklam zaten istenemiyorsa (premium / onay yok) etiket ağaca hiç girmiyor.
  group('"reklam gizli" etiketi', () {
    Future<void> pumpWith(WidgetTester tester, AdService adService) => _pumpFocusSession(
          tester,
          adService: adService,
          phase: PomodoroPhase.focusRunning(
            sessionId: 1,
            examId: null,
            startedAtUtc: DateTime.now().toUtc(),
            plannedDurationSec: 25 * 60,
            cyclePosition: 1,
          ),
        );

    Finder adHidden() => find.text('reklam gizli', skipOffstage: false);

    testWidgets('premium iken yok', (WidgetTester tester) async {
      await pumpWith(tester, RecordingAdService(isPremium: true));
      expect(adHidden(), findsNothing);
      await _disposeTree(tester);
    });

    testWidgets('canRequestAds false iken (onay yok) yok', (WidgetTester tester) async {
      await pumpWith(tester, RecordingAdService(consentAllowsAds: false));
      expect(adHidden(), findsNothing);
      await _disposeTree(tester);
    });

    testWidgets('canRequestAds true iken var', (WidgetTester tester) async {
      await pumpWith(tester, RecordingAdService());
      expect(adHidden(), findsOneWidget);
      await _disposeTree(tester);
    });
  });

  // SPEC.md §6 kural 5: "`RepaintBoundary` ile meşale/halkayı ayır". İki sınır
  // var — dıştaki alevi 72px sayaç metninden ayırıyor (yoksa `Transform`un
  // kare başına `markNeedsPaint`i saati de yeniden çizdiriyordu), içteki
  // `Transform`u bileşikleştirip alev gövdesinin rasterini saklıyor.
  testWidgets('süren seansta alev titriyor ve kendi katmanında duruyor', (WidgetTester tester) async {
    await _pumpFocusSession(
      tester,
      phase: PomodoroPhase.focusRunning(
        sessionId: 1,
        examId: null,
        startedAtUtc: DateTime.now().toUtc(),
        plannedDurationSec: 25 * 60,
        cyclePosition: 1,
      ),
    );

    final Finder boundaries = find.descendant(of: _flame, matching: find.byType(RepaintBoundary, skipOffstage: false));
    expect(boundaries, findsNWidgets(2));
    expect(
      find.descendant(of: boundaries.first, matching: find.byType(Text, skipOffstage: false)),
      findsNothing,
      reason: 'sayaç metni alevin sınırının içinde kalmamalı',
    );

    final Matrix4 before = _flameFlickTransform(tester);
    await tester.pump(const Duration(milliseconds: 300));
    expect(_flameFlickTransform(tester), isNot(before));

    await _disposeTree(tester);
  });

  // SPEC.md §6: ekran 25 dakika wakelock ile açık kalıyor ve duraklatılmış bir
  // seans süresiz durabiliyor — o hâlde kare üretecek bir animasyon kalmamalı.
  // §6.4'ün "meşale çalışmaya devam eder" istisnası **süren** seans için.
  testWidgets('duraklatılmış seansta alev titremiyor', (WidgetTester tester) async {
    await _pumpFocusSession(
      tester,
      phase: PomodoroPhase.focusPaused(
        sessionId: 1,
        examId: null,
        startedAtUtc: DateTime.now().toUtc().subtract(const Duration(minutes: 5)),
        plannedDurationSec: 25 * 60,
        cyclePosition: 1,
        remainingAtPause: const Duration(minutes: 20),
      ),
    );

    final Matrix4 before = _flameFlickTransform(tester);
    // Saniye tikleyicisi bu süre içinde ekranı iki kez yeniden kuruyor; alev
    // yine de aynı karede donmuş olmalı.
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(_flameFlickTransform(tester), before);

    await _disposeTree(tester);
  });

  // Kalıcılık vaadi: 62 saatlik geçmişte alev K6dan başlar; seans
  // ilerlemesi ne olursa olsun K6nın ölçeğinde kalır.
  testWidgets('alev kademe tabanını taşıyor', (WidgetTester tester) async {
    await _pumpFocusSession(
      tester,
      phase: PomodoroPhase.focusRunning(
        sessionId: 1,
        examId: null,
        startedAtUtc: DateTime.now().toUtc(),
        plannedDurationSec: 25 * 60,
        cyclePosition: 1,
      ),
      sessions: _hours(62),
    );

    final FlameWidget flame = tester.widget<FlameWidget>(_flame);
    expect(flame.tier.index, 6);
    expect(flame.tier.scale, kFlameTierLadder[5].scale);

    await _disposeTree(tester);
  });
}
