import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:focussayac/core/theme/app_theme.dart';
import 'package:focussayac/features/focus_session/widgets/focus_flourishes.dart';

Widget _host(Widget child, {bool reduceMotion = false}) => MaterialApp(
      theme: buildAppTheme(),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: Scaffold(body: Center(child: child)),
      ),
    );

void main() {
  // SPEC.md §6: duraklatılmış seans süresiz açık kalabiliyor — közler orada
  // tek kare üretmemeli. `pumpAndSettle` sonsuz bir tikleyicide zaman aşımına
  // düşerdi; düşmemesi tikleyicinin durduğunu kanıtlıyor.
  testWidgets('közler etkin değilken kare üretmiyor', (WidgetTester tester) async {
    await tester.pumpWidget(_host(const RisingEmbers(active: false, intensity: 1, color: Colors.orange)));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(RisingEmbers), matching: find.byType(CustomPaint)),
      findsNothing,
    );
  });

  testWidgets('"hareketi azalt" açıkken közler çizilmiyor', (WidgetTester tester) async {
    await tester.pumpWidget(
      _host(const RisingEmbers(active: true, intensity: 1, color: Colors.orange), reduceMotion: true),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(RisingEmbers), matching: find.byType(CustomPaint)),
      findsNothing,
    );
  });

  testWidgets('süren seansta közler kendi katmanında çiziliyor', (WidgetTester tester) async {
    await tester.pumpWidget(_host(const RisingEmbers(active: true, intensity: 0.5, color: Colors.orange)));
    await tester.pump(const Duration(milliseconds: 100));
    expect(
      find.descendant(of: find.byType(RisingEmbers), matching: find.byType(RepaintBoundary)),
      findsOneWidget,
    );
    // Ağacı söküp tikleyiciyi durdur.
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('sayaç ekran okuyucuya tek cümle olarak okunuyor', (WidgetTester tester) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await tester.pumpWidget(_host(const SlidingClock(
      text: '24:56',
      semanticsLabel: '24:56 kaldı',
      style: TextStyle(fontSize: 40),
    )));
    expect(find.bySemanticsLabel('24:56 kaldı'), findsOneWidget);
    expect(find.text('24:'), findsOneWidget);
    expect(find.text('56'), findsOneWidget);

    // Saniye değişince yeni rakam geliyor, geçiş bitince eskisi ağaçtan çıkıyor.
    await tester.pumpWidget(_host(const SlidingClock(
      text: '24:55',
      semanticsLabel: '24:55 kaldı',
      style: TextStyle(fontSize: 40),
    )));
    await tester.pumpAndSettle();
    expect(find.text('55'), findsOneWidget);
    expect(find.text('56'), findsNothing);
    handle.dispose();
  });
}
