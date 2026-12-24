import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../domain/exams/exam_accent.dart';
import '../../domain/exams/exam_providers.dart';
import '../../domain/pomodoro/pomodoro_controller.dart';
import '../../domain/pomodoro/pomodoro_math.dart';
import '../../domain/pomodoro/pomodoro_phase.dart';
import '../../domain/pomodoro/pomodoro_stats_providers.dart';
import '../../domain/stats/focus_stats.dart';
import '../../domain/stats/stats_providers.dart';
import '../../domain/stats/weekly_goal.dart';
import '../../domain/widgets/home_widget_snapshot.dart';
import '../storage/app_database.dart';
import 'home_widget_service.dart';

final Provider<HomeWidgetService> homeWidgetServiceProvider =
    Provider<HomeWidgetService>((Ref ref) => const HomeWidgetService());

/// Widget'lara yazılacak anlık görüntü. Aktif sınav akışı ilk değerini
/// yayınlamadan `null` kalır — yükleniyorken yazmak, widget'ın bir an için
/// "sınav seç" durumuna düşüp geri dönmesine yol açardı.
final Provider<HomeWidgetSnapshot?> homeWidgetSnapshotProvider =
    Provider<HomeWidgetSnapshot?>((Ref ref) {
  final AsyncValue<Exam?> activeExam = ref.watch(activeExamProvider);
  if (!activeExam.hasValue) return null;

  final FocusStats stats = ref.watch(focusStatsProvider);
  final TodayFocusStats today = ref.watch(todayFocusStatsProvider);
  final int streak = ref.watch(streakProvider);
  final PomodoroPhase phase = ref.watch(pomodoroControllerProvider);
  final DateTime nowUtc = DateTime.now().toUtc();

  final List<int> weeklyMinutes =
      stats.lastWeek.map((DailyFocus day) => day.minutes).toList(growable: false);
  final bool sessionActive = phase is! PomodoroIdle;
  final WidgetSession session = widgetSessionFor(phase, nowUtc);
  final int todayMinutes = today.totalSeconds ~/ 60;
  final int cumulativeFocusSeconds = stats.cumulativeSeconds;

  // Halkanın emek ekseni (ROADMAP madde 41). Ekran 02'nin halkası ve `BUGÜN`
  // kartının çubuğu ile **aynı** örnekten okunuyor; widget'ın ayrı bir hesabı
  // olsaydı iki yüzey aynı hafta için farklı bir yay çizebilirdi.
  final WeeklyGoalProgress weeklyGoal = ref.watch(weeklyGoalProgressProvider);

  final Exam? exam = activeExam.value;
  if (exam == null) {
    return HomeWidgetSnapshot.noExam(
      streak: streak,
      todayMinutes: todayMinutes,
      todayPomodoros: today.completedCount,
      weeklyMinutes: weeklyMinutes,
      sessionActive: sessionActive,
      cumulativeFocusSeconds: cumulativeFocusSeconds,
      weeklyGoalSeconds: weeklyGoal.goalSeconds,
      weeklyFocusedSeconds: weeklyGoal.focusedSeconds,
      updatedAtUtc: nowUtc,
      session: session,
    );
  }

  return HomeWidgetSnapshot(
    examName: exam.name,
    examSubtitle: exam.subtitle,
    targetUtc: examTargetUtc(exam),
    // Widget'lar Flutter tema agacinin disinda, sistem temasini izliyor
    // (`FocusPalette` + `values-night`). Uygulama ici "Acik/Koyu" secimi burada
    // yanlis cevap olurdu: kullanici koyu secse bile launcher acik kalabilir.
    accentColor: examAccentColor(exam.accentRole, _systemPalette()),
    streak: streak,
    todayMinutes: todayMinutes,
    todayPomodoros: today.completedCount,
    weeklyMinutes: weeklyMinutes,
    sessionActive: sessionActive,
    cumulativeFocusSeconds: cumulativeFocusSeconds,
    weeklyGoalSeconds: weeklyGoal.goalSeconds,
    weeklyFocusedSeconds: weeklyGoal.focusedSeconds,
    updatedAtUtc: nowUtc,
    session: session,
  );
});

