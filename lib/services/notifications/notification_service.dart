import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../core/l10n/l10n_providers.dart';
// Dönüş bildirimi kademe adını Ekran 02'nin şeridiyle aynı kaynaktan kuruyor;
// `domain/flame` de `domain/time` gibi saf bir yaprak (yalnızca ARB'ye bağlı),
// o yüzden bu bağımlılık da aşağıdaki sınırı çiğnemiyor.
import '../../domain/flame/flame_tier.dart';
// Haftalık kapanış "hedef tuttu mu" sorusunu Ekran 02'nin çubuğuyla aynı
// sınıftan soruyor (ROADMAP madde 42); `weekly_goal.dart` hiçbir şey import
// etmeyen saf bir yaprak, aşağıdaki sınırı o da çiğnemiyor.
import '../../domain/stats/weekly_goal.dart';
// Bildirim gövdesi "Bu hafta 6 saat odaklandın" cümlesini hikâye kartıyla aynı
// kaynaktan kuruyor; `domain/time` saf bir yaprak olduğu için bu bağımlılık
// `NotificationPreferences`in `services/storage`den kaçındığı sınıfa girmiyor.
import '../../domain/time/duration_formatter.dart';
import '../../l10n/gen/app_localizations.dart';
import 'focus_live_channel.dart';

/// Durum çubuğu ikonunun Android kaynak adı (`res/drawable-*/ic_notification.png`).
///
/// Eklenti bunu `Resources.getIdentifier(name, "drawable", paket)` ile çözüyor,
/// yani **çıplak** ad bekliyor — `@drawable/...` XML söz dizimidir, aramada `0`
/// döner ve `invalid_icon` fırlatır. Sabit `notification_icon_sync_test`
/// tarafından kaynak ağacıyla karşılaştırılıyor.
const String kNotificationIconResource = 'ic_notification';

/// SPEC.md §3 Ekran 12'nin tek sahibi olan Riverpod sağlayıcı. `main.dart`
/// gerçek [NotificationService] örneğiyle geçersiz kılar; SPEC §1'in
/// "singleton servisler yasak" kuralı gereği elle yazılmış statik bir
/// singleton yerine `appDatabaseProvider`/`sharedPreferencesProvider` ile
/// aynı DI kalıbı kullanılıyor (Faz 6 kararı).
final Provider<NotificationService> notificationServiceProvider = Provider<NotificationService>((Ref ref) {
  throw UnimplementedError('notificationServiceProvider main.dart içinde override edilmeli.');
});

/// `AppSettings`in bildirim gönderimini etkileyen alanlarının, depolama
/// katmanından bağımsız görünümü (SPEC.md §4 / Ekran 07). `AppSettingsTableData`
/// doğrudan kullanılmıyor ki `services/notifications` `services/storage`'a
/// bağlanmasın; eşleme tek yerde, `main.dart`'ta yapılır.
class NotificationPreferences {
  const NotificationPreferences({
    required this.notificationsEnabled,
    required this.soundEnabled,
    required this.streakReminderEnabled,
    this.weeklySummaryEnabled = true,
  });

  /// Ayar okuyamayan bağlamlar (testler, [NotificationService.disabled]) için
  /// varsayılan — `AppSettingsTable`ın kolon varsayılanlarıyla aynı.
  const NotificationPreferences.allEnabled()
      : notificationsEnabled = true,
        soundEnabled = true,
        streakReminderEnabled = true,
        weeklySummaryEnabled = true;

  /// Ana anahtar: kapalıyken hiçbir bildirim **gönderilmez** (iptaller yine
  /// çalışır, bkz. [NotificationService]).
  final bool notificationsEnabled;
  final bool soundEnabled;

  /// Yalnızca "seri riski" tipini kapatır; diğer tipler açık kalır.
  final bool streakReminderEnabled;

  /// Yalnızca "haftalık kapanış" tipini kapatır. Varsayılanı olan tek alan:
  /// kolon sonradan eklendi ve bu sınıfı doğrudan kuran tek testin
  /// (`notification_service_test.dart`) sınamadığı bir davranış için oraya yeni
  /// bir argüman taşımak gürültü olurdu — `AppSettingsTable`daki kolon
  /// varsayılanı da `true`.
  final bool weeklySummaryEnabled;
}

/// Her gönderim anında güncel ayarları okur. `AppSettings` tek satırlık bir
/// tablo olduğu için okuma ucuz; anlık görüntüyü serviste önbelleğe almak
/// yerine her çağrıda okumak, ayar değiştiğinde servisi haberdar edecek ayrı
/// bir senkronizasyon yolu gerekmemesini sağlıyor.
typedef NotificationPreferencesReader = Future<NotificationPreferences> Function();

