import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:focussayac/domain/badges/badge_providers.dart';
import 'package:focussayac/domain/celebration/session_celebration.dart';
import 'package:focussayac/domain/pomodoro/pomodoro_controller.dart';
import 'package:focussayac/domain/pomodoro/pomodoro_phase.dart';
import 'package:focussayac/domain/pomodoro/pomodoro_stats_providers.dart';
import 'package:focussayac/services/ads/ad_service.dart';
import 'package:focussayac/services/notifications/notification_service.dart';
import 'package:focussayac/services/storage/app_database.dart';
import 'package:focussayac/services/storage/daos/pomodoro_session_dao.dart';
import 'package:focussayac/services/storage/storage_enums.dart';
import 'package:focussayac/services/storage/storage_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/recording_ad_service.dart';

/// SPEC.md §9 "Widget: faz geçişleri (odak → mola → odak → 4. sonrası uzun
/// mola)". Odak/mola süreleri varsayılan olarak 0 saniyeye ayarlanır ki
/// `tick()` gerçek `DateTime.now()` ile hemen tamamlanma üretsin — controller
/// gerçek duvar saatini kullanıyor (SPEC §5.1), sahte bir `Clock` enjeksiyonu
/// yok. Molada kalmayı gerektiren testler [shortBreakMinutes]'ı sıfırdan
/// büyük verir; yoksa `tick()` dolan molayı da aynı çağrıda kapatır.
Future<ProviderContainer> _buildContainer({
  int focusMinutes = 0,
  int shortBreakMinutes = 0,
  int longBreakMinutes = 0,
  NotificationService? notifications,
  AdService? adService,
}) async {
  final AppDatabase db = AppDatabase.forTesting(NativeDatabase.memory());
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  final ProviderContainer container = ProviderContainer(
    overrides: [
      appDatabaseProvider.overrideWithValue(db),
      sharedPreferencesProvider.overrideWithValue(prefs),
      adServiceProvider.overrideWithValue(adService ?? AdService.disabled()),
      notificationServiceProvider.overrideWithValue(notifications ?? NotificationService.disabled()),
    ],
  );
  await container.read(pomodoroSessionDaoProvider).watchAllSessions().first;
  // `container.read()` tek başına akışın ilk değerini garanti tetiklemiyor
  // (gözlemlendi: `AsyncLoading` içinde asılı kalıyor) — `fireImmediately`
  // ile bir dinleyici eklemek `StreamProvider`ın abonelik/ilk yayın
  // döngüsünü gerçekten başlatıyor.
  container.listen(
    allSessionsProvider,
    (AsyncValue<List<PomodoroSession>>? previous, AsyncValue<List<PomodoroSession>> next) {},
    fireImmediately: true,
  );
  await _waitForSessionCount(container, 0);
  await db.appSettingsDao.updateSettings(
    AppSettingsTableCompanion(
      focusMinutes: Value<int>(focusMinutes),
      shortBreakMinutes: Value<int>(shortBreakMinutes),
      longBreakMinutes: Value<int>(longBreakMinutes),
    ),
  );
  return container;
}

