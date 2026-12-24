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