/// SPEC.md Ekran 12'nin dört bildirim tipi: seans bitişi, seri riski, rozet,
/// kalıcı ("Odak · n. pomodoro"). Gerçek platform kanalını yalnızca
/// [NotificationService.new] açar; [NotificationService.disabled] (testler
/// için) tüm çağrıları no-op yapar — `AppDatabase.forTesting` ile aynı kalıp.
///
/// SPEC.md Ekran 07'nin "Bildirimler"/"Ses" anahtarları ve
/// `streakReminderEnabled` burada, tek noktada uygulanır — çağıranların her
/// birinde ayrı ayrı değil (`PomodoroController`, `BadgeUnlockService` ve
/// `main.dart` üç ayrı çağıran; kontrolü onlara dağıtmak birinin
/// unutulmasına açık kapı bırakırdı).
///
/// **İptaller bilinçli olarak kapıdan muaf:** kullanıcı seans sürerken
/// bildirimleri kapatırsa, o seansın bekleyen/kalıcı kaydını temizleyecek
/// olan yine `cancel*` çağrılarıdır — onları da kapatmak, kapatma anında
/// ekranda duran kalıcı bildirimi kalıcı olarak orada bırakırdı.
class NotificationService {
  NotificationService({
    required AppLocalizations l10n,
    NotificationPreferencesReader? readPreferences,
    FocusLiveChannel? live,
  })  : _l10n = l10n,
        _plugin = FlutterLocalNotificationsPlugin(),
        _readPreferences = readPreferences ?? _allEnabled,
        _live = live ?? const FocusLiveChannel();

  NotificationService.disabled({AppLocalizations? l10n, NotificationPreferencesReader? readPreferences})
      : _l10n = l10n ?? _fallbackL10n,
        _plugin = null,
        _readPreferences = readPreferences ?? _allEnabled,
        _live = const FocusLiveChannel();

  static Future<NotificationPreferences> _allEnabled() async => const NotificationPreferences.allEnabled();

  /// [NotificationService.disabled] hiçbir şey göndermediği için metinlere de
  /// ihtiyacı yok; yine de alan `late` olmasın diye uygulamanın tek diliyle
  /// dolduruluyor (testlerin her `disabled()` çağrısına ARB örneği taşımasına
  /// gerek kalmıyor).
  static final AppLocalizations _fallbackL10n = lookupAppLocalizations(kAppLocale);

  /// SPEC.md Ekran 12: dört bildirim metni **birebir** ARB'den. Servisin
  /// `BuildContext`i yok (bildirim ekran açık değilken de kuruluyor), bu yüzden
  /// örnek kurulumda veriliyor — `core/l10n/l10n_providers.dart` ile aynı kaynak.
  final AppLocalizations _l10n;
  final FlutterLocalNotificationsPlugin? _plugin;
  final NotificationPreferencesReader _readPreferences;
  final FocusLiveChannel _live;
  tz.Location? _istanbul;

  /// Bildirime basıldığında gelen yükler. `broadcast`: dinleyici
  /// (`NotificationLaunchScope`) ilk kareden sonra bağlanıyor, servis ise
  /// `runApp`tan önce kuruluyor — tek abonelikli bir kanal o aralıkta gelen
  /// olayı dinleyicisiz bulurdu. Uygulama ömrü boyunca açık kalıyor, o yüzden
  /// kapatılmıyor (servisin kendisi de hiç `dispose` edilmiyor).
  final StreamController<String> _taps = StreamController<String>.broadcast();

  /// Dokunulan bildirimlerin yükü (`RoutePaths` ile birebir aynı yol dizesi).
  Stream<String> get tappedPayloads => _taps.stream;

  static const int _sessionEndNotificationId = 1001;
  static const int _ongoingFocusNotificationId = 1002;
  static const int _streakRiskNotificationId = 1003;
  static const int _breakEndNotificationId = 1004;
  static const int _weeklySummaryNotificationId = 1005;
  static const int _comebackNotificationId = 1006;

  /// Haftalık kapanış bildirimine basıldığında açılacak ekran. Dokunuş
  /// `WidgetLaunchScope` ile aynı dili konuşuyor: yük, `RoutePaths` ile birebir
  /// aynı yol dizesi — böylece iki giriş kapısı (widget ve bildirim) tek bir
  /// eşleme tablosunu paylaşıyor.
  static const String weeklySummaryPayload = '/stats';

