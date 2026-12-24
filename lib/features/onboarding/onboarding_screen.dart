import 'dart:math' as math;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:focussayac/core/icons/app_icons.dart';

import '../../core/router/route_paths.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_typography.dart';
import '../../domain/countdown/countdown_math.dart';
import '../../domain/exams/exam_providers.dart';
import '../../domain/pomodoro/pomodoro_controller.dart';
import '../countdown/widgets/exam_picker_sheet.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../services/consent/consent_service.dart';
import '../../services/notifications/notification_service.dart';
import '../../services/storage/app_database.dart';
import '../../services/storage/storage_providers.dart';

/// Ekran 01 — karşılama + izinler. Prototip v2 satır 47-65 birebir; prototipin
/// sahte `9:41` durum çubuğu **çizilmiyor** (SPEC.md Ekran 01 kuralı).
///
/// Yalnızca ilk açılışta gösterilir: başlangıç rotası `AppSettings`in
/// `onboardingCompleted` bayrağına bakar (`app_router.dart`), bayrağı bu
/// ekranın iki çıkışı da yazar.
class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> with TickerProviderStateMixin {
  /// SPEC.md §6.3: shimmer animasyonu **yalnızca** bu ekranın başlığında
  /// çalışır, diğer ekranlarda krom gradient statiktir.
  late final AnimationController _shimmer =
      AnimationController(vsync: this, duration: const Duration(seconds: 11))..repeat();
  late final AnimationController _spin =
      AnimationController(vsync: this, duration: const Duration(seconds: 7))..repeat();

  /// İzin diyalogları ve UMP formu sırayla açılırken ikinci bir dokunuşun
  /// akışı baştan başlatmasını engelleyen kapı.
  bool _busy = false;

  /// PROJE_INCELEME §5.1: ilk adım "Hangi sınava hazırlanıyorsun?". Seçim
  /// anında yazılıyor (`activeExamSwitcherProvider`); uygulama bu adımda
  /// öldürülürse onboarding yeniden açılıyor ve seçim yerinde duruyor.
  bool _examChosen = false;

  Future<void> _chooseExam(int examId) async {
    await ref.read(activeExamSwitcherProvider).switchTo(examId);
    if (mounted) setState(() => _examChosen = true);
  }

  Future<void> _chooseOwnExam() async {
    await showExamPickerSheet(context);
    if (mounted) setState(() => _examChosen = true);
  }

  @override
  void dispose() {
    _shimmer.dispose();
    _spin.dispose();
    super.dispose();
  }

