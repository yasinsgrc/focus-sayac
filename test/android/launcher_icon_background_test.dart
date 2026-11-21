import 'dart:io';
import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:focussayac/core/theme/app_colors.dart';

/// Launcher simgesi ("Gece karosu", 2026-11-21) iki kaynaktan cikiyor ve
/// ikisi ayrisamaz: API 26+ cihazlarda adaptive zemin XML'i, Play Console'a
/// yuklenen 512x512 ile API 26 oncesi mipmap'lerde ise
/// `tool/generate_app_icon.py`nin rasterize ettigi zemin. Biri degisip digeri
/// kalirsa cihazdaki simge magaza gorselinden farkli gorunur.
///
/// Ayrica zemin **temaya bagli olmamali**: bir kez `@color/focus_bg`e
/// baglanmisti; launcher onu sistem temasiyla cozdugu icin acik modda simge
/// krem zeminli cikiyordu (madde 38).
void main() {
  const String xmlPath =
      'android/app/src/main/res/drawable/ic_launcher_background.xml';
  const String pyPath = 'tool/generate_app_icon.py';

  String read(String path) {
    final File file = File(path);
    expect(file.existsSync(), isTrue, reason: '$path bulunamadi');
    return file.readAsStringSync();
  }

  /// Yorumlar haric govde: dosyanin kendi aciklamasi hatayi anlatmak icin
  /// `@color/focus_bg`i anmak zorunda, bu bir bagimlilik degil.
  String body(String path) =>
      read(path).replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '');

  /// `NAME = (0xRR, 0xGG, 0xBB)` sabitini `RRGGBB` olarak dondurur.
  String pyRgb(String name) {
    final RegExpMatch? m = RegExp(
      '^$name\\s*=\\s*\\(0x([0-9A-Fa-f]{2}),\\s*0x([0-9A-Fa-f]{2}),\\s*0x([0-9A-Fa-f]{2})\\)',
      multiLine: true,
    ).firstMatch(read(pyPath));
    expect(m, isNotNull, reason: '$pyPath icinde $name sabiti bulunamadi');
    return '${m!.group(1)}${m.group(2)}${m.group(3)}'.toUpperCase();
  }

  /// XML'deki `n`. `<gradient>` blogunun bir niteligi.
  String gradientAttr(int n, String attr) {
    final List<RegExpMatch> blocks =
        RegExp(r'<gradient\b(.*?)/>', dotAll: true).allMatches(body(xmlPath)).toList();
    expect(blocks.length, greaterThan(n), reason: '$xmlPath icinde gradyan eksik');
    final RegExpMatch? m =
        RegExp('android:$attr="([^"]+)"').firstMatch(blocks[n].group(1)!);
    expect(m, isNotNull, reason: '$n. gradyanda $attr yok');
    return m!.group(1)!.toUpperCase();
  }

  test('karo gradyani ureteciyle ayni', () {
    expect(gradientAttr(0, 'startColor'), '#FF${pyRgb('TILE_TOP')}');
    expect(gradientAttr(0, 'endColor'), '#FF${pyRgb('TILE_BOTTOM')}');
    expect(gradientAttr(0, 'angle'), '270', reason: 'gradyan ustten alta olmali');
  });

  test('isima ureteciyle ayni', () {
    final RegExpMatch? alpha = RegExp(r'^HALO_ALPHA\s*=\s*0x([0-9A-Fa-f]{2})', multiLine: true)
        .firstMatch(read(pyPath));
    expect(alpha, isNotNull, reason: '$pyPath icinde HALO_ALPHA yok');
    expect(gradientAttr(1, 'startColor'), '#${alpha!.group(1)!.toUpperCase()}${pyRgb('HALO')}');
    expect(gradientAttr(1, 'endColor'), '#00${pyRgb('HALO')}');
  });

  test('adaptive zemin temaya bagli bir tokene baglanmiyor', () {
    expect(
      body(xmlPath),
      isNot(contains('@color/')),
      reason: 'simge zemini niteleyiciye gore cozulen bir tokene baglanmis',
    );
  });

  test('alev silueti Dart paletinin koyu bg tokeniyle ayni', () {
    final Color expected = AppColors.dark().bg;
    String hex(double c) => (c * 255).round().toRadixString(16).padLeft(2, '0');
    expect(
      pyRgb('BG'),
      '${hex(expected.r)}${hex(expected.g)}${hex(expected.b)}'.toUpperCase(),
      reason: 'simge ureteci uygulamanin koyu zemininden ayrismis',
    );
  });
}