  /// SPEC.md Ekran 07 "Ses" anahtarının Android karşılığı. Bir kanalın ses
  /// ayarı **oluşturulduktan sonra değiştirilemez** (Android 8+: kanal
  /// ayarları kullanıcıya aittir, uygulama `playSound`'u sonradan
  /// güncelleyemez). Bu yüzden aynı kanalın `playSound: false` ikizi ayrı bir
  /// kanal kimliğiyle tanımlanıyor ve gönderim anında ayara göre biri
  /// seçiliyor; tek kanalda bayrağı çevirmek ilk kurulumdan sonra hiçbir
  /// etki yaratmazdı. "Kalıcı" bildirimin zaten sesi yok (SPEC Ekran 12),
  /// bu yüzden onun sessiz ikizi yok.
  /// Kanal kimlikleri kullanıcıya görünmez ve **değiştirilmemeli** (Android
  /// kanalı ilk oluşturulduğu kimlikle tanır); ad/açıklama ise Android'in
  /// bildirim ayarlarında görünen kullanıcı metni, o yüzden ARB'den geliyor.
  /// `const` olamamalarının tek sebebi bu — davranışları değişmedi.
  AndroidNotificationDetails get _sessionEndAndroidDetails => AndroidNotificationDetails(
        'session_end',
        _l10n.notificationChannelSessionEndName,
        channelDescription: _l10n.notificationChannelSessionEndDescription,
        importance: Importance.high,
        priority: Priority.high,
      );

  AndroidNotificationDetails get _sessionEndSilentAndroidDetails => AndroidNotificationDetails(
        'session_end_silent',
        _l10n.notificationChannelSessionEndSilentName,
        channelDescription: _l10n.notificationChannelSessionEndSilentDescription,
        importance: Importance.high,
        priority: Priority.high,
        playSound: false,
      );

  AndroidNotificationDetails get _streakRiskAndroidDetails => AndroidNotificationDetails(
        'streak_risk',
        _l10n.notificationChannelStreakRiskName,
        channelDescription: _l10n.notificationChannelStreakRiskDescription,
      );

  AndroidNotificationDetails get _streakRiskSilentAndroidDetails => AndroidNotificationDetails(
        'streak_risk_silent',
        _l10n.notificationChannelStreakRiskSilentName,
        channelDescription: _l10n.notificationChannelStreakRiskSilentDescription,
        playSound: false,
      );

  AndroidNotificationDetails get _badgeAndroidDetails => AndroidNotificationDetails(
        'badge_unlocked',
        _l10n.notificationChannelBadgeName,
        channelDescription: _l10n.notificationChannelBadgeDescription,
      );

  AndroidNotificationDetails get _badgeSilentAndroidDetails => AndroidNotificationDetails(
        'badge_unlocked_silent',
        _l10n.notificationChannelBadgeSilentName,
        channelDescription: _l10n.notificationChannelBadgeSilentDescription,
        playSound: false,
      );

  AndroidNotificationDetails get _weeklySummaryAndroidDetails => AndroidNotificationDetails(
        'weekly_summary',
        _l10n.notificationChannelWeeklySummaryName,
        channelDescription: _l10n.notificationChannelWeeklySummaryDescription,
      );

  AndroidNotificationDetails get _weeklySummarySilentAndroidDetails => AndroidNotificationDetails(
        'weekly_summary_silent',
        _l10n.notificationChannelWeeklySummarySilentName,
        channelDescription: _l10n.notificationChannelWeeklySummarySilentDescription,
        playSound: false,
      );

  /// `timezone` veritabanını yükler ve platform kanalını başlatır. İzin
  /// **istemez**: açılışta hiçbir bağlam vermeden sistem diyaloğu açmak,
  /// SPEC.md Ekran 01'in işi olan "neden gerekli" anlatısını atlıyordu. İzin
  /// isteği [requestPermissions]'a ayrıldı ve onboarding'den tetikleniyor
  /// (Faz 10, "aynı servis tekrar kullanılacak" — Faz 6 kararı). Kanal
  /// başlatma açılışta kalıyor: kurulmuş bildirimlerin iptali izinden
  /// bağımsız çalışmalı.
  Future<void> initialize() async {
    final FlutterLocalNotificationsPlugin? plugin = _plugin;
    if (plugin == null) return;
    tz_data.initializeTimeZones();
    _istanbul = tz.getLocation('Europe/Istanbul');
    // Görsel Kimlik 04: durum çubuğu ikonu tek renk + alfa olmak zorunda.
    // `@mipmap/ic_launcher` tam renkli olduğu için Android onu düz beyaz bir
    // lekeye indirgiyordu; `ic_notification` işaretin siluetini taşıyor.
    // Buradaki değer varsayılan: `AndroidNotificationDetails`lerin hiçbiri
    // `icon:` geçmiyor, hepsi bunu miras alıyor.
    const AndroidInitializationSettings androidInit = AndroidInitializationSettings(kNotificationIconResource);
    await plugin.initialize(
      settings: const InitializationSettings(android: androidInit),
      onDidReceiveNotificationResponse: _handleResponse,
    );
  }

  void _handleResponse(NotificationResponse response) {
    final String? payload = response.payload;
    // Yüksüz bildirimler (seans bitişi, mola, rozet) uygulamayı yalnızca
    // açıyor; gidecekleri özel bir yer yok, o yüzden sessizce geçiliyor.
    if (payload == null || payload.isEmpty) return;
    _taps.add(payload);
  }

