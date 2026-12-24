import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../domain/flame/flame_tier.dart';

/// Meşale avatarı. **İki ayrı eksen, ayrı kanallar:**
///
/// - **Kademe** (kalıcı): boyut oranı, kor yatağı, kıvılcımlar, hâle.
///   Kümülatif odak saatinden gelir, asla küçülmez.
/// - **Seans** (geçici): çekirdek parlaklığı, titreşim genliği, kıvılcım
///   yoğunluğu. Seans bitince alev kademenin dinlenme hâline döner.
///
/// Seans [intensity]si **boyutu değiştirmiyor**. Sebep: K9→K10 arası oran
/// farkı %6; seans şişmesi eklenseydi iki eksen birbirine karışır, "kademe
/// atladım mı?" sorusu belirsizleşirdi.
///
/// Titreşimin sayısal keyframe değerleri prototipte yok (`_ds_bundle.js`
/// içinde derlenmiş); sinüs tabanlı salınım + gerilme + eğim olarak
/// yorumlandı (SPEC.md §0 kural 5, DECISIONS.md:272).
class FlameWidget extends StatefulWidget {
  const FlameWidget({
    required this.tier,
    required this.boxHeight,
    this.intensity = 0,
    this.flickering = false,
    this.desaturated = false,
    this.minDisplayScale,
    super.key,
  });

  final FlameTier tier;

  /// Yüzeyin verdiği taban ölçü: odak ekranı 98, rozet kartı 120, widget ~64
  /// (widget Kotlin'de çiziliyor — `FlameRenderer.kt` — bu koddan hiç
  /// geçmiyor). **Sözleşme:** tam büyümüş bir alev (`tier.scale == 1.0`) bu
  /// yüksekliği tam doldurur; düşük kademeler aynı oranla küçülür. Bunu
  /// `_FlameShape._kShapeHeight`e göre ölçekleyerek sağlıyoruz — aksi halde
  /// `_FlameShape`nin sabit 98'i `boxHeight`i yalnızca bir tavan gibi
  /// kırpar, asla büyütmez (rozet kartının 120'si tam bu yüzden kırılıyordu).
  final double boxHeight;

  /// Seans ilerlemesi 0→1. Yalnızca parlaklık/titreşim/kıvılcım kanallarına
  /// bağlı.
  final double intensity;

  /// Titreşim tikleyicisi çalışsın mı. Duraklatılmış seansta ve seans dışı
  /// yüzeylerde `false` — süresiz açık kalabilen bir ekranda saniyede 60 kare
  /// çizmenin sebebi yok (DECISIONS.md:816).
  final bool flickering;

  /// Duraklatılmış seans: doygunluk 0 (SPEC.md §5.5). Geçiş anlık değil:
  /// alev ~600 ms'de soğuyor / yeniden ısınıyor, sonra hiç kare üretmiyor.
  final bool desaturated;

  /// Doluysa kademe ölçeği `[minDisplayScale, 1]` aralığına sıkıştırılıyor.
  /// Odak ekranı alevin kahraman olduğu yer: K1'in 0.35'i orada bir kibrit
  /// ucu kadar kalıyordu. Sıra korunuyor (yüksek kademe hep daha büyük),
  /// yalnızca alt uç yükseliyor. `null` = kademe ölçeği olduğu gibi.
  final double? minDisplayScale;

  @override
  State<FlameWidget> createState() => _FlameWidgetState();
}

