import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';

/// Ekran 03/09'un dairesel ilerleme halkası. SPEC.md binding haritası:
/// "Dairesel halka `FC = 2π×135` — prototipin sabiti"; prototipin
/// `viewBox="0 0 330 330"`, merkez (165,165) geometrisi birebir. Odak ve mola
/// ekranı aynı geometriyi, farklı renk kaynağıyla paylaşır (`fdg`/`mdg`
/// gradyanları ya da duraklatılmışken düz renk).
class SessionRingPainter extends CustomPainter {
  const SessionRingPainter({
    required this.progress,
    required this.colors,
    this.gradientColors,
    this.gradientStops,
    this.solidColor,
    this.tickColor,
    this.headColor,
  });

  final double progress;

  /// Painter'ın `BuildContext`i yok; palet çağıran ekrandan geçiriliyor
  /// ([CountdownRingPainter] ile aynı gerekçe).
  final AppColors colors;
  final List<Color>? gradientColors;
  final List<double>? gradientStops;
  final Color? solidColor;

  /// Doluysa dış ince çemberin yerine 60 dakika çentiği çiziliyor; ilerlemenin
  /// geçtiği çentikler bu renkte, kalanlar soluk. Çentikler "kaç dakika
  /// geçti"yi halkanın kendisinden daha ince bir çözünürlükte okutuyor.
  final Color? tickColor;

  /// Doluysa yayın ucunda küçük bir nokta + yumuşak hâle: ilerlemenin nerede
  /// olduğu 25 dakikalık bir seansta (saniyede 0,24°) uçtan okunuyor.
  final Color? headColor;

  static const double _viewBoxSize = 330;
  static const double _outerRadius = 149;
  static const double _trackRadius = 135;
  static const int _tickCount = 60;
  static const double _tickInner = 146;
  static const double _tickOuterMinor = 151;
  static const double _tickOuterMajor = 156;

  @override
  void paint(Canvas canvas, Size size) {
    final double scale = size.width / _viewBoxSize;
    final Offset center = Offset(size.width / 2, size.height / 2);

    final double clamped = progress.clamp(0.0, 1.0);
    final Color? ticks = tickColor;
    if (ticks == null) {
      canvas.drawCircle(
        center,
        _outerRadius * scale,
        Paint()
          ..color = colors.divider
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1 * scale,
      );
    } else {
      final Paint tickPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      for (int i = 0; i < _tickCount; i++) {
        final bool major = i % 5 == 0;
        final bool passed = i / _tickCount < clamped;
        final double angle = -math.pi / 2 + i / _tickCount * 2 * math.pi;
        final Offset dir = Offset(math.cos(angle), math.sin(angle));
        tickPaint
          ..color = passed ? ticks : (major ? colors.fillMedium : colors.hairline)
          ..strokeWidth = (major ? 2.2 : 1.4) * scale;
        canvas.drawLine(
          center + dir * (_tickInner * scale),
          center + dir * ((major ? _tickOuterMajor : _tickOuterMinor) * scale),
          tickPaint,
        );
      }
    }

    canvas.drawCircle(
      center,
      _trackRadius * scale,
      Paint()
        ..color = colors.hairline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 10 * scale,
    );

    final Rect progressRect = Rect.fromCircle(center: center, radius: _trackRadius * scale);
    final Paint progressPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10 * scale
      ..strokeCap = StrokeCap.round;

    final List<Color>? gradient = gradientColors;
    if (gradient != null) {
      progressPaint.shader = LinearGradient(
        begin: Alignment.bottomLeft,
        end: Alignment.topRight,
        colors: gradient,
        stops: gradientStops,
      ).createShader(progressRect);
    } else {
      progressPaint.color = solidColor ?? colors.neutral700;
    }

    const double startAngle = -math.pi / 2;
    final double sweepAngle = 2 * math.pi * clamped;
    canvas.drawArc(progressRect, startAngle, sweepAngle, false, progressPaint);

    final Color? head = headColor;
    if (head != null && clamped > 0 && clamped < 1) {
      final double a = startAngle + sweepAngle;
      final Offset tip = center + Offset(math.cos(a), math.sin(a)) * (_trackRadius * scale);
      final double haloRadius = 22 * scale;
      // Hâle bulanıklık filtresiyle değil radyal gradyanla: her karede
      // yeniden rasterize edilen bir blur SPEC.md §6'nın yasakladığı şey.
      canvas.drawCircle(
        tip,
        haloRadius,
        Paint()
          ..shader = RadialGradient(
            colors: <Color>[head.withValues(alpha: 0.55), head.withValues(alpha: 0)],
          ).createShader(Rect.fromCircle(center: tip, radius: haloRadius)),
      );
      canvas.drawCircle(tip, 3.6 * scale, Paint()..color = const Color(0xFFFFF3D8));
    }
  }

  @override
  bool shouldRepaint(covariant SessionRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.gradientColors != gradientColors ||
        oldDelegate.solidColor != solidColor ||
        oldDelegate.tickColor != tickColor ||
        oldDelegate.headColor != headColor ||
        oldDelegate.colors != colors;
  }
}