  /// Uygulama **kapalıyken** bildirime basılarak açıldıysa o dokunuşun yükü.
  /// `onDidReceiveNotificationResponse` bu durumda tetiklenmiyor: soğuk
  /// başlangıçta kanal, olay düşerken henüz kurulmamış oluyor. `home_widget`in
  /// `initiallyLaunchedFromHomeWidget`iyle aynı rol.
  Future<String?> launchPayload() async {
    final FlutterLocalNotificationsPlugin? plugin = _plugin;
    if (plugin == null) return null;
    final NotificationAppLaunchDetails? details = await plugin.getNotificationAppLaunchDetails();
    if (details == null || !details.didNotificationLaunchApp) return null;
    final String? payload = details.notificationResponse?.payload;
    return payload == null || payload.isEmpty ? null : payload;
  }

  /// SPEC.md Ekran 01 "İZİN VER VE BAŞLA": `POST_NOTIFICATIONS` →
  /// `SCHEDULE_EXACT_ALARM` **sırayla**. İkisi de reddedilse uygulama tam
  /// çalışmaya devam ettiği için (SPEC DoD) dönüş değeri yok — çağıran akış
  /// sonuca göre dallanmıyor, yalnızca sırayı bekliyor.
  Future<void> requestPermissions() async {
    final FlutterLocalNotificationsPlugin? plugin = _plugin;
    if (plugin == null) return;
    _askedThisRun = true;
    final AndroidFlutterLocalNotificationsPlugin? android = plugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await android?.requestNotificationsPermission();
    await android?.requestExactAlarmsPermission();
  }

  /// Sistem diyaloğu bu çalışmada soruldu mu. Kalıcı değil: Android yedeği
  /// geri yüklediğinde kayıtlar geliyor ama **izin gelmiyor**, kalıcı bir
  /// "soruldu" işareti o kullanıcıya bir daha hiç sormazdı. Israrı sistemin
  /// kendisi kesiyor (iki retten sonra diyalog açılmıyor).
  bool _askedThisRun = false;
  bool get askedThisRun => _askedThisRun;

  /// Sistem odak bildirimini gösterir mi (izin + kanal, DECISIONS R16).
  Future<bool> systemAllowsNotifications() async => _plugin == null || await _live.canShow();

  /// Yalnızca bildirim iznini ister, sonucu döndürür. Onboarding'de "Şimdi
  /// değil" diyen ya da izni hiç sorulmamış kullanıcı için, seans anında.
  Future<bool> askNotificationPermission() async {
    final FlutterLocalNotificationsPlugin? plugin = _plugin;
    if (plugin == null) return true;
    _askedThisRun = true;
    try {
      await plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
    } on PlatformException {
      // Zaten açık bir istek var; sonuç aşağıda okunuyor.
    }
    return systemAllowsNotifications();
  }

  Future<void> openSystemSettings() async {
    if (_plugin != null) await _live.openSettings();
  }

  tz.Location get _location => _istanbul ?? (_istanbul = tz.getLocation('Europe/Istanbul'));

  /// Gönderim kapısı: ana anahtar kapalıysa `null` döner ve çağıran metot
  /// hiçbir şey göndermeden çıkar. Açıksa dönen [NotificationPreferences]
  /// hangi kanalın (sesli/sessiz) kullanılacağını da belirler.
  Future<NotificationPreferences?> _allowedPreferences() async {
    final NotificationPreferences preferences = await _readPreferences();
    return preferences.notificationsEnabled ? preferences : null;
  }

  /// Zamanlanan üç bildirimin tek çıkışı. Kesin alarm (`exactAllowWhileIdle`)
  /// Android 12+'ta `SCHEDULE_EXACT_ALARM` izni ister; izin verilmemişse
  /// eklenti `PlatformException(exact_alarms_not_permitted)` **fırlatır**.
  ///
  /// Bu hata çağıranlara sızmamalı: SPEC.md Ekran 01 "ikisi de reddedilse
  /// uygulama tam çalışmaya devam eder" diyor, oysa fırlayan hata
  /// `PomodoroController.startFocus`/`_completeFocus`'u ortasından kesiyordu —
  /// odak tamamlanışında rozet değerlendirmesi (`BadgeUnlockService`), haptik
  /// ve interstitial hiç çalışmıyordu. Kapıyı burada, tek noktada tutmak
  /// üç çağıranın her birine ayrı `try` dağıtmaktan güvenli (ana anahtar ve
  /// sesli/sessiz kanal seçimi de aynı gerekçeyle burada).
  ///
  /// Sessizce yutmak yerine kesin olmayan moda düşülüyor: `inexact` alarm izin
  /// istemiyor, bildirim yine geliyor — yalnızca Android'in takdirine bağlı
  /// bir gecikmeyle. Bildirimi tümden atmak, izni vermeyen kullanıcıyı
  /// seansın bittiğinden habersiz bırakırdı.
  Future<void> _zonedSchedule(
    FlutterLocalNotificationsPlugin plugin, {
    required int id,
    required String title,
    required String body,
    required tz.TZDateTime scheduledDate,
    required NotificationDetails notificationDetails,
    String? payload,
  }) async {
    try {
      await plugin.zonedSchedule(
        id: id,
        title: title,
        body: body,
        scheduledDate: scheduledDate,
        notificationDetails: notificationDetails,
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        payload: payload,
      );
    } on PlatformException catch (error) {
      // Kod ayrımı yok (R16): bazı üreticiler alarm sınırını ya da iznini
      // başka bir hatayla bildiriyor ve hata çağırana sızınca odak ekranı
      // hiç açılmıyordu. İkinci deneme de olmazsa seans bildirimsiz sürüyor.
      debugPrint('Kesin alarm kurulamadı (${error.code}), kesin olmayan deneniyor.');
      try {
        await plugin.zonedSchedule(
          id: id,
          title: title,
          body: body,
          scheduledDate: scheduledDate,
          notificationDetails: notificationDetails,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          payload: payload,
        );
      } on PlatformException catch (second) {
        debugPrint('Bildirim zamanlanamadı: ${second.code}');
      }
    }
  }

