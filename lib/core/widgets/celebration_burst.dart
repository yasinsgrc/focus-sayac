import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_motion.dart';

/// Kutlama anının tek seferlik patlaması — rozet, meşale kademesi ve seri
/// dialoglarının ortak dili (DECISIONS R12).
///
/// Merkezden dışarı iki halka dalgası ve bir avuç kıvılcım; bir kez oynayıp
/// biter, sonsuz döngü yok. Eskiden burada düşük alfalı geniş bir radyal
/// gradyan sönüyordu: 8 bitlik ekranda halka halka bantlanıyordu (R11'in
/// kaldırdığı aynı kusur) ve hareketin kendisi "bir şey oldu" demiyordu.
///
/// Çizim tek `CustomPaint`; blur/filtre yok (SPEC §6). Kutunun dışına
/// taşıyor — çağıran `Stack`in `clipBehavior: Clip.none` olmalı. "Hareketi
/// azalt" açıkken çağıranlar bu widget'ı hiç kurmuyor.
class CelebrationBurst extends StatelessWidget {
  const CelebrationBurst({required this.color, this.size = 112, super.key});

  final Color color;

  /// Ortadaki dairenin çapı; dalgalar ve kıvılcımlar bunun dışına açılıyor.
  final double size;

  static const Duration duration = Duration(milliseconds: 1100);

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: duration,
      builder: (BuildContext context, double t, Widget? _) => CustomPaint(
        size: Size.square(size),
        painter: CelebrationBurstPainter(progress: t, color: color),
      ),
    );
  }
}

@visibleForTesting
class CelebrationBurstPainter extends CustomPainter {
  const CelebrationBurstPainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  static const int _sparkCount = 14;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || progress >= 1) return;
    final Offset center = size.center(Offset.zero);
    final double base = size.shortestSide / 2;

    void wave(double delay, double reach, double width) {
      final double local = ((progress - delay) / (1 - delay)).clamp(0.0, 1.0);
      if (local <= 0 || local >= 1) return;
      final double eased = Curves.easeOutCubic.transform(local);
      canvas.drawCircle(
        center,
        base + reach * eased,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width * (1 - eased) + 0.6
          ..color = color.withValues(alpha: 0.75 * math.pow(1 - local, 1.6).toDouble()),
      );
    }

    wave(0, base * 0.85, 3.2);
    wave(0.18, base * 1.25, 2.0);

    // Kıvılcımlar: açılar sabit (rastgelelik yok — her açılış aynı, testler
    // kararlı), mesafe ve boy kademeli. Hafif yerçekimi ucu aşağı büküyor.
    final double travel = Curves.easeOutQuart.transform(progress);
    final Paint spark = Paint();
    for (int i = 0; i < _sparkCount; i++) {
      final double jitter = ((i * 37) % 11) / 11;
      final double angle = -math.pi / 2 + i / _sparkCount * 2 * math.pi + (jitter - 0.5) * 0.35;
      final double distance = base * (0.55 + (0.9 + 0.45 * jitter) * travel);
      final double fall = 14 * progress * progress;
      final Offset at = center + Offset(math.cos(angle), math.sin(angle)) * distance + Offset(0, fall);
      final double fade = 1 - Curves.easeInQuad.transform(progress);
      spark.color = (i.isEven ? color : Color.lerp(color, Colors.white, 0.55)!).withValues(alpha: fade);
      canvas.drawCircle(at, (2.6 + 1.4 * jitter) * (1 - 0.6 * progress), spark);
    }
  }

  @override
  bool shouldRepaint(CelebrationBurstPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}

/// Kutlamanın simgesi yerine "oturarak" geliyor: küçükten hafif taşarak.
/// Hareketi azalt açıkken doğrudan son hâli.
class CelebrationPop extends StatelessWidget {
  const CelebrationPop({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final Duration duration = AppMotion.respectingMotion(context, AppMotion.slow);
    if (duration == Duration.zero) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.55, end: 1),
      duration: duration,
      curve: Curves.elasticOut,
      builder: (BuildContext context, double scale, Widget? child) => Transform.scale(scale: scale, child: child),
      child: child,
    );
  }
}