  /// Ekranın iki çıkışının ortak kuyruğu. "Şimdi değil" izinsiz devam eder
  /// (SPEC DoD — uygulama izinsiz de tam çalışır) ve seans **açmaz**,
  /// kullanıcıyı geri sayıma bırakır; UMP onayı ise **her iki** çıkışta da
  /// toplanır — onay reklamın yasal ön koşulu, bildirim izninin bir alt
  /// seçeneği değil.
  Future<void> _finish({required bool grantPermissions}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (grantPermissions) {
        await ref.read(notificationServiceProvider).requestPermissions();
      }
      await ref.read(consentServiceProvider).gatherConsent();
      // Bayrak en sona yazılıyor: akışın ortasında uygulama öldürülürse
      // onboarding bir sonraki açılışta yeniden gösterilir, yarım kalmış bir
      // izin/onay dizisiyle geri sayıma düşülmez.
      await ref.read(appSettingsDaoProvider).updateSettings(
            const AppSettingsTableCompanion(onboardingCompleted: Value<bool>(true)),
          );
      // "İZİN VER VE BAŞLA" ilk seansı doğrudan **başlatıyor**: alışkanlık,
      // ilk seans o oturumda tamamlanırsa kuruluyor. Süre kısa
      // ([kFirstSessionMinutes]) ve Ekran 01 bunu metninde söylüyor.
      //
      // "Şimdi değil" ise seans açmıyor (PROJE_INCELEME §5.1): geri sayım
      // uygulaması indiren kişi önce kendi sınavına kalan günü görüyor,
      // seansı oradan istediği zaman başlatıyor.
      if (!grantPermissions) {
        if (mounted) context.go(RoutePaths.countdown);
        return;
      }
      await ref.read(pomodoroControllerProvider.notifier).startFocus(
            minutesOverride: kFirstSessionMinutes,
          );
      if (!mounted) return;
      // `go`, `push` değil: yığında altta duran onboarding'e dönülecek bir yer
      // yok. Seans kapanınca Ekran 03 `canPop`u false bulup geri sayıma gidiyor
      // (`focus_session_screen.dart`in idle dinleyicisi).
      context.go(RoutePaths.focusSession);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppColors colors = Theme.of(context).extension<AppColors>()!;
    final AppLocalizations l10n = AppLocalizations.of(context);

    return Scaffold(
      backgroundColor: colors.bg,
      body: Stack(
        children: <Widget>[
          Positioned(
            top: -140,
            left: -60,
            child: _AuroraBlob(
              width: 520,
              height: 420,
              color: colors.ember.withValues(alpha: 0.34),
              stop: 0.62,
            ),
          ),
          Positioned(
            bottom: -160,
            right: -100,
            child: _AuroraBlob(
              width: 460,
              height: 380,
              color: colors.glowViolet.withValues(alpha: 0.30),
              stop: 0.64,
            ),
          ),
          // R2/R3: 360×720dp'de normal yazı ölçeğinde bile 33px taşıyordu.
          // Kaydırma yalnızca sığmadığında devreye giriyor; `minHeight` +
          // `IntrinsicHeight` sayesinde uzun ekranda `Spacer` eskisi gibi
          // düğmeleri alta itiyor.
          SafeArea(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: IntrinsicHeight(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(30, 40, 30, 32),
              child: !_examChosen
                  ? _ExamStep(spin: _spin, onPreset: _chooseExam, onOwn: _chooseOwnExam)
                  : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Align(
                    alignment: Alignment.centerLeft,
                    child: _FlameBadge(spin: _spin),
                  ),
                  const SizedBox(height: 30),
                  Text(
                    l10n.onboardingKicker,
                    style: AppTypography.kicker(fontSize: AppTextSize.kicker, color: colors.neutral600),
                  ),
                  const SizedBox(height: 12),
                  _ShimmerTitle(shimmer: _shimmer),
                  const SizedBox(height: 16),
                  Text(
                    // Süre metinde duruyor, ayrı bir satırda değil: ekran
                    // 390×844'te zaten tam dolu (`Spacer` sıfıra inmiş durumda)
                    // ve eklenen her satır taşmaya yol açıyor. Bilginin kendisi
                    // zorunlu — düğme artık geri sayıma değil doğrudan bir
                    // seansa götürüyor, 05:00 sürpriz olmamalı.
                    l10n.onboardingDescription(kFirstSessionMinutes),
                    style: AppTypography.body(fontSize: AppTextSize.lg, color: colors.neutral400),
                  ),
                  const SizedBox(height: 32),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    // Satırlar arasındaki 1px'lik boşluk bu zeminden görünüyor
                    // (prototipin `gap:1px` + kapsayıcı arka planı).
                    child: ColoredBox(
                      color: colors.divider,
                      child: Column(
                        children: <Widget>[
                          _PermissionRow(
                            icon: AppIconsDuotone.bellRinging,
                            title: l10n.onboardingPermissionNotificationTitle,
                            subtitle: l10n.onboardingPermissionNotificationSubtitle,
                            tint: _PermissionTint.accent,
                          ),
                          const SizedBox(height: 1),
                          _PermissionRow(
                            icon: AppIconsDuotone.alarm,
                            title: l10n.onboardingPermissionAlarmTitle,
                            subtitle: l10n.onboardingPermissionAlarmSubtitle,
                            tint: _PermissionTint.mint,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Spacer(),
                  SizedBox(
                    height: 58,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(color: colors.ember),
                        borderRadius: BorderRadius.circular(20),
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: <Color>[colors.emberDeep, colors.emberDeep.withValues(alpha: 0)],
                        ),
                      ),
                      child: Material(
                        type: MaterialType.transparency,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: _busy
                              ? null
                              : () async {
                                  await _finish(grantPermissions: true);
                                },
                          child: Stack(
                            children: <Widget>[
                              // Prototipin akan `sheen` parlamasının durağan
                              // hâli: üstten aşağı sönen beyaz gradient.
                              // Yalnızca koyu temada çiziliyor: `fillStrong`
                              // nötr bir bindirme, yani açık temada **siyaha**
                              // dönüyor ve "üstten gelen ışık" olan bu efekt
                              // birincil düğmenin tepesinde gri bir lekeye
                              // dönüşüyordu. Işığın yönü çevrilemeyeceği için
                              // açık temada efekt hiç yok.
                              if (colors.brightness == Brightness.dark)
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  top: 0,
                                  height: 23,
                                  child: IgnorePointer(
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment.topCenter,
                                          end: Alignment.bottomCenter,
                                          colors: <Color>[colors.fillStrong, Colors.transparent],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              Center(
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Text(
                                      l10n.onboardingGrantAndStart,
                                      style: AppTypography.label(
                                        fontSize: AppTextSize.lg,
                                        weight: FontWeight.w600,
                                        color: colors.ember,
                                      ),
                                    ),
                                    const SizedBox(width: 9),
                                    Icon(AppIconsRegular.arrowRight, size: 17, color: colors.ember),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 46,
                    child: TextButton(
                      onPressed: _busy
                          ? null
                          : () async {
                              await _finish(grantPermissions: false);
                            },
                      child: Text(
                        l10n.onboardingNotNow,
                        style: AppTypography.label(
                          fontSize: AppTextSize.md,
                          weight: FontWeight.w500,
                          color: colors.neutral500,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Ekran 01'in ilk adımı: hazır sınavlar kart olarak (kalan günle) +
/// "Kendi sınavım" (Ekran 02'nin sınav seçicisini açar; orada kullanıcı
/// kendi sınavını ekleyebiliyor). Karta dokunmak seçip ikinci adıma geçirir.
class _ExamStep extends ConsumerWidget {
  const _ExamStep({required this.spin, required this.onPreset, required this.onOwn});

  final Animation<double> spin;
  final Future<void> Function(int examId) onPreset;
  final Future<void> Function() onOwn;

  /// Hedef kitlenin büyüklüğüne göre sabit sıra; tarihe göre sıralansaydı
  /// ALES başa geçerdi.
  static const List<String> _order = <String>['yks', 'lgs', 'kpss_lisans', 'ales'];

  static int _rank(Exam e) {
    final int i = _order.indexOf(e.presetKey ?? '');
    return i < 0 ? _order.length : i;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppColors colors = Theme.of(context).extension<AppColors>()!;
    final AppLocalizations l10n = AppLocalizations.of(context);
    final DateTime nowUtc = DateTime.now().toUtc();
    final List<Exam> presets = (ref.watch(allExamsProvider).value ?? const <Exam>[])
        .where((Exam e) => e.isPreset)
        .toList()
      ..sort((Exam a, Exam b) => _rank(a).compareTo(_rank(b)));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Align(alignment: Alignment.centerLeft, child: _FlameBadge(spin: spin)),
        const SizedBox(height: 30),
        Text(
          l10n.onboardingKicker,
          style: AppTypography.kicker(fontSize: AppTextSize.kicker, color: colors.neutral600),
        ),
        const SizedBox(height: 12),
        Text(
          l10n.onboardingExamQuestion,
          style: AppTypography.label(fontSize: AppTextSize.titleLg, weight: FontWeight.w600, color: colors.text),
        ),
        const SizedBox(height: 10),
        Text(
          l10n.onboardingExamDescription,
          style: AppTypography.body(fontSize: AppTextSize.md, color: colors.neutral400),
        ),
        const SizedBox(height: 24),
        ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: ColoredBox(
            color: colors.divider,
            child: Column(
              children: <Widget>[
                for (int i = 0; i < presets.length; i++) ...<Widget>[
                  if (i > 0) const SizedBox(height: 1),
                  _ExamCard(
                    title: presets[i].name,
                    subtitle: presets[i].subtitle,
                    trailing: l10n.onboardingExamDaysLeft(daysTo(presets[i].dateUtc, nowUtc)),
                    onTap: () => onPreset(presets[i].id),
                  ),
                ],
                const SizedBox(height: 1),
                _ExamCard(
                  title: l10n.onboardingExamOther,
                  subtitle: l10n.onboardingExamOtherSubtitle,
                  trailing: null,
                  onTap: onOwn,
                ),
              ],
            ),
          ),
        ),
        const Spacer(),
      ],
    );
  }
}

class _ExamCard extends StatelessWidget {
  const _ExamCard({required this.title, required this.subtitle, required this.trailing, required this.onTap});

  final String title;
  final String? subtitle;
  final String? trailing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = Theme.of(context).extension<AppColors>()!;
    return Material(
      color: colors.surfaceCard,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        title,
                        style: AppTypography.label(fontSize: AppTextSize.lg, weight: FontWeight.w500, color: colors.text),
                      ),
                      if (subtitle != null && subtitle!.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 2),
                        Text(subtitle!, style: AppTypography.body(fontSize: AppTextSize.sm, color: colors.neutral500)),
                      ],
                    ],
                  ),
                ),
                if (trailing != null)
                  Text(trailing!, style: AppTypography.label(fontSize: AppTextSize.md, color: colors.ember)),
                const SizedBox(width: 10),
                Icon(AppIconsRegular.caretRight, size: 13, color: colors.neutral700),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Prototipin `filter:blur()` uygulanmış aurora zeminleri. Ekran 02'deki
/// karşılığıyla aynı yorum: radyal gradient zaten yumuşak, üstüne bir de
/// `ImageFilter.blur` koymak bedava değil (SPEC §6 "aynı görünen ama daha
/// ucuz").
class _AuroraBlob extends StatelessWidget {
  const _AuroraBlob({required this.width, required this.height, required this.color, required this.stop});

  final double width;
  final double height;
  final Color color;
  final double stop;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: <Color>[color, Colors.transparent],
            stops: <double>[0, stop],
          ),
        ),
      ),
    );
  }
}

/// Prototipin krom başlığı: `--chrome` gradyanı metnin iki katı genişliğinde
/// bir shader olarak yatay kayıyor (`@keyframes shimmer`,
/// `background-position 0% → 200%`).
class _ShimmerTitle extends StatelessWidget {
  const _ShimmerTitle({required this.shimmer});

  final Animation<double> shimmer;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = Theme.of(context).extension<AppColors>()!;
    return AnimatedBuilder(
      animation: shimmer,
      builder: (BuildContext context, Widget? child) {
        return ShaderMask(
          shaderCallback: (Rect bounds) {
            return LinearGradient(
              colors: colors.chromeGradient,
              stops: AppColors.chromeGradientStops,
            ).createShader(
              Rect.fromLTWH(
                bounds.left - bounds.width * shimmer.value,
                bounds.top,
                bounds.width * 2,
                bounds.height,
              ),
            );
          },
          child: child,
        );
      },
      child: Text(
        AppLocalizations.of(context).onboardingTitle,
        style: AppTypography.display(
          fontSize: AppTextSize.heroLg,
          weight: FontWeight.w700,
          color: Colors.white,
          height: 0.95,
        ),
      ),
    );
  }
}

/// 104px'lik meşale nişanı: sönük halkanın üstünde dönen parlak yay
/// (prototipin `border-top-color` + `spin` bileşimi), arkasında duran kor.
class _FlameBadge extends StatelessWidget {
  const _FlameBadge({required this.spin});

  final Animation<double> spin;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = Theme.of(context).extension<AppColors>()!;

    return SizedBox(
      width: 104,
      height: 104,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: <Widget>[
          // Prototipte `glow` nabız gibi atıyor (opacity .28↔.7); burada orta
          // değerinde duruyor — ekranda zaten iki animasyon var, üçüncüsü aynı
          // görüntüyü pahalıya alırdı (SPEC §6).
          IgnorePointer(
            child: Container(
              width: 136,
              height: 136,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: <Color>[colors.emberDim, Colors.transparent],
                  stops: const <double>[0, 0.66],
                ),
              ),
            ),
          ),
          RotationTransition(
            turns: spin,
            child: RepaintBoundary(
              child: CustomPaint(
                size: const Size.square(104),
                painter: _FlameRingPainter(arc: colors.ember, ring: colors.ember.withValues(alpha: 0.35)),
              ),
            ),
          ),
          Icon(AppIconsFill.flame, size: 56, color: colors.ember),
        ],
      ),
    );
  }
}

class _FlameRingPainter extends CustomPainter {
  const _FlameRingPainter({required this.arc, required this.ring});

  final Color arc;
  final Color ring;

  /// Prototipin `border-top-color`u tek bir kenarı boyuyor — dairede bunun
  /// karşılığı tepedeki çeyrek yay.
  static const double _arcSweep = math.pi / 2;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect circle = Rect.fromLTWH(0.5, 0.5, size.width - 1, size.height - 1);
    final Paint paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = ring;
    canvas.drawOval(circle, paint);
    paint.color = arc;
    canvas.drawArc(circle, -math.pi / 2 - _arcSweep / 2, _arcSweep, false, paint);
  }

  @override
  bool shouldRepaint(_FlameRingPainter oldDelegate) => oldDelegate.arc != arc || oldDelegate.ring != ring;
}

/// [_PermissionRow]'un ikon rengi — `AppColors` `Theme`den okunduğu için
/// satırlar `const` kurulabilsin diye renk doğrudan değil, rol olarak
/// geçiriliyor.
enum _PermissionTint { accent, mint }

/// İzin kartı satırı: ne istendiğini ve **neden** istendiğini söyler; sistem
/// diyaloğu ancak bu bağlamdan sonra açılır.
class _PermissionRow extends StatelessWidget {
  const _PermissionRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.tint,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final _PermissionTint tint;

  @override
  Widget build(BuildContext context) {
    final AppColors colors = Theme.of(context).extension<AppColors>()!;
    final Color iconColor = switch (tint) {
      _PermissionTint.accent => colors.accent300,
      _PermissionTint.mint => colors.mint,
    };

    return ColoredBox(
      color: colors.surfaceCard,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(
          children: <Widget>[
            Icon(icon, size: 23, color: iconColor),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style: AppTypography.label(
                        fontSize: AppTextSize.lg, weight: FontWeight.w500, color: colors.text),
                  ),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: AppTypography.body(fontSize: AppTextSize.md, color: colors.neutral500)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