class _FlameWidgetState extends State<FlameWidget> with SingleTickerProviderStateMixin {
  late final AnimationController _flick = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1700),
  );

  @override
  void initState() {
    super.initState();
    _syncFlick();
  }

  @override
  void didUpdateWidget(FlameWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncFlick();
  }

  void _syncFlick() {
    if (widget.flickering && !_flick.isAnimating) {
      _flick.repeat();
    } else if (!widget.flickering && _flick.isAnimating) {
      _flick.stop();
    }
  }

  @override
  void dispose() {
    _flick.dispose();
    super.dispose();
  }

  static const ColorFilter _desaturate = ColorFilter.matrix(<double>[
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0, 0, 0, 1, 0,
  ]);

  /// [_desaturate] ile özdeşlik matrisi arasında doğrusal ara değer.
  static ColorFilter _saturation(double s) {
    const List<double> gray = <double>[0.2126, 0.7152, 0.0722];
    double m(int row, int col) => gray[col] * (1 - s) + (row == col ? s : 0);
    return ColorFilter.matrix(<double>[
      m(0, 0), m(0, 1), m(0, 2), 0, 0, //
      m(1, 0), m(1, 1), m(1, 2), 0, 0, //
      m(2, 0), m(2, 1), m(2, 2), 0, 0, //
      0, 0, 0, 1, 0,
    ]);
  }

  double get _displayScale {
    final double? floor = widget.minDisplayScale;
    if (floor == null) return widget.tier.scale;
    final double first = kFlameTierLadder.first.scale;
    final double t = ((widget.tier.scale - first) / (1 - first)).clamp(0.0, 1.0);
    return floor + (1 - floor) * t;
  }

  @override
  Widget build(BuildContext context) {
    final double intensity = widget.intensity.clamp(0.0, 1.0);

    Widget flame = AnimatedBuilder(
      animation: _flick,
      builder: (BuildContext context, Widget? child) {
        // Genlik seansla büyüyor: dinlenen alev hafif, tam ısınmış alev canlı
        // oynuyor. Taban 0.45, çünkü tamamen durgun bir alev ölü görünüyor.
        final double amplitude = 0.45 + 0.55 * intensity;
        final double t = _flick.value * 2 * math.pi;
        return Transform(
          alignment: Alignment.bottomCenter,
          transform: Matrix4.identity()
            ..translateByDouble(math.sin(t) * 3 * amplitude, 0.0, 0.0, 1.0)
            ..scaleByDouble(1.0, 1 + math.sin(t * 1.3) * 0.045 * amplitude, 1.0, 1.0)
            ..setEntry(0, 1, math.sin(t * 0.7) * 0.05 * amplitude),
          child: child,
        );
      },
      // İçteki sınır: alevin şekli hiç değişmiyor, yalnızca üstündeki
      // `Transform` değişiyor. Sınır sayesinde `Transform` bileşikleşiyor ve
      // kare başına iş, hazır katmanın matrisini güncellemeye iniyor.
      child: RepaintBoundary(
        child: _FlameShape(tier: widget.tier, intensity: intensity),
      ),
    );

    final Widget lit = flame;
    flame = TweenAnimationBuilder<double>(
      // `begin` yok: ilk karede hedef değerden başlıyor (duraklatılmış bir
      // seans gri açılır, soğuma animasyonu oynatmaz).
      tween: Tween<double>(end: widget.desaturated ? 0 : 1),
      duration: MediaQuery.maybeDisableAnimationsOf(context) ?? false
          ? Duration.zero
          : const Duration(milliseconds: 600),
      curve: Curves.easeOutCubic,
      child: lit,
      builder: (BuildContext context, double saturation, Widget? child) {
        if (saturation >= 1) return child!;
        if (saturation <= 0) return ColorFiltered(colorFilter: _desaturate, child: child);
        return ColorFiltered(colorFilter: _saturation(saturation), child: child);
      },
    );

    // Dıştaki sınır: bu olmadan `Transform`un her karedeki `markNeedsPaint`i
    // en yakın üst sınıra kadar çıkıyor — o sınır Ekran 03'te alevle aynı
    // katmanda duran 72px sayaç metnini de kapsıyor.
    // `_FlameShape` her zaman kendi doğal `_kShapeHeight`inde çiziliyor
    // (`Transform` layout'u etkilemez, yalnızca paint'i). `boxHeight` oranı
    // bu yüzden burada, ölçeğin içine katlanıyor: `boxHeight` tam
    // `_kShapeHeight` ise çarpan 1 (odak ekranı, regresyon yok); 120 gibi
    // daha büyük bir kutuda K10 kutuyu gerçekten dolduruyor.
    final double fillScale = (widget.boxHeight / _FlameShape._kShapeHeight) * _displayScale;

    return RepaintBoundary(
      child: SizedBox(
        height: widget.boxHeight,
        child: Transform.scale(
          scale: fillScale,
          alignment: Alignment.bottomCenter,
          child: Align(alignment: Alignment.bottomCenter, child: flame),
        ),
      ),
    );
  }
}

/// Alevin gövdesi. Ölçüler tam kademe (K10) içindir; küçük kademeler dıştaki
/// `Transform.scale` ile küçülür — tek çizim yolu, tek raster.
class _FlameShape extends StatelessWidget {
  const _FlameShape({required this.tier, required this.intensity});

  final FlameTier tier;
  final double intensity;