  /// SPEC.md Ekran 12 "Seans bitişi" — seans başında kurulur, [endAtUtc]'de
  /// tetiklenir. Metindeki dakika sayıları demo veri değil, çağıranın
  /// geçtiği gerçek ayar değerleridir (SPEC DoD "demo sayılarının hiçbiri
  /// kodda yok").
  Future<void> scheduleFocusSessionEnd({
    required DateTime endAtUtc,
    required int focusMinutes,
    required int breakMinutes,
  }) async {
    final FlutterLocalNotificationsPlugin? plugin = _plugin;
    if (plugin == null) return;
    final NotificationPreferences? preferences = await _allowedPreferences();
    if (preferences == null) return;
    await _zonedSchedule(
      plugin,
      id: _sessionEndNotificationId,
      title: _l10n.notificationSessionEndTitle,
      body: _l10n.notificationSessionEndBody(focusMinutes, breakMinutes),
      scheduledDate: tz.TZDateTime.from(endAtUtc, _location),
      notificationDetails: NotificationDetails(
        android: preferences.soundEnabled ? _sessionEndAndroidDetails : _sessionEndSilentAndroidDetails,
      ),
    );
  }

  Future<void> cancelFocusSessionEnd() async {
    await _plugin?.cancel(id: _sessionEndNotificationId);
    // Kilit ekranından sürdürülen seansın bitişini yerel alarm haber veriyor.
    if (_plugin != null) await _live.cancelEndAlarm();
  }

  /// SPEC.md Ekran 12 "Seans bitişi" tipinin mola karşılığı — mola da bir
  /// `PomodoroSession` olduğu için ayrı bir beşinci tip değil, aynı kanaldan
  /// (yalnızca farklı `id`, ki odak bitişi bildirimi ile birbirlerini
  /// ezmesinler) gönderilir. Mola başında kurulur ve her "5 dk ekle"de yeni
  /// bitiş anına taşınır; uygulama arka plandayken molanın bittiğini haber
  /// veren tek mekanizma budur (ekranın tikleyicisi arka planda duruyor).
  Future<void> scheduleBreakEnd({
    required DateTime endAtUtc,
    required int breakMinutes,
  }) async {
    final FlutterLocalNotificationsPlugin? plugin = _plugin;
    if (plugin == null) return;
    final NotificationPreferences? preferences = await _allowedPreferences();
    if (preferences == null) return;
    await _zonedSchedule(
      plugin,
      id: _breakEndNotificationId,
      title: _l10n.notificationBreakEndTitle,
      body: _l10n.notificationBreakEndBody(breakMinutes),
      scheduledDate: tz.TZDateTime.from(endAtUtc, _location),
      notificationDetails: NotificationDetails(
        android: preferences.soundEnabled ? _sessionEndAndroidDetails : _sessionEndSilentAndroidDetails,
      ),
    );
  }

  Future<void> cancelBreakEnd() async {
    await _plugin?.cancel(id: _breakEndNotificationId);
  }

