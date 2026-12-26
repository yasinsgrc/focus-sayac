import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:focussayac/domain/notifications/notification_access.dart';
import 'package:focussayac/domain/pomodoro/pomodoro_controller.dart';
import 'package:focussayac/domain/pomodoro/pomodoro_phase.dart';
import 'package:focussayac/services/notifications/notification_service.dart';

class _FakeService extends NotificationService {
  _FakeService({required this.allowed, this.grantOnAsk = false}) : super.disabled();

  bool allowed;
  final bool grantOnAsk;
  int asks = 0;
  int settingsOpened = 0;

  @override
  bool get askedThisRun => asks > 0;

  @override
  Future<bool> systemAllowsNotifications() async => allowed;

  @override
  Future<bool> askNotificationPermission() async {
    asks++;
    if (grantOnAsk) allowed = true;
    return allowed;
  }

  @override
  Future<void> openSystemSettings() async => settingsOpened++;
}

class _Controller extends PomodoroController {
  static int reposts = 0;

  @override
  PomodoroPhase build() => const PomodoroPhase.idle();

  @override
  Future<void> repostOngoing() async => reposts++;
}

/// DECISIONS R16: izin yalnızca Ekran 01'de isteniyordu; verilmediyse seans
/// kilit ekranında hiç görünmüyor ve uygulama bunu söylemiyordu.
void main() {
  setUp(() => _Controller.reposts = 0);

  (ProviderContainer, NotificationAccess) make(_FakeService service) {
    final ProviderContainer container = ProviderContainer(
      overrides: [
        notificationServiceProvider.overrideWithValue(service),
        pomodoroControllerProvider.overrideWith(_Controller.new),
      ],
    );
    addTearDown(container.dispose);
    container.listen(notificationAccessProvider, (bool? _, bool _) {});
    return (container, container.read(notificationAccessProvider.notifier));
  }

  test('izin verilince süren seansın bildirimi hemen çiziliyor', () async {
    final _FakeService service = _FakeService(allowed: false, grantOnAsk: true);
    final (ProviderContainer container, NotificationAccess access) = make(service);
    await access.refresh(ask: true);
    expect(service.asks, 1);
    expect(container.read(notificationAccessProvider), isTrue);
    expect(_Controller.reposts, 1);
  });

  test('reddedilince ikinci kez kendiliğinden sorulmuyor, dokunuş ayarı açıyor', () async {
    final _FakeService service = _FakeService(allowed: false);
    final (ProviderContainer container, NotificationAccess access) = make(service);
    await access.refresh(ask: true);
    await access.refresh(ask: true);
    expect(service.asks, 1);
    expect(container.read(notificationAccessProvider), isFalse);

    await access.enable();
    expect(service.settingsOpened, 1);

    // Ayarlardan açıp dönünce.
    service.allowed = true;
    await access.refresh();
    expect(container.read(notificationAccessProvider), isTrue);
    expect(_Controller.reposts, 1);
  });

  test('izin zaten varsa ne soruluyor ne yeniden çiziliyor', () async {
    final _FakeService service = _FakeService(allowed: true);
    final (ProviderContainer container, NotificationAccess access) = make(service);
    await access.refresh(ask: true);
    expect(service.asks, 0);
    expect(container.read(notificationAccessProvider), isTrue);
    expect(_Controller.reposts, 0);
  });
}