  /// Gövdenin közden aleve gradyanı. Koyu temada prototipin değerleri birebir.
  /// Açık temada krem uç (#FFF3D8) zeminle 1.02:1 kontrasta düşüyordu —
  /// alevin tepesi sayfaya karışıyordu; uç ember'ın kendisine çekiliyor.
  static const List<Color> _darkBody = <Color>[
    Color(0xFF7A2F0C),
    Color(0xFFFFB03A),
    Color(0xFFFFF3D8),
  ];
  static const List<Color> _lightBody = <Color>[
    Color(0xFF7A2F0C),
    Color(0xFFE8880F),
    Color(0xFFFFB03A),
  ];

  /// Bu şeklin doğal (K10) yüksekliği. `FlameWidget.boxHeight`in "kutuyu
  /// doldur" sözleşmesi bu sayıya göre ölçekleniyor — sabit burada,
  /// kullanım orada.
  static const double _kShapeHeight = 98;

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;

    // Çekirdek seansla parlıyor: dinlenirken yarı saydam, tam odakta opak.
    final double coreAlpha = 0.62 + 0.33 * intensity;

    return SizedBox(
      width: 64,
      height: _kShapeHeight,
      child: Stack(
        alignment: Alignment.bottomCenter,
        clipBehavior: Clip.none,
        children: <Widget>[
          if (tier.haloOpacity > 0)
            Positioned(
              bottom: -10,
              child: IgnorePointer(
                child: Container(
                  width: 104,
                  height: 104,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: <Color>[
                        const Color(0xFFFFB03A).withValues(alpha: tier.haloOpacity),
                        Colors.transparent,
                      ],
                      stops: const <double>[0, 0.72],
                    ),
                  ),
                ),
              ),
            ),
          if (tier.emberBase)
            Positioned(
              bottom: 0,
              child: Container(
                width: 40,
                height: 10,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  gradient: const LinearGradient(
                    colors: <Color>[Color(0x007A2F0C), Color(0xFFCC5A10), Color(0x007A2F0C)],
                  ),
                ),
              ),
            ),
          // Gövde gerçek bir alev silüeti: geniş kor tabanı, kıvrılan iki yan,
          // sola hafif eğik uç. İçinde ikinci, daha sıcak bir dil var. Şekil
          // sabit — titreşimi dıştaki `Transform` veriyor, yani bu katman
          // bir kez rasterize ediliyor.
          SizedBox(
            width: 44,
            height: 86,
            child: CustomPaint(painter: _FlameBodyPainter(dark: isDark)),
          ),
          Positioned(
            bottom: 12,
            child: Container(
              width: 18,
              height: 46,
              decoration: BoxDecoration(
                color: const Color(0xFFFFFAF0).withValues(alpha: coreAlpha),
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.elliptical(9, 28),
                  topRight: Radius.elliptical(9, 28),
                  bottomLeft: Radius.elliptical(9, 17),
                  bottomRight: Radius.elliptical(9, 17),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FlameBodyPainter extends CustomPainter {
  const _FlameBodyPainter({required this.dark});

  final bool dark;

  /// Birim kutuda (0..1) alev konturu; `scale` ile boyuta açılıyor.
  static Path _tongue(Size size, {double inset = 0, double lean = 0}) {
    final double w = size.width, h = size.height;
    double x(double v) => w * (inset + v * (1 - 2 * inset));
    double y(double v) => h * (inset * 1.6 + v * (1 - inset * 1.6));
    return Path()
      ..moveTo(x(0.5), y(1))
      ..cubicTo(x(0.06), y(1), x(-0.02), y(0.66), x(0.16), y(0.44))
      ..cubicTo(x(0.28), y(0.29), x(0.3 + lean), y(0.17), x(0.47 + lean), y(0))
      ..cubicTo(x(0.6 + lean), y(0.18), x(0.95), y(0.36), x(0.94), y(0.66))
      ..cubicTo(x(0.93), y(0.88), x(0.76), y(1), x(0.5), y(1))
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final Rect rect = Offset.zero & size;
    canvas.drawPath(
      _tongue(size, lean: -0.06),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: dark ? _FlameShape._darkBody : _FlameShape._lightBody,
          stops: const <double>[0, 0.56, 1],
        ).createShader(rect),
    );
    canvas.drawPath(
      _tongue(size, inset: 0.2, lean: 0.04),
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: <Color>[Color(0xFFE5640F), Color(0xFFFF9A2E), Color(0x00FFC566)],
          stops: <double>[0, 0.55, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_FlameBodyPainter oldDelegate) => oldDelegate.dark != dark;
}
