import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/notifications/notification_service.dart';
import '../pomodoro/pomodoro_controller.dart';

final NotifierProvider<NotificationAccess, bool> notificationAccessProvider =
    NotifierProvider<NotificationAccess, bool>(NotificationAccess.new);

/// Sistem bildirimlere izin veriyor mu (DECISIONS R16). `true` başlıyor:
/// durum okunana kadar uyarı yanıp sönmesin.
///
/// Ekran 07'nin "Bildirimler" anahtarından ayrı: o uygulamanın kendi tercihi,
/// bu telefonun kararı. İzin yalnızca Ekran 01'de isteniyordu; orada
/// verilmediyse seans kilit ekranında hiç görünmüyor ve uygulama bunu
/// söylemiyordu.
class NotificationAccess extends Notifier<bool> {
  @override
  bool build() => true;

  NotificationService get _service => ref.read(notificationServiceProvider);

  /// Durumu sistemden okur. [ask] ise ve bu çalışmada henüz sorulmadıysa izin
  /// diyaloğunu da açar. İzin yeni geldiyse süren seansın bildirimi çiziliyor.
  Future<void> refresh({bool ask = false}) async {
    bool allowed = await _service.systemAllowsNotifications();
    if (!ref.mounted) return;
    if (!allowed && ask && !_service.askedThisRun) {
      state = false;
      allowed = await _service.askNotificationPermission();
      if (!ref.mounted) return;
    }
    final bool regained = allowed && !state;
    state = allowed;
    if (regained) await ref.read(pomodoroControllerProvider.notifier).repostOngoing();
  }

  /// "Bildirimleri aç" dokunuşu: önce sistem diyaloğu, o artık açılmıyorsa
  /// telefonun ayar sayfası. Dönüşte ekranlar [refresh] çağırıyor.
  Future<void> enable() async {
    if (!_service.askedThisRun) {
      await refresh(ask: true);
      return;
    }
    await _service.openSystemSettings();
  }
}
