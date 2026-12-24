import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_motion.dart';

/// Alevden yükselen közler (Ekran 03). SPEC.md §6 kural 4: odak sırasında
/// yalnızca meşale ve halka hareket edebilir — közler meşalenin parçası.
///
/// - **Yalnızca [active] iken kare üretiyor**: duraklatılmış seans ve "hareketi
///   azalt" açıkken tikleyici duruyor, hiçbir şey çizilmiyor.
/// - Parçacıklar durum tutmuyor: her biri zamanın kapalı bir fonksiyonu (faz =
///   zaman + sabit ofset), yani kare başına bellek ayırma yok.
/// - Yoğunluk seansla artıyor: başta 3 köz, sonda 9.
class RisingEmbers extends StatefulWidget {
  const RisingEmbers({
    required this.active,
    required this.intensity,
    required this.color,
    this.size = const Size(120, 150),
    super.key,
  });

  final bool active;
  final double intensity;
  final Color color;
  final Size size;

  @override
  State<RisingEmbers> createState() => _RisingEmbersState();
}

class _RisingEmbersState extends State<RisingEmbers> with SingleTickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  );
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _sync();
  }

  @override
  void didUpdateWidget(RisingEmbers oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  bool get _running => widget.active && !_reduceMotion;

  void _sync() {
    if (_running && !_clock.isAnimating) {
      _clock.repeat();
    } else if (!_running && _clock.isAnimating) {
      _clock.stop();
    }
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_running) return SizedBox.fromSize(size: widget.size);
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          size: widget.size,
          painter: _EmberPainter(
            time: _clock,
            intensity: widget.intensity.clamp(0.0, 1.0),
            color: widget.color,
          ),
        ),
      ),
    );
  }
}

class _EmberPainter extends CustomPainter {
  _EmberPainter({required this.time, required this.intensity, required this.color}) : super(repaint: time);

  final Animation<double> time;
  final double intensity;
  final Color color;

  static const int _max = 9;

  @override
  void paint(Canvas canvas, Size size) {
    final int count = 3 + (6 * intensity).round();
    final Paint paint = Paint();
    for (int i = 0; i < math.min(count, _max); i++) {
      // Her köz kendi hızında (≈1.6–2.6 tur / 6 sn) ve kendi ofsetinde.
      final double speed = 1.6 + (i * 0.37) % 1.0;
      final double phase = (time.value * speed + i * 0.618) % 1.0;
      final double drift = math.sin(i * 12.9898) * size.width * 0.12;
      final double sway = math.sin((time.value * speed + i) * 2 * math.pi) * 5;
      final double x = size.width / 2 + drift + sway;
      final double y = size.height * 0.9 - phase * size.height * 0.6;
      final double fadeIn = math.min(1, phase * 8);
      final double alpha = math.min(1, (1 - phase) * 1.3) * fadeIn;
      if (alpha <= 0.01) continue;
      paint.color = color.withValues(alpha: alpha);
      canvas.drawCircle(Offset(x, y), 1.6 + 2.2 * (1 - phase), paint);
    }
  }

  @override
  bool shouldRepaint(_EmberPainter oldDelegate) =>
      oldDelegate.intensity != intensity || oldDelegate.color != color;
}

/// Sayaç: dakika sabit, saniye her değişimde aşağıdan kayarak geliyor.
/// Ekran okuyucu parçaları değil tek bir "24:56 kaldı" cümlesini duyuyor.
///
/// Değişim animasyondan hızlı gelirse (sistem saati atlaması, yakalama tiki)
/// geçiş atlanıyor; yoksa rakamlar sürekli yarı saydam kalırdı.
class SlidingClock extends StatefulWidget {
  const SlidingClock({required this.text, required this.style, required this.semanticsLabel, super.key});

  /// `formatClock` çıktısı, ör. `24:56` (saatli uzun seanslarda `1:04:56`).
  final String text;
  final TextStyle style;
  final String semanticsLabel;

  @override
  State<SlidingClock> createState() => _SlidingClockState();
}

class _SlidingClockState extends State<SlidingClock> {
  DateTime _lastChange = DateTime.fromMillisecondsSinceEpoch(0);
  bool _animate = true;

  static const Duration _duration = Duration(milliseconds: 260);

  @override
  void didUpdateWidget(SlidingClock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      final DateTime now = DateTime.now();
      _animate = now.difference(_lastChange) >= _duration;
      _lastChange = now;
    }
  }

  @override
  Widget build(BuildContext context) {
    final int split = widget.text.lastIndexOf(':');
    final String head = split < 0 ? '' : widget.text.substring(0, split + 1);
    final String tail = split < 0 ? widget.text : widget.text.substring(split + 1);
    final Duration duration = _animate ? AppMotion.respectingMotion(context, _duration) : Duration.zero;

    return Semantics(
      label: widget.semanticsLabel,
      excludeSemantics: true,
      // Tek parça bir `Text` dar kutuda kendi kendine sığıyordu; iki parçalı
      // `Row` sığmazsa taşma hatası verir. Büyük yazı ölçeğinde orantılı küçül.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(head, style: widget.style),
          ClipRect(
            child: AnimatedSwitcher(
              duration: duration,
              switchInCurve: AppMotion.enter,
              switchOutCurve: AppMotion.exit,
              layoutBuilder: (Widget? current, List<Widget> previous) => Stack(
                alignment: Alignment.center,
                children: <Widget>[...previous, ?current],
              ),
              transitionBuilder: (Widget child, Animation<double> animation) {
                final bool incoming = child.key == ValueKey<String>(tail);
                final Animation<Offset> slide = Tween<Offset>(
                  begin: incoming ? const Offset(0, 0.45) : const Offset(0, -0.45),
                  end: Offset.zero,
                ).animate(animation);
                return SlideTransition(
                  position: slide,
                  child: FadeTransition(opacity: animation, child: child),
                );
              },
              child: Text(tail, key: ValueKey<String>(tail), style: widget.style),
            ),
          ),
        ],
      ),
      ),
    );
  }
}