/// Fazın widget'a giden canlı alanları. Kalan süre `pomodoro_math`teki aynı
/// formülden: widget ile Ekran 03 aynı saniyeyi göstersin.
WidgetSession widgetSessionFor(PomodoroPhase phase, DateTime nowUtc) {
  DateTime endOf(DateTime start, int planned) => start.add(Duration(seconds: planned));
  int remaining(DateTime start, int planned) =>
      phaseRemaining(startedAtUtc: start, plannedDurationSec: planned, nowUtc: nowUtc).inSeconds;
  return switch (phase) {
    PomodoroIdle _ => WidgetSession.idle,
    final PomodoroFocusRunning r => WidgetSession(
        phase: WidgetSession.phaseFocusRunning,
        endAtUtc: endOf(r.startedAtUtc, r.plannedDurationSec),
        remainingSec: remaining(r.startedAtUtc, r.plannedDurationSec),
        plannedSec: r.plannedDurationSec,
        cyclePosition: r.cyclePosition,
      ),
    final PomodoroFocusPaused p => WidgetSession(
        phase: WidgetSession.phaseFocusPaused,
        remainingSec: p.remainingAtPause.inSeconds,
        plannedSec: p.plannedDurationSec,
        cyclePosition: p.cyclePosition,
      ),
    final PomodoroBreakRunning b => WidgetSession(
        phase: WidgetSession.phaseBreakRunning,
        endAtUtc: endOf(b.startedAtUtc, b.plannedDurationSec),
        remainingSec: remaining(b.startedAtUtc, b.plannedDurationSec),
        plannedSec: b.plannedDurationSec,
        cyclePosition: b.cyclePosition,
      ),
  };
}

/// Cihazın o anki sistem teması. Sağlayıcının `BuildContext`i yok, bu yüzden
/// `MediaQuery` yerine doğrudan platformdan okunuyor — zaten istenen de
/// uygulama içi tercih değil, launcher'ın gördüğü tema.
AppColors _systemPalette() {
  return PlatformDispatcher.instance.platformBrightness == Brightness.dark
      ? AppColors.dark()
      : AppColors.light();
}

/// `Exam.dateUtc` günü, `Exam.timeOfDay` ("HH:mm") saati taşır — geri sayım
/// ekranı ikisini birlikte kullanır, widget'ın da aynı anı görmesi gerekir.
/// Saat alanı bozuksa günün başlangıcına düşülür: widget'ın hiç çizilmemesi,
/// bir saat kayması göstermesinden daha kötü olurdu.
DateTime examTargetUtc(Exam exam) {
  final List<String> parts = exam.timeOfDay.split(':');
  final int hour = parts.length == 2 ? int.tryParse(parts[0]) ?? 0 : 0;
  final int minute = parts.length == 2 ? int.tryParse(parts[1]) ?? 0 : 0;
  return DateTime.utc(
    exam.dateUtc.year,
    exam.dateUtc.month,
    exam.dateUtc.day,
    hour,
    minute,
  );
}

/// Anlık görüntü her değiştiğinde widget'ları tazeleyen görünmez bileşen.
/// Tek işi dinlemek; hiçbir şey çizmez, [child]'ı olduğu gibi geçirir.
class HomeWidgetSyncScope extends ConsumerStatefulWidget {
  const HomeWidgetSyncScope({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<HomeWidgetSyncScope> createState() => _HomeWidgetSyncScopeState();
}

class _HomeWidgetSyncScopeState extends ConsumerState<HomeWidgetSyncScope>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Ilk itis burada: `ref.listen` yalnizca DEGISIMDE tetikleniyor, acilista
    // zaten dogru olan bir anlik goruntu hic yazilmadan kalirdi.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _push(ref.read(homeWidgetSnapshotProvider));
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Öne dönüşte bir kez daha it: arka planda geçen sürede gün dönmüş
    // olabilir ve bunu tetikleyecek bir provider olayı olmayabilir.
    if (state == AppLifecycleState.resumed) {
      // Önce kilit ekranında yapılanlar (Duraklat / Devam / Bitir) uygulamanın
      // durumuna işlensin; widget'a ondan sonraki görüntü gitsin.
      unawaited(
        ref.read(pomodoroControllerProvider.notifier).syncExternalChanges().whenComplete(() {
          if (mounted) _push(ref.read(homeWidgetSnapshotProvider));
        }),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _push(HomeWidgetSnapshot? snapshot) {
    if (snapshot == null) return;
    unawaited(ref.read(homeWidgetServiceProvider).push(snapshot));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<HomeWidgetSnapshot?>(
      homeWidgetSnapshotProvider,
      (HomeWidgetSnapshot? previous, HomeWidgetSnapshot? next) => _push(next),
    );
    return widget.child;
  }
}