  /// Odak seansının kilit ekranındaki yüzü (SPEC Ekran 12 "Kalıcı",
  /// DECISIONS R12). Bildirim **yerel tarafta** çiziliyor
  /// (`FocusLiveNotifier.kt`): kilit ekranındaki Duraklat / Devam / Bitir
  /// düğmeleri uygulamayı açmadan çalışsın diye. Kalan süreyi sistemin
  /// kronometresi sayıyor — saniye güncellemesi, ön plan servisi, wakelock
  /// yok. Yerel taraf kalıcı faz kaydını (`pomodoro_active_phase_v1`) okuyor;
  /// çağıran kaydı **önce** yazmış olmalı.
  ///
  /// [focusMinutes] / [breakMinutes], kilit ekranından sürdürülen seansın
  /// bitiş bildirimi için: o durumda uygulamanın kendi zamanlaması
  /// iptal edilmiş oluyor ve haberi yerel alarm veriyor.
  Future<void> showOngoingFocus({
    required int cyclePosition,
    DateTime? endAtUtc,
    int? focusMinutes,
    int? breakMinutes,
  }) async {
    if (_plugin == null) return;
    final NotificationPreferences? preferences = await _allowedPreferences();
    if (preferences == null) return;
    await _live.render(_liveTexts(preferences, focusMinutes: focusMinutes, breakMinutes: breakMinutes));
  }

  /// Duraklatılmış odak — bildirim kaybolmuyor, "Devam" düğmesiyle kalıyor.
  Future<void> showPausedFocus({required int cyclePosition, int? focusMinutes, int? breakMinutes}) =>
      showOngoingFocus(cyclePosition: cyclePosition, focusMinutes: focusMinutes, breakMinutes: breakMinutes);

  Future<void> cancelOngoingFocus() async {
    // Eski sürümlerin eklentiyle gösterdiği kalıcı bildirim aynı kimlikte;
    // eklenti iptali onu da, yerel olanı da kaldırıyor.
    await _plugin?.cancel(id: _ongoingFocusNotificationId);
    if (_plugin != null) await _live.cancel();
  }

  Map<String, Object> _liveTexts(NotificationPreferences preferences, {int? focusMinutes, int? breakMinutes}) {
    final bool silent = !preferences.soundEnabled;
    return <String, Object>{
      'channelName': _l10n.notificationChannelOngoingName,
      'channelDescription': _l10n.notificationChannelOngoingDescription,
      // Yerel taraf `%s`i döngü konumu / kalan süreyle dolduruyor; çeviri
      // dizesinin kendisi tek kaynak kalıyor.
      'runningTitle': _l10n.notificationOngoingTitle(FocusLiveChannel.placeholder),
      'pausedTitle': _l10n.notificationOngoingPausedTitle(FocusLiveChannel.placeholder),
      'runningBody': _l10n.notificationOngoingRunningBody,
      'remainingTemplate': _l10n.notificationOngoingRemaining(FocusLiveChannel.placeholder),
      'actionPause': _l10n.notificationActionPause,
      'actionResume': _l10n.notificationActionResume,
      'actionStop': _l10n.notificationActionStop,
      'labelFocus': _l10n.notificationLiveFocusLabel,
      'labelPaused': _l10n.notificationLivePausedLabel,
      'endTitle': _l10n.notificationSessionEndTitle,
      if (focusMinutes != null && breakMinutes != null)
        'endBody': _l10n.notificationSessionEndBody(focusMinutes, breakMinutes),
      'endChannelId': silent ? 'session_end_silent' : 'session_end',
      'endChannelName':
          silent ? _l10n.notificationChannelSessionEndSilentName : _l10n.notificationChannelSessionEndName,
      'endChannelDescription': silent
          ? _l10n.notificationChannelSessionEndSilentDescription
          : _l10n.notificationChannelSessionEndDescription,
      'endSilent': silent,
    };
  }

  /// SPEC.md Ekran 12 "Seri riski" — her gün 21:00 TSİ, yalnızca bugün
  /// tamamlanmış bir odak seansı yoksa **ve** güncel seri ≥1 ise. SPEC §1
  /// backend/cloud sync'i yasakladığı için koşul, geleceğe dönük tek bir
  /// arka plan işiyle değil, her yeniden değerlendirme noktasında (uygulama
  /// açılışı + her odak tamamlanışı) yeniden hesaplanıp tek seferlik
  /// kurulur/iptal edilir: bugün tamamlanmadıysa bugünün, tamamlandıysa
  /// yarının 21:00'i. Böylece ertesi gün uygulama hiç açılmasa da bildirim
  /// düşer.
  Future<void> rescheduleStreakRiskReminder({required bool completedToday, required int streak}) async {
    final FlutterLocalNotificationsPlugin? plugin = _plugin;
    if (plugin == null) return;
    // İptal kapıdan önce: bu metot her yeniden değerlendirme noktasında
    // çağrıldığı için, ayar kapatıldıktan sonraki ilk çağrı önceden kurulmuş
    // hatırlatmayı da temizlemiş olur.
    await plugin.cancel(id: _streakRiskNotificationId);
    final NotificationPreferences? preferences = await _allowedPreferences();
    if (preferences == null || !preferences.streakReminderEnabled) return;
    if (streak < 1) return;
    final tz.TZDateTime now = tz.TZDateTime.now(_location);
    // Bugün tamamlandıysa seri bugün için güvende; risk yarın. Yarının
    // 21:00'i önden kurulur ki ertesi gün uygulamayı hiç açmayan kullanıcıya
    // da gitsin (PROJE_INCELEME R1). Yarın bir odak tamamlanırsa bu çağrı
    // yeniden yapılıp hedef bir gün daha ileri kayar.
    final int dayOffset = completedToday ? 1 : 0;
    final tz.TZDateTime target = tz.TZDateTime(_location, now.year, now.month, now.day + dayOffset, 21);
    if (!target.isAfter(now)) return;
    await _zonedSchedule(
      plugin,
      id: _streakRiskNotificationId,
      title: _l10n.notificationStreakRiskTitle,
      body: _l10n.notificationStreakRiskBody(streak),
      scheduledDate: target,
      notificationDetails: NotificationDetails(
        android: preferences.soundEnabled ? _streakRiskAndroidDetails : _streakRiskSilentAndroidDetails,
      ),
    );
  }

