// Regenerates the launcher icons from DenarioLogoPainter:
//   flutter test tool/generate_icons_test.dart
// Not part of the normal suite (it lives outside test/).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastos/core/branding/logo.dart';

const _res = 'android/app/src/main/res';
const _densities = {
  'mdpi': 1.0,
  'hdpi': 1.5,
  'xhdpi': 2.0,
  'xxhdpi': 3.0,
  'xxxhdpi': 4.0,
};

Future<void> _png(
  String path,
  int px, {
  required LogoLayer layer,
  double zoom = 1,
  double cornerRadius = 0,
  double margin = 0,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final size = px.toDouble();
  final inner = Rect.fromLTWH(
    margin,
    margin,
    size - 2 * margin,
    size - 2 * margin,
  );
  if (cornerRadius > 0) {
    canvas.clipRRect(
      RRect.fromRectAndRadius(inner, Radius.circular(cornerRadius)),
    );
  }
  canvas.translate(inner.left, inner.top);
  DenarioLogoPainter(layer: layer, zoom: zoom).paint(canvas, inner.size);
  final image = await recorder.endRecording().toImage(px, px);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  File(path)
    ..createSync(recursive: true)
    ..writeAsBytesSync(bytes!.buffer.asUint8List());
}

void main() {
  test('generate launcher icons', () async {
    for (final MapEntry(key: name, value: d) in _densities.entries) {
      final dir = '$_res/mipmap-$name';
      final legacy = (48 * d).round();
      // Legacy (API 24-25): rounded square with a small transparent margin.
      await _png(
        '$dir/ic_launcher.png',
        legacy,
        layer: LogoLayer.full,
        zoom: 1.45,
        margin: legacy * 0.04,
        cornerRadius: legacy * 0.22,
      );
      final adaptive = (108 * d).round();
      for (final (file, layer) in [
        ('ic_launcher_background.png', LogoLayer.background),
        ('ic_launcher_foreground.png', LogoLayer.foreground),
        ('ic_launcher_monochrome.png', LogoLayer.monochrome),
      ]) {
        await _png('$dir/$file', adaptive, layer: layer);
      }
    }
    // iOS: full square and opaque (iOS applies the rounded mask). Sizes come
    // from the file names Xcode expects ("Icon-App-83.5x83.5@2x.png").
    final ios = Directory('ios/Runner/Assets.xcassets/AppIcon.appiconset');
    if (ios.existsSync()) {
      final name = RegExp(r'Icon-App-([\d.]+)x[\d.]+@(\d)x\.png$');
      for (final f in ios.listSync().whereType<File>()) {
        final m = name.firstMatch(f.path);
        if (m == null) continue;
        final px = (double.parse(m[1]!) * int.parse(m[2]!)).round();
        await _png(f.path, px, layer: LogoLayer.full, zoom: 1.45);
      }
    }
    // Store listing icon: full square, the store applies its own mask.
    await _png(
      'branding/denario_icon_512.png',
      512,
      layer: LogoLayer.full,
      zoom: 1.45,
    );
  });
}
