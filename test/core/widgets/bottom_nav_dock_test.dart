import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:focussayac/core/theme/app_theme.dart';
import 'package:focussayac/core/widgets/bottom_nav_bar.dart';
import 'package:focussayac/l10n/gen/app_localizations.dart';

/// DECISIONS R16: çubuk üç düğmeli gezinmede düğmelerin altında kalıyordu.
void main() {
  Future<Rect> barRect(WidgetTester tester, {required double inset, Size size = const Size(390, 844)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.view.viewPadding = FakeViewPadding(bottom: inset);
    tester.view.padding = FakeViewPadding(bottom: inset);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildAppTheme(),
          locale: const Locale('tr'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            body: Stack(children: <Widget>[BottomNavDock(active: AppNavTab.countdown)]),
          ),
        ),
      ),
    );
    await tester.pump();
    return tester.getRect(find.byType(BottomNavBar));
  }

  for (final (String name, double inset) in <(String, double)>[
    ('pay yok', 0),
    ('hareketle gezinme', 24),
    ('üç düğme', 48),
    ('kalın üretici çubuğu', 64),
  ]) {
    for (final Size size in const <Size>[Size(320, 568), Size(390, 844), Size(800, 1280), Size(844, 390)]) {
      testWidgets('çubuk sistem alanına girmiyor: $name, ${size.width.toInt()}x${size.height.toInt()}',
          (WidgetTester tester) async {
        final Rect rect = await barRect(tester, inset: inset, size: size);
        final double aboveSystem = size.height - inset - rect.bottom;
        expect(aboveSystem, greaterThanOrEqualTo(kBottomNavSystemGap));
        expect(size.height - rect.bottom, greaterThanOrEqualTo(kBottomNavMargin));
        expect(rect.left, 20);
        expect(rect.right, size.width - 20);
        // Gövde `SafeArea` + [kBottomNavReservedSpace] kadar boşluk bırakıyor;
        // çubuk o boşluğun içinde kalmalı.
        expect(size.height - inset - rect.top, lessThanOrEqualTo(kBottomNavReservedSpace));
      });
    }
  }
}
