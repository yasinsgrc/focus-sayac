import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Kilit ekranındaki odak bildiriminin yerel köprüsü
/// (`android/.../live/FocusLiveChannel.kt`, DECISIONS R12).
///
/// Bildirimin içeriği metin dışında Dart'tan gitmiyor: yerel taraf kalıcı faz
/// kaydını (`pomodoro_active_phase_v1`) kendisi okuyor. Böylece kilit
/// ekranındaki Duraklat / Devam aynı kaydı değiştirdiğinde iki tarafın ayrı
/// bir "şu an ne oluyor" kopyası tutması gerekmiyor.
///
/// Yalnızca Android'de konuşuyor; testlerde ve diğer platformlarda kanalın
/// karşısında kimse yoksa sessizce geçiyor — bildirim bir kolaylık, seansın
/// kendisi ona bağlı değil.
class FocusLiveChannel {
  const FocusLiveChannel({MethodChannel channel = const MethodChannel(channelName)}) : _channel = channel;

  static const String channelName = 'com.app.odaq/focus_live';

  /// Çeviri dizelerinde yerel tarafın dolduracağı yer tutucu.
  static const String placeholder = '%s';

  final MethodChannel _channel;

  Future<void> render(Map<String, Object> texts) => _invoke('render', texts);

  Future<void> cancel() => _invoke('cancel');

  Future<void> cancelEndAlarm() => _invoke('cancelEndAlarm');

  /// Sistem bu bildirimi gösterir mi: uygulama izni **ve** kanalın kendisi
  /// (kullanıcı yalnızca "Odak sürüyor" kanalını kapatmış olabilir). Karşıda
  /// kimse yoksa `true`: bilinmeyen bir durum için uyarı gösterilmemeli.
  Future<bool> canShow() async {
    if (defaultTargetPlatform != TargetPlatform.android) return true;
    try {
      return await _channel.invokeMethod<bool>('canShow') ?? true;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return true;
    }
  }

  /// Sistemin bu uygulamaya ait bildirim ayarlarını açar.
  Future<void> openSettings() => _invoke('openSettings');

  Future<void> _invoke(String method, [Object? arguments]) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // Widget testleri ve eklentisiz motorlar.
    } on PlatformException {
      // Bildirim gösterilemedi; seans yine sürüyor.
    }
  }
}