  /// ROADMAP madde 26 "Dönüş yolu" — üç gün hiç odaklanmayan kullanıcıya tek
  /// bir çağrı. Diğer iki zamanlı bildirimden tek farkı hedefin bugünün içinde
  /// değil ileride olması: bu bildirim tanımı gereği kullanıcı uygulamayı
  /// **açmazken** düşmeli, o yüzden son değerlendirme noktasında önden kurulur
  /// ve kullanıcı dönüp bir odak tamamladığında yeniden hesaplanır.
  ///
  /// [reminderAtUtc] `calculateComebackStatus`tan gelir; `null` "kurma"
  /// demektir. Pencere tek gün olduğu için uzun yokluklarda bildirim
  /// birikmiyor.
  ///
  /// Kapı `streakReminderEnabled`: ikisi de aynı sözü veriyor (seri/alışkanlık
  /// hatırlatması) ve Android kanalı da ortak — ayrı kanal, kullanıcının
  /// kapattığı kategoriyi ikiye bölerdi.
  Future<void> rescheduleComebackReminder({
    required DateTime? reminderAtUtc,
    required int cumulativeFocusSeconds,
  }) async {
    final FlutterLocalNotificationsPlugin? plugin = _plugin;
    if (plugin == null) return;
    // İptal kapıdan önce (`rescheduleStreakRiskReminder` ile aynı gerekçe):
    // ayar kapatıldıktan sonraki ilk çağrı kurulmuş bildirimi de temizler.
    await plugin.cancel(id: _comebackNotificationId);
    final NotificationPreferences? preferences = await _allowedPreferences();
    if (preferences == null || !preferences.streakReminderEnabled) return;
    if (reminderAtUtc == null) return;
    final tz.TZDateTime target = tz.TZDateTime.from(reminderAtUtc, _location);
    if (!target.isAfter(tz.TZDateTime.now(_location))) return;

    final FlameTierStatus tierStatus = flameTierFor(cumulativeFocusSeconds);
    await _zonedSchedule(
      plugin,
      id: _comebackNotificationId,
      title: _l10n.notificationComebackTitle,
      body: _l10n.notificationComebackBody(
        tierStatus.tier.name(_l10n),
        spellFocusDuration(_l10n, cumulativeFocusSeconds),
      ),
      scheduledDate: target,
      notificationDetails: NotificationDetails(
        android: preferences.soundEnabled ? _streakRiskAndroidDetails : _streakRiskSilentAndroidDetails,
      ),
    );
  }

  /// SPEC.md Ekran 12 "Rozet" — [ruleDescription] `badge_rules.dart`
  /// kataloğunun kural açıklaması (Faz 7'de bağlanacak, bu metot şimdiden
  /// hazır).
  Future<void> showBadgeUnlocked({required String name, required String ruleDescription}) async {
    final FlutterLocalNotificationsPlugin? plugin = _plugin;
    if (plugin == null) return;
    final NotificationPreferences? preferences = await _allowedPreferences();
    if (preferences == null) return;
    await plugin.show(
      id: name.hashCode & 0x7fffffff,
      title: _l10n.notificationBadgeTitle(name),
      body: _l10n.notificationBadgeBody(ruleDescription),
      notificationDetails: NotificationDetails(
        android: preferences.soundEnabled ? _badgeAndroidDetails : _badgeSilentAndroidDetails,
      ),
    );
  }