/// `todayFocusStatsProvider`in bağlı olduğu `allSessionsProvider`
/// (Riverpod `StreamProvider`) drift'in `.watch()` yayınını asenkron olarak
/// alır — bir sonraki `startFocus()` çağrısının döngü konumunu doğru
/// hesaplaması için o akışın yeni satırı görmüş olması gerekiyor. Sabit bir
/// gecikme yerine gerçek satır sayısına ulaşana kadar yoklanıyor.
Future<void> _waitForSessionCount(ProviderContainer container, int expectedCount) async {
  for (int i = 0; i < 200; i++) {
    final List<PomodoroSession>? sessions = container.read(allSessionsProvider).value;
    if (sessions != null && sessions.length == expectedCount) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  throw StateError('Timed out waiting for allSessionsProvider to report $expectedCount sessions.');
}

/// [hours] adet tamamlanmış, birer saatlik odak seansı yazar — kademe eşikleri
/// kümülatif saatten okunuyor ve testlerin kendi seansları 0 saniye sürüyor,
/// yani eşiği yalnızca yazılmış geçmiş geçebilir.
///
/// [spacing] **gün** cinsinden verilmeli ve satırlar hep bugünün saatine
/// düşmeli; ikisi de testi duvar saatinden bağımsız kılıyor:
/// - Aynı saat → saat bazlı rozetler (Sabah Yıldızı / Gece Nöbeti) geçmişte de
///   testin kendi seansındaki koşulu görüyor, yani testin kaçta koştuğu
///   kutlamayı kaydırmıyor.
/// - Gün başına en fazla bir satır → gün sayısına bakan rozetler (Odak
///   Meşalesi 4/gün, Maraton 8/gün) geçmişten tetiklenemiyor. Saat aralıklı
///   (`Duration(hours: 1)`) ilk sürüm tam buradan düştü: gece yarısını kesen
///   koşumda satırların bir kısmı bugüne, kalanı düne düşüyor ve Maraton
///   rastgele bir seansta açılıyordu.
/// - `> 1 gün` → günler ardışık değil, yani seri 1'de kalıyor ve istemeden bir
///   seri eşiği (3/7/30) ya da "Haftalık Seri" rozeti tetiklenmiyor.
Future<void> _seedCompletedFocusHours(
  ProviderContainer container,
  int hours, {
  required Duration spacing,
}) async {
  final PomodoroSessionDao dao = container.read(pomodoroSessionDaoProvider);
  final DateTime nowUtc = DateTime.now().toUtc();
  for (int i = 0; i < hours; i++) {
    final DateTime startedAt = nowUtc.subtract(spacing * (i + 1));
    final int id = await dao.startSession(
      examId: null,
      type: SessionType.focus,
      startedAt: startedAt,
      plannedDurationSec: 3600,
    );
    await dao.finishSession(
      id: id,
      completed: true,
      endedAt: startedAt.add(const Duration(hours: 1)),
    );
  }
  await _waitForSessionCount(container, hours);
}

/// Platform kanalı açmayan ([NotificationService.disabled] gibi) ama mola
/// bitiş bildiriminin ne zaman kurulduğunu/iptal edildiğini kaydeden sahte.
class _RecordingNotifications extends NotificationService {
  _RecordingNotifications() : super.disabled();

  final List<({DateTime endAtUtc, int breakMinutes})> breakEndSchedules =
      <({DateTime endAtUtc, int breakMinutes})>[];
  int breakEndCancels = 0;

  final List<int> focusEndMinutes = <int>[];

  /// Kalıcı (kilit ekranı) bildirimin çizilişleri — `true` çalışan, `false`
  /// duraklatılmış.
  final List<bool> ongoingShows = <bool>[];

  @override
  Future<void> showOngoingFocus({
    required int cyclePosition,
    DateTime? endAtUtc,
    int? focusMinutes,
    int? breakMinutes,
  }) async {
    ongoingShows.add(true);
  }

  @override
  Future<void> showPausedFocus({required int cyclePosition, int? focusMinutes, int? breakMinutes}) async {
    ongoingShows.add(false);
  }

  @override
  Future<void> scheduleFocusSessionEnd({
    required DateTime endAtUtc,
    required int focusMinutes,
    required int breakMinutes,
  }) async {
    focusEndMinutes.add(focusMinutes);
  }

  @override
  Future<void> scheduleBreakEnd({required DateTime endAtUtc, required int breakMinutes}) async {
    breakEndSchedules.add((endAtUtc: endAtUtc, breakMinutes: breakMinutes));
  }

  @override
  Future<void> cancelBreakEnd() async {
    breakEndCancels++;
  }

  /// Dönüş bildiriminin (ROADMAP madde 26) her yeniden değerlendirmesi.
  final List<({DateTime? reminderAtUtc, int cumulativeFocusSeconds})> comebackCalls =
      <({DateTime? reminderAtUtc, int cumulativeFocusSeconds})>[];

  @override
  Future<void> rescheduleComebackReminder({
    required DateTime? reminderAtUtc,
    required int cumulativeFocusSeconds,
  }) async {
    comebackCalls.add(
      (reminderAtUtc: reminderAtUtc, cumulativeFocusSeconds: cumulativeFocusSeconds),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('startFocus begins cycle position 1 and writes a focus session row', () async {
    final ProviderContainer container = await _buildContainer();
    addTearDown(container.dispose);

    await container.read(pomodoroControllerProvider.notifier).startFocus();
    final PomodoroPhase phase = container.read(pomodoroControllerProvider);

    expect(phase, isA<PomodoroFocusRunning>());
    expect((phase as PomodoroFocusRunning).cyclePosition, 1);

    final List<PomodoroSession> sessions =
        await container.read(pomodoroSessionDaoProvider).watchAllSessions().first;
    expect(sessions, hasLength(1));
    expect(sessions.single.type, SessionType.focus);
    expect(sessions.single.completed, isFalse);
  });

  test('4 tamamlanan odak → uzun mola, sonraki odak döngü 1e döner', () async {
    final ProviderContainer container = await _buildContainer();
    addTearDown(container.dispose);
    final PomodoroController controller = container.read(pomodoroControllerProvider.notifier);

    final List<int> observedCyclePositions = <int>[];
    for (int i = 0; i < 4; i++) {
      await _waitForSessionCount(container, i * 2);
      await controller.startFocus();
      final PomodoroPhase running = container.read(pomodoroControllerProvider);
      observedCyclePositions.add((running as PomodoroFocusRunning).cyclePosition);

      // Odak da mola da planned=0s olduğu için ikisinin de bitiş anı çoktan
      // geçmiş sayılır; `tick()` dolan fazları zincirleyerek kapattığından
      // tek çağrıda odak → mola → idle tamamlanır.
      await controller.tick();
      expect(container.read(pomodoroControllerProvider), isA<PomodoroIdle>());
    }
    await _waitForSessionCount(container, 8);

    expect(observedCyclePositions, <int>[1, 2, 3, 4]);

    final List<PomodoroSession> allSessions =
        await container.read(pomodoroSessionDaoProvider).watchAllSessions().first;
    expect(allSessions.where((PomodoroSession s) => s.type == SessionType.focus && s.completed), hasLength(4));
    expect(allSessions.where((PomodoroSession s) => s.type == SessionType.longBreak && s.completed), hasLength(1));
    expect(allSessions.where((PomodoroSession s) => s.type == SessionType.shortBreak && s.completed), hasLength(3));
  });

  test('cancelFocusSession closes the session as completed:false and returns to idle', () async {
    final ProviderContainer container = await _buildContainer();
    addTearDown(container.dispose);
    final PomodoroController controller = container.read(pomodoroControllerProvider.notifier);

    await controller.startFocus();
    await controller.cancelFocusSession();

    expect(container.read(pomodoroControllerProvider), isA<PomodoroIdle>());
    final List<PomodoroSession> sessions =
        await container.read(pomodoroSessionDaoProvider).watchAllSessions().first;
    expect(sessions.single.completed, isFalse);
  });

  test('extendBreak is capped at kMaxBreakExtensions', () async {
    final ProviderContainer container = await _buildContainer(shortBreakMinutes: 5);
    addTearDown(container.dispose);
    final PomodoroController controller = container.read(pomodoroControllerProvider.notifier);

    await controller.startFocus();
    await controller.tick(); // -> breakRunning (planned=0s)

    await controller.extendBreak();
    await controller.extendBreak();
    await controller.extendBreak(); // 3. çağrı no-op olmalı

    final PomodoroPhase phase = container.read(pomodoroControllerProvider);
    expect(phase, isA<PomodoroBreakRunning>());
    expect((phase as PomodoroBreakRunning).extensionsUsed, kMaxBreakExtensions);
  });

  // DECISIONS R12: kilit ekranındaki düğmeler faz kaydını yerel taraftan
  // değiştiriyor (`FocusActionReceiver.kt`). Yerel yazımı burada mağazayı
  // değiştirerek taklit ediyoruz; `syncExternalChanges` `reload()` ile görüyor.
  group('kilit ekranından gelen değişiklikler', () {
    Future<void> writeExternally(Map<String, Object> values) async {
      SharedPreferences.setMockInitialValues(values);
    }

    test('kilit ekranında duraklatılan seans uygulamaya duraklamış dönüyor', () async {
      final ProviderContainer container = await _buildContainer(focusMinutes: 25);
      addTearDown(container.dispose);
      final PomodoroController controller = container.read(pomodoroControllerProvider.notifier);
      await controller.startFocus();
      final SharedPreferences prefs = container.read(sharedPreferencesProvider);
      final Map<String, Object?> json =
          jsonDecode(prefs.getString(kPomodoroPhasePrefsKey)!) as Map<String, Object?>;

      json['type'] = 'focusPaused';
      json['remainingAtPauseSec'] = 754;
      await writeExternally(<String, Object>{kPomodoroPhasePrefsKey: jsonEncode(json)});
      await controller.syncExternalChanges();

      final PomodoroPhase phase = container.read(pomodoroControllerProvider);
      expect(phase, isA<PomodoroFocusPaused>());
      expect((phase as PomodoroFocusPaused).remainingAtPause, const Duration(seconds: 754));
    });

    test('kilit ekranında "Bitir" seansı o anla, tamamlanmamış kapatıyor', () async {
      final ProviderContainer container = await _buildContainer(focusMinutes: 25);
      addTearDown(container.dispose);
      final PomodoroController controller = container.read(pomodoroControllerProvider.notifier);
      await controller.startFocus();
      final SharedPreferences prefs = container.read(sharedPreferencesProvider);
      final String phaseRaw = prefs.getString(kPomodoroPhasePrefsKey)!;
      final DateTime stoppedAt = DateTime.now().toUtc().add(const Duration(minutes: 3));

      await writeExternally(<String, Object>{
        kPomodoroPhasePrefsKey: phaseRaw,
        kPomodoroExternalStopPrefsKey: stoppedAt.toIso8601String(),
      });
      await controller.syncExternalChanges();

      expect(container.read(pomodoroControllerProvider), isA<PomodoroIdle>());
      final List<PomodoroSession> sessions =
          await container.read(pomodoroSessionDaoProvider).watchAllSessions().first;
      expect(sessions.single.completed, isFalse);
      expect(sessions.single.completedAt!.toUtc().difference(stoppedAt).inSeconds.abs(), lessThanOrEqualTo(1));
      expect(prefs.containsKey(kPomodoroExternalStopPrefsKey), isFalse, reason: 'bir kez uygulanıyor');
      expect(prefs.containsKey(kPomodoroPhasePrefsKey), isFalse);
    });

    // R13: uygulama güncellemesi / yeniden başlatma bildirimi siliyor;
    // kurtarılan seans kilit ekranına geri dönmeli.
    test('kurtarılan seansın kalıcı bildirimi yeniden çiziliyor', () async {
      final _RecordingNotifications notifications = _RecordingNotifications();
      final ProviderContainer container = await _buildContainer(focusMinutes: 25, notifications: notifications);
      addTearDown(container.dispose);
      await container.read(sharedPreferencesProvider).setString(
            kPomodoroPhasePrefsKey,
            jsonEncode(<String, Object?>{
              'type': 'focusPaused',
              'sessionId': 1,
              'examId': null,
              'startedAtUtc': DateTime.now().toUtc().toIso8601String(),
              'plannedDurationSec': 1500,
              'cyclePosition': 2,
              'remainingAtPauseSec': 600,
            }),
          );

      expect(container.read(pomodoroControllerProvider), isA<PomodoroFocusPaused>());
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(notifications.ongoingShows, <bool>[false]);
    });

    test('dışarıdan değişiklik yoksa durum olduğu gibi kalıyor', () async {
      final ProviderContainer container = await _buildContainer(focusMinutes: 25);
      addTearDown(container.dispose);
      final PomodoroController controller = container.read(pomodoroControllerProvider.notifier);
      await controller.startFocus();
      final PomodoroPhase before = container.read(pomodoroControllerProvider);

      await controller.syncExternalChanges();

      expect(container.read(pomodoroControllerProvider), before);
    });
  });

  test('duraklatılıp sürdürülen seansın bildirimi seansın kendi süresini söylüyor', () async {
    // H1 regresyonu: devam dalı `settings.focusMinutes` geçiyordu; 5 dakikalık
    // ilk seans sürdürülünce bildirim "25 dakika odak bitti" diyordu.
    final _RecordingNotifications notifications = _RecordingNotifications();
    final ProviderContainer container =
        await _buildContainer(focusMinutes: 25, notifications: notifications);
    addTearDown(container.dispose);
    final PomodoroController controller = container.read(pomodoroControllerProvider.notifier);

    await controller.startFocus(minutesOverride: 5);
    await controller.togglePause();
    await controller.togglePause();

    expect(notifications.focusEndMinutes, <int>[5, 5]);
  });

  test('mola başlarken bitiş bildirimi molanın planlanan bitiş anına kurulur', () async {
    // Regresyon: yalnızca odak bitişi zamanlanıyordu; molada telefonu bırakan
    // kullanıcıya molanın bittiği hiç haber verilmiyordu.
    final _RecordingNotifications notifications = _RecordingNotifications();
    final ProviderContainer container =
        await _buildContainer(shortBreakMinutes: 5, notifications: notifications);
    addTearDown(container.dispose);
    final PomodoroController controller = container.read(pomodoroControllerProvider.notifier);

    await controller.startFocus();
    await controller.tick(); // -> breakRunning

    final PomodoroBreakRunning breakPhase =
        container.read(pomodoroControllerProvider) as PomodoroBreakRunning;
    expect(notifications.breakEndSchedules, hasLength(1));
    expect(
      notifications.breakEndSchedules.single.endAtUtc
          .isAtSameMomentAs(breakPhase.startedAtUtc.add(const Duration(minutes: 5))),
      isTrue,
    );
    expect(notifications.breakEndSchedules.single.breakMinutes, 5);
  });

  test('extendBreak mola bitiş bildirimini yeni bitiş anına taşır', () async {
    final _RecordingNotifications notifications = _RecordingNotifications();
    final ProviderContainer container =
        await _buildContainer(shortBreakMinutes: 5, notifications: notifications);
    addTearDown(container.dispose);
    final PomodoroController controller = container.read(pomodoroControllerProvider.notifier);

    await controller.startFocus();
    await controller.tick(); // -> breakRunning
    final PomodoroBreakRunning before =
        container.read(pomodoroControllerProvider) as PomodoroBreakRunning;

    await controller.extendBreak();

    expect(notifications.breakEndSchedules, hasLength(2));
    expect(
      notifications.breakEndSchedules.last.endAtUtc
          .isAtSameMomentAs(before.startedAtUtc.add(const Duration(minutes: 10))),
      isTrue,
    );
    expect(notifications.breakEndSchedules.last.breakMinutes, 10);
  });

  test('mola kapandığında bitiş bildirimi iptal edilir', () async {
    final _RecordingNotifications notifications = _RecordingNotifications();
    final ProviderContainer container =
        await _buildContainer(shortBreakMinutes: 5, notifications: notifications);
    addTearDown(container.dispose);
    final PomodoroController controller = container.read(pomodoroControllerProvider.notifier);

    await controller.startFocus();
    await controller.tick(); // -> breakRunning
    expect(notifications.breakEndCancels, 0);

    await controller.endBreakEarly();

    expect(notifications.breakEndCancels, 1);
  });

  test('endBreakEarly closes the break as completed:false and returns to idle', () async {
    final ProviderContainer container = await _buildContainer(shortBreakMinutes: 5);
    addTearDown(container.dispose);
    final PomodoroController controller = container.read(pomodoroControllerProvider.notifier);

    await controller.startFocus();
    await controller.tick(); // -> breakRunning
    await controller.endBreakEarly();

    expect(container.read(pomodoroControllerProvider), isA<PomodoroIdle>());
    final List<PomodoroSession> sessions =
        await container.read(pomodoroSessionDaoProvider).watchAllSessions().first;
    final PomodoroSession breakSession = sessions.firstWhere((PomodoroSession s) => s.type == SessionType.shortBreak);
    expect(breakSession.completed, isFalse);
  });

  test('odak, tikin geldiği an değil planlanan bitiş anıyla kapanır ve mola oradan başlar', () async {
    final ProviderContainer container = await _buildContainer(shortBreakMinutes: 5);
    addTearDown(container.dispose);
    final PomodoroController controller = container.read(pomodoroControllerProvider.notifier);

    await controller.startFocus();
    final PomodoroFocusRunning focus = container.read(pomodoroControllerProvider) as PomodoroFocusRunning;
    final DateTime focusEndUtc = focus.startedAtUtc.add(Duration(seconds: focus.plannedDurationSec));

    await controller.tick();

    final PomodoroPhase phase = container.read(pomodoroControllerProvider);
    expect(phase, isA<PomodoroBreakRunning>());
    final PomodoroBreakRunning breakPhase = phase as PomodoroBreakRunning;
    expect(breakPhase.isLong, isFalse);
    expect(breakPhase.startedAtUtc, focusEndUtc);

    final List<PomodoroSession> sessions =
        await container.read(pomodoroSessionDaoProvider).watchAllSessions().first;
    final PomodoroSession focusRow = sessions.firstWhere((PomodoroSession s) => s.type == SessionType.focus);
    expect(focusRow.completed, isTrue);
    expect(focusRow.completedAt!.isAtSameMomentAs(focusEndUtc), isTrue);
  });

  test('arka planda dolan odak+mola, ilk tikte gerçek bitiş anlarıyla kapanır', () async {
    // Regresyon: tikleyici arka planda iptal edildiği için 25 dk'lık odak
    // dolarken hiç tik gelmiyordu; kullanıcı 40 dk sonra döndüğünde seans
    // "dönüş anı" ile kapanıyor ve mola sıfırdan başlıyordu.
    final ProviderContainer container = await _buildContainer(shortBreakMinutes: 5);
    addTearDown(container.dispose);

    // Drift `dateTime()` sütunları saniye hassasiyetinde saklandığı için
    // tohum zamanı tam saniyeye yuvarlanıyor.
    final DateTime nowUtc = DateTime.now().toUtc();
    final DateTime startedAtUtc = DateTime.fromMillisecondsSinceEpoch(
      (nowUtc.millisecondsSinceEpoch ~/ 1000) * 1000,
      isUtc: true,
    ).subtract(const Duration(minutes: 40));
    const int focusSec = 25 * 60;

    final int sessionId = await container.read(pomodoroSessionDaoProvider).startSession(
          examId: null,
          type: SessionType.focus,
          startedAt: startedAtUtc,
          plannedDurationSec: focusSec,
        );
    await container.read(sharedPreferencesProvider).setString(
          kPomodoroPhasePrefsKey,
          jsonEncode(<String, Object?>{
            'type': 'focusRunning',
            'sessionId': sessionId,
            'examId': null,
            'startedAtUtc': startedAtUtc.toIso8601String(),
            'plannedDurationSec': focusSec,
            'cyclePosition': 1,
          }),
        );

    final PomodoroController controller = container.read(pomodoroControllerProvider.notifier);
    expect(container.read(pomodoroControllerProvider), isA<PomodoroFocusRunning>());

    await controller.tick();

    // Odak 25. dakikada, mola da onun 5 dk sonrasında dolmuş; ikisi de aynı
    // tikte kapanıp idle'a inilir.
    expect(container.read(pomodoroControllerProvider), isA<PomodoroIdle>());

    final DateTime focusEndUtc = startedAtUtc.add(const Duration(seconds: focusSec));
    final DateTime breakEndUtc = focusEndUtc.add(const Duration(minutes: 5));
    final List<PomodoroSession> sessions =
        await container.read(pomodoroSessionDaoProvider).watchAllSessions().first;

    final PomodoroSession focusRow = sessions.firstWhere((PomodoroSession s) => s.type == SessionType.focus);
    expect(focusRow.completed, isTrue);
    expect(focusRow.completedAt!.isAtSameMomentAs(focusEndUtc), isTrue);

    final PomodoroSession breakRow = sessions.firstWhere((PomodoroSession s) => s.type == SessionType.shortBreak);
    expect(breakRow.completed, isTrue);
    expect(breakRow.startedAt.isAtSameMomentAs(focusEndUtc), isTrue);
    expect(breakRow.completedAt!.isAtSameMomentAs(breakEndUtc), isTrue);
  });

  test('bozuk kalıcı faz kaydı patlamak yerine idle ile açılır', () async {
    // Regresyon: `_restoreFromPrefs` yalnızca `FormatException` yakalıyordu;
    // geçerli JSON ama eksik/yanlış tipte alan `_decodePhase`'de `TypeError`
    // fırlatıp `Notifier.build()` içinde patlıyor, uygulama hiç açılmıyordu.
    final List<String> corruptRecords = <String>[
      '{ bozuk json', // hiç ayrıştırılamaz
      jsonEncode(<Object?>[1, 2]), // Map değil
      jsonEncode(<String, Object?>{'type': 'focusRunning'}), // alanlar eksik
      jsonEncode(<String, Object?>{
        'type': 'focusRunning',
        'sessionId': 'yedi', // yanlış tip
        'examId': null,
        'startedAtUtc': DateTime.now().toUtc().toIso8601String(),
        'plannedDurationSec': 1500,
        'cyclePosition': 1,
      }),
    ];

    for (final String raw in corruptRecords) {
      final ProviderContainer container = await _buildContainer();
      addTearDown(container.dispose);
      await container.read(sharedPreferencesProvider).setString(kPomodoroPhasePrefsKey, raw);

      expect(container.read(pomodoroControllerProvider), isA<PomodoroIdle>(), reason: raw);
    }
  });

  // Yol haritası madde 25: reklam, ürünün korumayı vaat ettiği tek anı — odak
  // ritüelinin molasını — kesmiyor artık. Sayı üçüncü tamamlanışta seçiliyor
  // çünkü sıklık kuralı ("3 tamamlanan pomodoroda 1") tam orada ilk kez
  // tutuyor: eski kodda interstitial burada çıkardı.
  test('üçüncü odak tamamlanıp mola başlarken interstitial gösterilmiyor, yalnızca yükleniyor', () async {
    final RecordingAdService adService = RecordingAdService();
    // Mola sıfırdan uzun: `tick()` odağı kapatıp molada duruyor, böylece
    // "mola başlangıcı" anı gözlemlenebiliyor.
    final ProviderContainer container = await _buildContainer(
      shortBreakMinutes: 1,
      adService: adService,
    );
    addTearDown(container.dispose);
    final PomodoroController controller = container.read(pomodoroControllerProvider.notifier);

    for (int cycle = 1; cycle <= 3; cycle++) {
      await controller.startFocus();
      await controller.tick();
      expect(container.read(pomodoroControllerProvider), isA<PomodoroBreakRunning>());
      await _waitForSessionCount(container, cycle * 2);
      // Son molayı kapatmıyoruz: ölçüm tam mola başlangıcında yapılıyor.
      if (cycle < 3) {
        await controller.endBreakEarly();
        await _waitForSessionCount(container, cycle * 2);
      }
    }

    expect(adService.interstitialShows, 0);
    // İnceleme H2: mola başında yalnızca **yükleniyor**, gösterilmiyor.
    expect(adService.interstitialRequests, 1);
  });

  test('mola bitip döngü kapanınca interstitial gösteriliyor', () async {
    final RecordingAdService adService = RecordingAdService();
    // Mola da sıfır: tek `tick()` hem odağı hem molayı kapatıp idle'a dönüyor
    // — kullanıcının geri sayıma döndüğü an.
    final ProviderContainer container = await _buildContainer(adService: adService);
    addTearDown(container.dispose);
    final PomodoroController controller = container.read(pomodoroControllerProvider.notifier);

    for (int cycle = 1; cycle <= 3; cycle++) {
      await controller.startFocus();
      await controller.tick();
      expect(container.read(pomodoroControllerProvider), isA<PomodoroIdle>());
      await _waitForSessionCount(container, cycle * 2);
      // Günün ilk döngüsü gösteriyor; sonrakiler 180 sn penceresinde.
      expect(adService.interstitialShows, 1);
    }
  });

  test('odak tamamlanışı dönüş bildirimini yeniden kuruyor', () async {
    final _RecordingNotifications notifications = _RecordingNotifications();
    final ProviderContainer container = await _buildContainer(notifications: notifications);
    addTearDown(container.dispose);
    final PomodoroController controller = container.read(pomodoroControllerProvider.notifier);

    // Üç tamamlanmış odak seansı: dönüş çağrısının eşiği
    // (`kComebackMinCompletedFocusSessions`) tam burada doluyor.
    for (int cycle = 1; cycle <= 3; cycle++) {
      await controller.startFocus();
      // Odak da mola da planned=0s olduğu için tek `tick()` odak → mola → idle
      // zincirini kapatıyor (yukarıdaki döngü testiyle aynı kalıp).
      await controller.tick();
      await _waitForSessionCount(container, cycle * 2);
    }

    // Her odak tamamlanışında bir kez çağrılıyor.
    expect(notifications.comebackCalls, hasLength(3));
    // İlk çağrıda eşik henüz dolmamıştı: kurulacak bir an yok. (`isNull`/
    // `isNotNull` burada kullanılamıyor: drift de aynı adları dışa veriyor.)
    expect(notifications.comebackCalls.first.reminderAtUtc, equals(null));
    // Üçüncüsünde eşik dolu ve son seans bugün → hedef an üç gün ileride.
    final DateTime? last = notifications.comebackCalls.last.reminderAtUtc;
    expect(last, isA<DateTime>());
    expect(last!.isAfter(DateTime.now().toUtc()), isTrue);
  });

  // --- Ders bazlı seans (ROADMAP madde 30) ----------------------------------

  test('seçili ders odak seansına yazılıyor, molaya yazılmıyor', () async {
    final ProviderContainer container = await _buildContainer();
    addTearDown(container.dispose);
    final AppDatabase db = container.read(appDatabaseProvider);
    // Aktif sınav seed'den geliyor (`presetKey = 'yks'`), kimya o katalogda.
    await db.appSettingsDao.setActiveSubject('chemistry');

    final PomodoroController controller = container.read(pomodoroControllerProvider.notifier);
    await controller.startFocus();
    await controller.tick();
    await _waitForSessionCount(container, 2);

    final List<PomodoroSession> sessions = container.read(allSessionsProvider).value!;
    final PomodoroSession focus =
        sessions.firstWhere((PomodoroSession s) => s.type == SessionType.focus);
    final PomodoroSession pause =
        sessions.firstWhere((PomodoroSession s) => s.type != SessionType.focus);

    expect(focus.subjectKey, 'chemistry');
    // Mola dersiz: dağılım yalnızca odak seanslarını sayıyor, molanın dersi
    // hiçbir yüzeye veri vermezdi. (`isNull` burada kullanılamıyor: drift de
    // aynı adı dışa veriyor.)
    expect(pause.subjectKey, equals(null));
  });

  test('katalogda olmayan ders seansa yazılmıyor', () async {
    final ProviderContainer container = await _buildContainer();
    addTearDown(container.dispose);
    final AppDatabase db = container.read(appDatabaseProvider);

    // Aktif sınavı LGS'ye çeviriyoruz; ayarda YKS'den kalan kimya duruyor.
    final List<Exam> exams = await db.examDao.watchAllExams().first;
    final Exam lgs = exams.firstWhere((Exam e) => e.presetKey == 'lgs');
    await db.examDao.setActiveExam(lgs.id);
    await db.appSettingsDao.setActiveExam(lgs.id);
    await db.appSettingsDao.setActiveSubject('chemistry');

    await container.read(pomodoroControllerProvider.notifier).startFocus();
    await _waitForSessionCount(container, 1);

    // Ayar sıfırlanmıyor ama seans yanlış bir derse değil, dersiz yazılıyor.
    expect(container.read(allSessionsProvider).value!.single.subjectKey, equals(null));
    expect((await db.appSettingsDao.getSettings()).activeSubjectKey, 'chemistry');
  });

  // --- Kademe atlama kutlaması (ROADMAP madde 34) ---------------------------

  test('kademe atlayan seans kutlamayı sunuyor, aynı kademede ikinci kez sunmuyor', () async {
    final ProviderContainer container = await _buildContainer();
    addTearDown(container.dispose);
    // Bir saatlik geçmiş: testin kendi seansı 0 saniye sürdüğü için eşiği
    // yalnızca yazılmış geçmiş geçebilir.
    await _seedCompletedFocusHours(container, 1, spacing: const Duration(days: 1));
    // Geçmişin rozetleri önceden açılıyor: aksi hâlde "İlk Kıvılcım" bu
    // tamamlanışta açılır ve çakışma kuralı gereği kademeyi yutardı (o kural
    // aşağıda ayrıca sınanıyor).
    await container.read(badgeUnlockServiceProvider).evaluateAfterFocusCompletion();

    final PomodoroController controller = container.read(pomodoroControllerProvider.notifier);
    await controller.startFocus();
    await controller.tick();

    final SessionCelebration? celebration = container.read(sessionCelebrationProvider);
    expect(celebration, isA<FlameTierCelebration>());
    // 1 saat = K2 ("Köz"); K1 başlangıç hâli olduğu için hiç kutlanmıyor.
    expect((celebration! as FlameTierCelebration).tier.index, 2);
    final SharedPreferences prefs = container.read(sharedPreferencesProvider);
    expect(prefs.getInt(kCelebratedFlameTierPrefsKey), 2);

    // İkinci seans aynı kademede kalıyor: kutlama bir daha açılmamalı.
    container.read(sessionCelebrationProvider.notifier).consume();
    await controller.startFocus();
    await controller.tick();

    expect(container.read(sessionCelebrationProvider), equals(null));
  });

  test('K1 kutlanmıyor: ilk tamamlanan pomodoro kademe atlaması değil', () async {
    final ProviderContainer container = await _buildContainer();
    addTearDown(container.dispose);

    final PomodoroController controller = container.read(pomodoroControllerProvider.notifier);
    await controller.startFocus();
    await controller.tick();

    // Bu seansta kutlanacak bir şey var — ama "İlk Kıvılcım" rozeti, kademe
    // değil. İşaret de yazılmıyor: kullanıcı K1'den hiç çıkmadı.
    expect(container.read(sessionCelebrationProvider), isA<BadgeCelebration>());
    expect(
      container.read(sharedPreferencesProvider).getInt(kCelebratedFlameTierPrefsKey),
      equals(null),
    );
  });

  test('rozet kademeyi yutuyor ama kademe yine de işaretleniyor', () async {
    final ProviderContainer container = await _buildContainer();
    addTearDown(container.dispose);
    // 10 saat = hem K4 hem "10 Saat Kulübü" rozeti — iki merdivenin birlikte
    // tetiklendiği dört eşikten biri (`flame_tier.dart`). Rozetler bilerek
    // önceden açılmıyor.
    await _seedCompletedFocusHours(container, 10, spacing: const Duration(days: 2));

    final PomodoroController controller = container.read(pomodoroControllerProvider.notifier);
    await controller.startFocus();
    await controller.tick();

    // Çakışmada rozet öne geçiyor.
    expect(container.read(sessionCelebrationProvider), isA<BadgeCelebration>());
    // Ama kademe "kutlandı" sayılıyor: aksi hâlde bir sonraki seansta, artık
    // atlanmamış bir kademe için bayat bir dialog açılırdı.
    final SharedPreferences prefs = container.read(sharedPreferencesProvider);
    expect(prefs.getInt(kCelebratedFlameTierPrefsKey), 4);

    container.read(sessionCelebrationProvider.notifier).consume();
    await controller.startFocus();
    await controller.tick();

    // İkinci seansta kutlanacak bir şey kalmıyor: rozetler açıldı, kademe
    // işaretli, seri tek günde. Kademe işaretlenmeseydi burası K4 kutlamasıyla
    // patlardı — bu satır çakışma kuralının ikinci yarısını çiviliyor.
    expect(container.read(sessionCelebrationProvider), equals(null));
  });
}
