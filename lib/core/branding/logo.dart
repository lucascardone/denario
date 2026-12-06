import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Brand colors: an ink coin struck on Denario yellow.
abstract final class Brand {
  /// Icon background (same as the app's default palette).
  static const yellow = Color(0xFFFFD000);

  /// The coin: warm near-black.
  static const ink = Color(0xFF221C00);
}

/// Which layers of the logo to paint. Android adaptive icons need them
/// separately (background / foreground / monochrome); the app and the
/// legacy icon use [full].
enum LogoLayer { full, background, foreground, monochrome }

/// The Denario logo: a struck coin (rim, beaded border like Roman coins and
/// a D) in ink on yellow. Drawn on a 108x108 grid (Android adaptive icon size):
/// the coin's radius is 31, inside the 33-unit safe zone of any launcher
/// mask.
class DenarioLogoPainter extends CustomPainter {
  const DenarioLogoPainter({
    this.layer = LogoLayer.full,
    this.zoom = 1,
    this.beads = true,
  });

  final LogoLayer layer;

  /// >1 crops into the center of the grid (legacy icons, in-app logo) so the
  /// coin fills more of the canvas.
  final double zoom;

  /// The beaded border; off for tiny sizes, where it would only be noise.
  final bool beads;

  static const _c = Offset(54, 54);

  /// Rim, beads and the D as one even-odd shape: the nesting (rim > inside
  /// of the rim > beads and D > the D's counter) punches the holes.
  static Path coinPath({bool beads = true}) {
    final shape = Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(Rect.fromCircle(center: _c, radius: 31))
      ..addOval(Rect.fromCircle(center: _c, radius: 26.6));
    if (beads) {
      const n = 20;
      for (var i = 0; i < n; i++) {
        final a = -math.pi / 2 + 2 * math.pi * i / n;
        shape.addOval(
          Rect.fromCircle(
            center: _c + Offset(math.cos(a), math.sin(a)) * 22.2,
            radius: 1.7,
          ),
        );
      }
    }
    // A geometric D, optically centered (its round side weighs more).
    const top = 39.0;
    const bottom = 69.0;
    const left = 42.0;
    const r = (bottom - top) / 2;
    const cx = 52.4;
    const t = 6.4;
    shape
      ..moveTo(left, top)
      ..lineTo(cx, top)
      ..arcToPoint(const Offset(cx, bottom), radius: const Radius.circular(r))
      ..lineTo(left, bottom)
      ..close()
      ..moveTo(left + t, top + t)
      ..lineTo(cx, top + t)
      ..arcToPoint(
        const Offset(cx, bottom - t),
        radius: const Radius.circular(r - t),
      )
      ..lineTo(left + t, bottom - t)
      ..close();
    return shape;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide / 108 * zoom;
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..scale(s)
      ..translate(-54, -54);

    if (layer == LogoLayer.full || layer == LogoLayer.background) {
      final rect = Rect.fromCenter(
        center: _c,
        width: 108 / zoom,
        height: 108 / zoom,
      );
      canvas.drawRect(rect, Paint()..color = Brand.yellow);
    }
    if (layer != LogoLayer.background) {
      canvas.drawPath(
        coinPath(beads: beads),
        Paint()
          ..color = layer == LogoLayer.monochrome ? Colors.white : Brand.ink
          ..isAntiAlias = true,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(DenarioLogoPainter old) =>
      old.layer != layer || old.zoom != zoom || old.beads != beads;
}

/// The logo as a rounded-square app icon, for use inside the app.
class DenarioLogo extends StatelessWidget {
  const DenarioLogo({super.key, this.size = 72});

  final double size;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.28),
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(
          painter: DenarioLogoPainter(zoom: 1.45, beads: size >= 40),
        ),
      ),
    );
  }
}