  /// Haftalık kapanış — [sendAtUtc] anı için tek seferlik kurulur
  /// (`domain/stats/weekly_summary.dart`'ın `nextWeeklySummaryUtc`'si: pazar
  /// 20:00 TSİ). [seconds]/[previousSeconds] o pazarla **biten** yedi günlük
  /// pencere ve ondan önceki pencere.
  ///
  /// "Seri riski" ile aynı kalıp: geleceğe dönük bir arka plan işi yok (SPEC §1
  /// backend/cloud sync'i yasaklıyor), bildirim her yeniden değerlendirme
  /// noktasında (açılış + her odak tamamlanışı) iptal edilip yeniden kurulur.
  ///
  /// Sayılar bu yüzden bayatlamıyor: odak yalnızca uygulama içinde birikiyor ve
  /// her birikme bu metodu yeniden çağırıyor. Hiç seans yapılmayan günler de
  /// doğru, çünkü pencere **hedef pazara** göre hesaplanıyor — son çağrıdan
  /// sonra eklenen bir şey yoksa sayı zaten değişmemiş olur.
  ///
  /// İki pencere de boşken gönderilmiyor: söyleyecek bir şey yokken hatırlatma
  /// yapmak, tavsiyenin uyardığı "bir görev daha" hissini yaratırdı.
  ///
  /// [goalSeconds] kullanıcının haftalık hedefi (0 = kapalı, ROADMAP madde 42).
  /// Hedef **karşılandıysa** gövde kıyas cümlesinin yerine hedef cümlesini
  /// alıyor — yanına değil: dört varyantı sekize çıkarmadan hedefi cümleye
  /// sokmanın yolu bu (madde 24'ün bu işi kapsam dışı bırakma gerekçesi).
  /// Karşılanmadığında eksiklik hiç dile getirilmiyor; haftayı kapatan bir
  /// bildirimde kapatılamaz bir eksiği okumak ölçen bir ton kurardı.
  ///
  /// Hedef de saniyeler gibi **kurulum anının** değeri: Ekran 07 bir yeniden
  /// kurma noktası değil, yani ayar değişip uygulama bir daha açılmazsa kurulu
  /// bildirim eski hedefle kalır. Bu pencere mevcut mimarinin penceresi —
  /// `notificationsEnabled` kapısı da aynı iki noktadan (açılış + her odak
  /// tamamlanışı) besleniyor.
  Future<void> rescheduleWeeklySummary({
    required DateTime sendAtUtc,
    required int seconds,
    required int previousSeconds,
    required int goalSeconds,
  }) async {
    final FlutterLocalNotificationsPlugin? plugin = _plugin;
    if (plugin == null) return;
    // İptal kapıdan önce (`rescheduleStreakRiskReminder` ile aynı gerekçe):
    // ayar kapatıldıktan sonraki ilk çağrı kurulmuş bildirimi de temizler.
    await plugin.cancel(id: _weeklySummaryNotificationId);
    final NotificationPreferences? preferences = await _allowedPreferences();
    if (preferences == null || !preferences.weeklySummaryEnabled) return;
    if (seconds == 0 && previousSeconds == 0) return;
    final tz.TZDateTime target = tz.TZDateTime.from(sendAtUtc, _location);
    if (!target.isAfter(tz.TZDateTime.now(_location))) return;

    final String total = spellFocusDuration(_l10n, seconds);
    final int delta = seconds - previousSeconds;
    // "Tuttu mu" kararı Ekran 02'nin çubuğuyla aynı sınıftan okunuyor: sınırın
    // dahil olması ve kapalı hedefin hiçbir zaman ulaşılmış sayılmaması madde
    // 24'ün kararları, burada ikinci bir `>=` yazmak ikisini ayırabilirdi.
    final WeeklyGoalProgress goal =
        WeeklyGoalProgress(goalSeconds: goalSeconds, focusedSeconds: seconds);
    final String body;
    if (goal.isReached) {
      // Kıyastan **önce**: hedefin tutması o haftanın daha büyük haberi, ve
      // ilk haftasında hedefini tutturan kullanıcı da bu cümleyi almalı.
      body = _l10n.notificationWeeklySummaryBodyGoalReached(total);
    } else if (previousSeconds == 0) {
      // İlk hafta: kullanıcıya kendi sıfırıyla kıyas sunulmuyor.
      body = _l10n.notificationWeeklySummaryBody(total);
    } else if (delta > 0) {
      body = _l10n.notificationWeeklySummaryBodyUp(total, spellFocusDuration(_l10n, delta));
    } else if (delta < 0) {
      body = _l10n.notificationWeeklySummaryBodyDown(total, spellFocusDuration(_l10n, -delta));
    } else {
      body = _l10n.notificationWeeklySummaryBodySame(total);
    }

    await _zonedSchedule(
      plugin,
      id: _weeklySummaryNotificationId,
      title: _l10n.notificationWeeklySummaryTitle,
      body: body,
      scheduledDate: target,
      notificationDetails: NotificationDetails(
        android: preferences.soundEnabled ? _weeklySummaryAndroidDetails : _weeklySummarySilentAndroidDetails,
      ),
      // Bildirim yalnızca bir sebep değil bir **dönüş** yolu: dokunuş
      // Ekran 06'ya gidiyor, özetin aynı sayıları kart olarak orada duruyor.
      payload: weeklySummaryPayload,
    );
  }
}
