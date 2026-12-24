import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:focussayac/domain/time/duration_formatter.dart';
import 'package:focussayac/services/notifications/focus_live_channel.dart';
import 'package:focussayac/services/notifications/notification_service.dart';

import '../../support/localized_test_app.dart';

/// Eklentinin Android kanalı. Gerçek platform yok; kanal sahte bir işleyiciyle
/// dinleniyor ki servisin **hangi** çağrıyı yaptığı (ya da yapmadığı)
/// görülebilsin. `NotificationService.disabled()` bu testler için uygun değil:
/// o, kapıya hiç gelmeden her şeyi no-op yapıyor.
const MethodChannel _channel = MethodChannel('dexterous.com/flutter/local_notifications');

int _idOf(MethodCall call) {
  final Object? arguments = call.arguments;
  return arguments is Map<Object?, Object?> ? arguments['id']! as int : arguments! as int;
}

/// `zonedSchedule` çağrısının eklentiye geçirdiği `AndroidScheduleMode` adı —
/// kesin/kesin olmayan alarm ayrımını testten görebilmenin tek yolu.
String _scheduleModeOf(MethodCall call) {
  final Map<Object?, Object?> arguments = call.arguments as Map<Object?, Object?>;
  final Map<Object?, Object?> specifics = arguments['platformSpecifics']! as Map<Object?, Object?>;
  return specifics['scheduleMode']! as String;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> calls;
  late List<MethodCall> liveCalls;

  /// `SCHEDULE_EXACT_ALARM` verilmemiş bir cihazı taklit eder: Android 12+
  /// bu izin olmadan kesin alarm kurmayı `exact_alarms_not_permitted` ile
  /// reddeder.
  late bool exactAlarmsPermitted;

  setUp(() {
    exactAlarmsPermitted = true;
    // Eklenti platform uygulamasını `defaultTargetPlatform`a göre seçiyor;
    // test sürecinin işletim sistemi (Windows) yerine uygulamanın hedefi
    // sabitleniyor. `registerWith` normalde üretilen kayıt defterinin işi.
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    calls = <MethodCall>[];
    liveCalls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel(FocusLiveChannel.channelName),
      (MethodCall call) async {
        liveCalls.add(call);
        return null;
      },
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      _channel,
      (MethodCall call) async {
        calls.add(call);
        if (call.method == 'zonedSchedule' &&
            !exactAlarmsPermitted &&
            _scheduleModeOf(call).startsWith('exact')) {
          throw PlatformException(
            code: 'exact_alarms_not_permitted',
            message: 'Exact alarms are not permitted',
          );
        }
        return call.method == 'initialize' ? true : null;
      },
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(FocusLiveChannel.channelName), null);
    debugDefaultTargetPlatformOverride = null;
  });

  Future<NotificationService> serviceWith({required bool notificationsEnabled}) async {
    final NotificationService service = NotificationService(
      l10n: testL10n,
      readPreferences: () async => NotificationPreferences(
        notificationsEnabled: notificationsEnabled,
        soundEnabled: true,
        streakReminderEnabled: true,
      ),
    );
    await service.initialize();
    calls.clear();
    liveCalls.clear();
    return service;
  }

  Future<void> sendEverything(NotificationService service) async {
    await service.scheduleFocusSessionEnd(
      endAtUtc: DateTime.now().toUtc().add(const Duration(minutes: 10)),
      focusMinutes: 25,
      breakMinutes: 5,
    );
    await service.scheduleBreakEnd(
      endAtUtc: DateTime.now().toUtc().add(const Duration(minutes: 5)),
      breakMinutes: 5,
    );
    await service.showOngoingFocus(cyclePosition: 1);
    await service.showBadgeUnlocked(name: 'İlk Kıvılcım', ruleDescription: 'İlk pomodoro tamamlandı.');
    await service.rescheduleStreakRiskReminder(completedToday: false, streak: 3);
  }

  Iterable<MethodCall> sends() =>
      calls.where((MethodCall call) => call.method == 'show' || call.method == 'zonedSchedule');

  // DECISIONS R12: kalıcı odak bildirimi yerel tarafta çiziliyor
  // (`FocusLiveNotifier.kt`) — kilit ekranından Duraklat / Devam / Bitir
  // uygulamayı açmadan çalışsın diye. Dart tarafı yalnızca metinleri
  // gönderiyor; kalan süreyi sistem kronometresi sayıyor.
  test('kalıcı odak bildirimi yerel köprüye metinleriyle gidiyor', () async {
    final NotificationService service = await serviceWith(notificationsEnabled: true);

    await service.showOngoingFocus(
      cyclePosition: 2,
      endAtUtc: DateTime.utc(2027, 1, 10, 12, 25),
      focusMinutes: 25,
      breakMinutes: 5,
    );

    expect(calls.where((MethodCall c) => c.method == 'show'), isEmpty, reason: 'eklenti artık çizmiyor');
    final MethodCall render = liveCalls.singleWhere((MethodCall c) => c.method == 'render');
    final Map<Object?, Object?> texts = render.arguments as Map<Object?, Object?>;
    expect(texts['runningTitle'], 'Odak · %s. pomodoro');
    expect(texts['pausedTitle'], 'Duraklatıldı · %s. pomodoro');
    expect(texts['remainingTemplate'], '%s kaldı');
    expect(texts['actionPause'], 'Duraklat');
    expect(texts['actionResume'], 'Devam');
    expect(texts['actionStop'], 'Bitir');
    expect(texts['endBody'], testL10n.notificationSessionEndBody(25, 5));
    expect(texts['endChannelId'], 'session_end');
  });

  test('bildirimler kapalıyken yerel köprü çağrılmıyor, iptal yine gidiyor', () async {
    final NotificationService service = await serviceWith(notificationsEnabled: false);

    await service.showOngoingFocus(cyclePosition: 1);
    await service.showPausedFocus(cyclePosition: 1);
    expect(liveCalls.where((MethodCall c) => c.method == 'render'), isEmpty);

    await service.cancelOngoingFocus();
    await service.cancelFocusSessionEnd();
    expect(liveCalls.map((MethodCall c) => c.method), <String>['cancel', 'cancelEndAlarm']);
  });

  // SPEC.md Ekran 07 "Bildirimler" ana anahtarı. Kapı tek noktada
  // (`NotificationService`) uygulanıyor; çağıranların hiçbiri kontrol
  // yapmadığı için kapının kendisi test edilmeli.
  test('bildirimler kapalıyken hiçbir bildirim gönderilmiyor', () async {
    final NotificationService service = await serviceWith(notificationsEnabled: false);

    await sendEverything(service);

    expect(sends(), isEmpty);
  });

  // Aynı çağrılar anahtar açıkken gerçekten kanala iniyor — yukarıdaki testin
  // "hiçbir şey olmadı" sonucunun sahte olmadığını gösteren karşı kontrol.
  test('bildirimler açıkken dört tip de gönderiliyor', () async {
    final NotificationService service = await serviceWith(notificationsEnabled: true);

    await sendEverything(service);

    // Seans bitişi + mola bitişi. Seri riski (1003) bilinçli olarak
    // beklenmiyor: yalnızca o günün 21:00'i **henüz gelmediyse** kuruluyor,
    // testi çalıştırma saatine bağlamamak için kapsam dışı.
    expect(
      calls.where((MethodCall call) => call.method == 'zonedSchedule').map(_idOf),
      containsAll(<int>[1001, 1004]),
    );
    // Rozet eklentiden; kalıcı "Odak · n. pomodoro" yerel köprüden (R12).
    expect(calls.where((MethodCall call) => call.method == 'show'), hasLength(1));
    expect(liveCalls.where((MethodCall call) => call.method == 'render'), hasLength(1));
  });

  // İptaller bilinçli olarak kapıdan muaf: kullanıcı seans sürerken
  // bildirimleri kapatırsa, ekranda duran kalıcı bildirimi ve kurulmuş
  // zamanlamayı temizleyecek olan yine bu çağrılar.
  test('bildirimler kapalıyken iptaller yine çalışıyor', () async {
    final NotificationService service = await serviceWith(notificationsEnabled: false);

    await service.cancelFocusSessionEnd();
    await service.cancelOngoingFocus();
    await service.cancelBreakEnd();

    expect(
      calls.where((MethodCall call) => call.method == 'cancel').map(_idOf),
      <int>[1001, 1002, 1004],
    );
  });

  // SPEC.md Ekran 01: "İkisi de reddedilse uygulama tam çalışmaya devam
  // eder." `SCHEDULE_EXACT_ALARM` verilmemişken kesin alarm kurmak
  // `PlatformException(exact_alarms_not_permitted)` fırlatıyor ve bu hata,
  // çağıran akışı (`PomodoroController._completeFocus`) ortasından kesip
  // rozet açılışını hiç çalıştırmıyordu. Bildirim kurulamaması, seansın
  // domain sonuçlarını iptal edemez.
  test('kesin alarm izni yokken zamanlama patlamıyor, kesin olmayana düşüyor', () async {
    final NotificationService service = await serviceWith(notificationsEnabled: true);
    exactAlarmsPermitted = false;

    await service.scheduleFocusSessionEnd(
      endAtUtc: DateTime.now().toUtc().add(const Duration(minutes: 10)),
      focusMinutes: 25,
      breakMinutes: 5,
    );
    await service.scheduleBreakEnd(
      endAtUtc: DateTime.now().toUtc().add(const Duration(minutes: 5)),
      breakMinutes: 5,
    );

    final List<MethodCall> scheduled =
        calls.where((MethodCall call) => call.method == 'zonedSchedule').toList();
    // Her iki bildirim de önce kesin modda denenip, reddedilince kesin
    // olmayan modda yeniden kuruluyor: bildirim yine geliyor, yalnızca
    // Android'in takdirine bağlı bir gecikmeyle.
    expect(scheduled.map(_idOf), <int>[1001, 1001, 1004, 1004]);
    expect(
      scheduled.map(_scheduleModeOf),
      <String>[
        'exactAllowWhileIdle',
        'inexactAllowWhileIdle',
        'exactAllowWhileIdle',
        'inexactAllowWhileIdle',
      ],
    );
  });

  // `rescheduleStreakRiskReminder` iptali kapıdan **önce** yapıyor: ayar
  // kapatıldıktan sonraki ilk çağrı, önceden kurulmuş hatırlatmayı da
  // temizlemiş oluyor.
  test('seri riski hatırlatması kapalı ayarla da iptal ediliyor', () async {
    final NotificationService service = await serviceWith(notificationsEnabled: false);

    await service.rescheduleStreakRiskReminder(completedToday: false, streak: 3);

    expect(calls.where((MethodCall call) => call.method == 'cancel').map(_idOf), <int>[1003]);
    expect(sends(), isEmpty);
  });

  // PROJE_INCELEME R1: hatırlatma yalnızca "bugünün 21:00'i" için kurulunca,
  // ertesi gün uygulamayı hiç açmayan kullanıcıya — tam da serisi riskte
  // olana — gitmiyordu. Bugün odak tamamlandıysa yarının 21:00'i önden
  // kuruluyor; çalıştırma saatinden bağımsız olduğu için doğrudan test
  // edilebiliyor.
  test('bugün odak tamamlandıysa seri riski yarının 21:00ine kuruluyor', () async {
    final NotificationService service = await serviceWith(notificationsEnabled: true);

    await service.rescheduleStreakRiskReminder(completedToday: true, streak: 3);

    expect(calls.where((MethodCall call) => call.method == 'zonedSchedule').map(_idOf), <int>[1003]);
  });

  test('seri yokken bugün tamamlansa da hatırlatma kurulmuyor', () async {
    final NotificationService service = await serviceWith(notificationsEnabled: true);

    await service.rescheduleStreakRiskReminder(completedToday: true, streak: 0);

    expect(sends(), isEmpty);
  });

  group('dönüş bildirimi', () {
    /// Dönüş bildiriminin kapısı `streakReminderEnabled`; testler iki anahtarı
    /// ayrı ayrı çevirebilsin diye dosyanın `serviceWith` yardımcısı yerine bu
    /// yerel kurulum kullanılıyor.
    Future<NotificationService> comebackService({
      bool notificationsEnabled = true,
      bool streakReminderEnabled = true,
    }) async {
      final NotificationService service = NotificationService(
        l10n: testL10n,
        readPreferences: () async => NotificationPreferences(
          notificationsEnabled: notificationsEnabled,
          soundEnabled: true,
          streakReminderEnabled: streakReminderEnabled,
        ),
      );
      await service.initialize();
      calls.clear();
      return service;
    }

    test('ileri tarihli an için kuruluyor', () async {
      final NotificationService service = await comebackService();

      await service.rescheduleComebackReminder(
        reminderAtUtc: DateTime.now().toUtc().add(const Duration(days: 3)),
        cumulativeFocusSeconds: 47 * 3600,
      );

      expect(
        calls.where((MethodCall call) => call.method == 'zonedSchedule').map(_idOf),
        <int>[1006],
      );
      // Kurulumdan önce her hâlde iptal ediliyor.
      expect(calls.first.method, 'cancel');
    });

    test('an null ise yalnızca iptal ediliyor', () async {
      final NotificationService service = await comebackService();

      await service.rescheduleComebackReminder(
        reminderAtUtc: null,
        cumulativeFocusSeconds: 47 * 3600,
      );

      expect(calls.map((MethodCall call) => call.method), <String>['cancel']);
    });

    test('seri hatırlatması kapalıyken kurulmuyor', () async {
      final NotificationService service = await comebackService(streakReminderEnabled: false);

      await service.rescheduleComebackReminder(
        reminderAtUtc: DateTime.now().toUtc().add(const Duration(days: 3)),
        cumulativeFocusSeconds: 47 * 3600,
      );

      expect(calls.map((MethodCall call) => call.method), <String>['cancel']);
    });

    test('ana anahtar kapalıyken kurulmuyor', () async {
      final NotificationService service = await comebackService(notificationsEnabled: false);

      await service.rescheduleComebackReminder(
        reminderAtUtc: DateTime.now().toUtc().add(const Duration(days: 3)),
        cumulativeFocusSeconds: 47 * 3600,
      );

      expect(calls.map((MethodCall call) => call.method), <String>['cancel']);
    });

    test('geçmiş bir an kurulmuyor', () async {
      final NotificationService service = await comebackService();

      await service.rescheduleComebackReminder(
        reminderAtUtc: DateTime.now().toUtc().subtract(const Duration(hours: 1)),
        cumulativeFocusSeconds: 47 * 3600,
      );

      expect(calls.map((MethodCall call) => call.method), <String>['cancel']);
    });
  });

  // ROADMAP madde 42: haftalık kapanış hedefi de söylüyor. Kural "hedef
  // tuttuysa gövde **kıyas cümlesinin yerine** hedef cümlesi" — yanına değil,
  // yoksa dört varyant sekize çıkardı (madde 24'ün bu işi kapsam dışı bırakma
  // gerekçesi). Bu yüzden testler gövdeyi tek tek eşitliyor: "hedef cümlesi
  // var mı" yetmez, kıyas cümlesinin **gitmiş** olması da iddianın parçası.
  group('haftalık kapanış hedefi', () {
    /// Hedefi tam karşılayan hafta: 5sa hedef, 5sa 20dk odak.
    const int goalSeconds = 5 * 3600;
    const int focusedSeconds = goalSeconds + 20 * 60;
    const int previousSeconds = 4 * 3600;

    /// Gönderim anı ileride olmalı, yoksa `zonedSchedule` hiç çağrılmıyor.
    final DateTime sendAtUtc = DateTime.now().toUtc().add(const Duration(days: 2));

    String scheduledBody() {
      final MethodCall call = calls.singleWhere((MethodCall call) => call.method == 'zonedSchedule');
      return (call.arguments as Map<Object?, Object?>)['body']! as String;
    }

    test('hedef tutunca kıyas cümlesinin yerini hedef cümlesi alıyor', () async {
      final NotificationService service = await serviceWith(notificationsEnabled: true);

      await service.rescheduleWeeklySummary(
        sendAtUtc: sendAtUtc,
        seconds: focusedSeconds,
        previousSeconds: previousSeconds,
        goalSeconds: goalSeconds,
      );

      expect(
        scheduledBody(),
        testL10n.notificationWeeklySummaryBodyGoalReached(spellFocusDuration(testL10n, focusedSeconds)),
      );
      // Kıyas gerçekten düştü: bu sayılarla (+1sa 20dk) normalde "arttı"
      // varyantı kurulurdu.
      expect(scheduledBody(), isNot(contains('geçen hafta')));
    });

    // Madde 24 sınırı **dahil** saymıştı (`WeeklyGoalProgress.isReached`);
    // bildirim o kararı kendi `>=`siyle yeniden yazmıyor.
    test('hedef tam karşılanınca da tutmuş sayılıyor', () async {
      final NotificationService service = await serviceWith(notificationsEnabled: true);

      await service.rescheduleWeeklySummary(
        sendAtUtc: sendAtUtc,
        seconds: goalSeconds,
        previousSeconds: previousSeconds,
        goalSeconds: goalSeconds,
      );

      expect(
        scheduledBody(),
        testL10n.notificationWeeklySummaryBodyGoalReached(spellFocusDuration(testL10n, goalSeconds)),
      );
    });

    // Eksiklik hiç dile getirilmiyor: haftayı kapatan bildirimde kapatılamaz
    // bir eksiği okumak ölçen bir ton kurardı (tasarım belgesi, karar 1).
    test('hedef tutmayınca bugünkü kıyas cümlesi aynen kuruluyor', () async {
      final NotificationService service = await serviceWith(notificationsEnabled: true);

      await service.rescheduleWeeklySummary(
        sendAtUtc: sendAtUtc,
        seconds: focusedSeconds,
        previousSeconds: previousSeconds,
        goalSeconds: 20 * 3600,
      );

      expect(
        scheduledBody(),
        testL10n.notificationWeeklySummaryBodyUp(
          spellFocusDuration(testL10n, focusedSeconds),
          spellFocusDuration(testL10n, focusedSeconds - previousSeconds),
        ),
      );
    });

    // Hedefi kapalı kullanıcı dört varyantta kalıyor: koymadığı bir hedefi
    // tutturmuş saymak `WeeklyGoalProgress.isReached`in de reddettiği şey.
    test('hedef kapalıyken hedef cümlesi hiç kurulmuyor', () async {
      final NotificationService service = await serviceWith(notificationsEnabled: true);

      await service.rescheduleWeeklySummary(
        sendAtUtc: sendAtUtc,
        seconds: focusedSeconds,
        previousSeconds: previousSeconds,
        goalSeconds: 0,
      );

      expect(
        scheduledBody(),
        testL10n.notificationWeeklySummaryBodyUp(
          spellFocusDuration(testL10n, focusedSeconds),
          spellFocusDuration(testL10n, focusedSeconds - previousSeconds),
        ),
      );
    });

    // İlk haftasında hedefini tutturan kullanıcı da hedef cümlesini almalı:
    // hedef dallanması kıyassızlık dallanmasının **önünde**.
    test('ilk haftada hedef tutunca hedef cümlesi kuruluyor', () async {
      final NotificationService service = await serviceWith(notificationsEnabled: true);

      await service.rescheduleWeeklySummary(
        sendAtUtc: sendAtUtc,
        seconds: focusedSeconds,
        previousSeconds: 0,
        goalSeconds: goalSeconds,
      );

      expect(
        scheduledBody(),
        testL10n.notificationWeeklySummaryBodyGoalReached(spellFocusDuration(testL10n, focusedSeconds)),
      );
    });
  });
}
