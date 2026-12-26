import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:focussayac/core/router/app_router.dart';
import 'package:focussayac/domain/pomodoro/pomodoro_controller.dart';
import 'package:focussayac/domain/pomodoro/pomodoro_phase.dart';
import 'package:focussayac/features/focus_session/focus_session_screen.dart';
import 'package:focussayac/main.dart';
import 'package:focussayac/services/ads/ad_service.dart';
import 'package:focussayac/services/notifications/notification_service.dart';
import 'package:focussayac/services/storage/app_database.dart';
import 'package:focussayac/services/storage/storage_providers.dart';

/// DECISIONS R12: odak sürerken ekranı açık tutmak artık bir tercih ve
/// varsayılanı kapalı. Kalan süre kilit ekranındaki bildirimde akıyor; ekran
/// kendiliğinden kapanabiliyor (pil, parlaklık).
class _FixedPomodoroController extends PomodoroController {
  @override
  PomodoroPhase build() => PomodoroPhase.focusRunning(
        sessionId: 1,
        examId: null,
        startedAtUtc: DateTime.now().toUtc(),
        plannedDurationSec: 1500,
        cyclePosition: 1,
      );

  @override
  Future<void> tick() async {}
}

/// Bildirim izni olmayan bir telefon (DECISIONS R16).
class _BlockedNotifications extends NotificationService {
  _BlockedNotifications() : super.disabled();

  int asks = 0;
  int settingsOpened = 0;

  @override
  bool get askedThisRun => asks > 0;

  @override
  Future<bool> systemAllowsNotifications() async => false;

  @override
  Future<bool> askNotificationPermission() async {
    asks++;
    return false;
  }

  @override
  Future<void> openSystemSettings() async => settingsOpened++;
}

const String _wakelockChannel = 'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle';

void main() {
  late int wakelockToggles;

  Future<AppDatabase> pumpFocus(
    WidgetTester tester, {
    required bool keepScreenOn,
    NotificationService? notifications,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    wakelockToggles = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
      _wakelockChannel,
      (ByteData? message) async {
        wakelockToggles++;
        return const StandardMessageCodec().encodeMessage(<Object?>[null]);
      },
    );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMessageHandler(_wakelockChannel, null),
    );

    await initializeDateFormatting('tr_TR');
    final AppDatabase database = AppDatabase.forTesting(NativeDatabase.memory());
    await tester.runAsync(
      () => database.appSettingsDao.updateSettings(
        AppSettingsTableCompanion(
          keepScreenOn: Value<bool>(keepScreenOn),
          onboardingCompleted: const Value<bool>(true),
        ),
      ),
    );
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final SharedPreferences prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          sharedPreferencesProvider.overrideWithValue(prefs),
          adServiceProvider.overrideWithValue(AdService.disabled()),
          notificationServiceProvider.overrideWithValue(notifications ?? NotificationService.disabled()),
          onboardingCompletedAtLaunchProvider.overrideWithValue(true),
          pomodoroControllerProvider.overrideWith(_FixedPomodoroController.new),
        ],
        child: const FocusSayacApp(),
      ),
    );
    await tester.pump();
    for (int i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(FocusSessionScreen, skipOffstage: false), findsOneWidget);
    return database;
  }

  Future<void> disposeTree(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('varsayılanda ekran açık tutulmuyor, ipucu kilit ekranını söylüyor', (WidgetTester tester) async {
    await pumpFocus(tester, keepScreenOn: false);

    expect(wakelockToggles, 0);
    expect(find.text('Ekranı kilitleyebilirsin · sayaç kilit ekranında'), findsOneWidget);

    await disposeTree(tester);
    expect(wakelockToggles, 0, reason: 'hiç alınmayan kilit bırakılmıyor');
  });

  testWidgets('telefon bildirime izin vermiyorsa uyarı kalıyor ve dokununca izin istiyor', (WidgetTester tester) async {
    final _BlockedNotifications service = _BlockedNotifications();
    await pumpFocus(tester, keepScreenOn: false, notifications: service);
    // İzin denetimi ayarı veritabanından okuyor.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pump();

    final Finder warning = find.text('Sayaç kilit ekranında görünmüyor · Bildirimleri aç');
    expect(warning, findsOneWidget);
    expect(service.asks, 1, reason: 'seans anında bir kez soruluyor');
    await tester.pump(const Duration(seconds: 8));
    await tester.pump(const Duration(seconds: 1));
    final AnimatedOpacity opacity =
        tester.widget(find.ancestor(of: warning, matching: find.byType(AnimatedOpacity)).first);
    expect(opacity.opacity, 1, reason: 'eksik bir izin ipucu gibi sönmemeli');

    await tester.tap(warning);
    await tester.pump();
    expect(service.settingsOpened, 1);

    await disposeTree(tester);
  });

  testWidgets('tercih açıkken ekran açık tutuluyor ve çıkışta bırakılıyor', (WidgetTester tester) async {
    await pumpFocus(tester, keepScreenOn: true);

    expect(wakelockToggles, 1);
    expect(find.text('Ekran açık kalır · bitişte bildirim kurulu'), findsOneWidget);

    await disposeTree(tester);
    expect(wakelockToggles, 2);
  });
}
