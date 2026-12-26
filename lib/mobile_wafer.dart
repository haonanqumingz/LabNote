import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Decorative wafer, painted at the supplied size with no network or asset I/O.
class WaferArt extends StatelessWidget {
  const WaferArt({super.key});

  @override
  Widget build(BuildContext context) => const RepaintBoundary(
    child: CustomPaint(painter: _WaferPainter(), size: Size(224, 200)),
  );
}

class _WaferPainter extends CustomPainter {
  const _WaferPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final scale = math.min(size.width / 224, size.height / 200);
    if (scale <= 0) return;
    canvas
      ..save()
      ..translate(size.width / 2, size.height / 2)
      ..rotate(-26 * math.pi / 180)
      ..scale(scale, scale * .78)
      ..rotate(23 * math.pi / 180);
    final wafer = Path()
      ..moveTo(-28, 91)
      ..arcToPoint(
        const Offset(28, 91),
        radius: const Radius.circular(95),
        largeArc: true,
      )
      ..close();
    const sheen = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment(.78, -.4),
      colors: [
        Color(0xff8ee3c3),
        Color(0xff34999a),
        Color(0xff293a74),
        Color(0xff5f78af),
        Color(0xffb798da),
        Color(0xfff1d9ba),
        Color(0xff95dfd4),
        Color(0xff278a9d),
        Color(0xff193760),
      ],
    );
    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final base = wafer.shift(const Offset(2, 4));
    canvas
      ..drawPath(base, Paint()..color = const Color(0xff10304a))
      ..drawPath(base, rim..color = const Color(0xff7ac7cf))
      ..drawPath(wafer, Paint()..shader = sheen.createShader(wafer.getBounds()))
      ..save()
      ..clipPath(wafer);
    const colors = [
      Color(0xff0c5352),
      Color(0xffd4ffea),
      Color(0xff178b8e),
      Color(0xff255979),
      Color(0xff52c0b3),
    ];
    final tint = Paint();
    final grid = Path();
    final marks = Path();
    for (var y = 0; y < 12; y++) {
      for (var x = 0; x < 12; x++) {
        final die = Rect.fromLTWH(16.0 * x - 96, 16.0 * y - 96, 16, 16);
        tint.color = colors[(x * y + 3 * x + y) % colors.length].withValues(
          alpha: .05 + (3 * x + 5 * y) % 7 * .04,
        );
        canvas.drawRect(die, tint);
        grid.addRect(die.deflate(.5));
        marks.addRect(die.deflate(3));
      }
    }
    final trace = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .7;
    canvas
      ..drawPath(grid, trace..color = const Color(0x99ecffff))
      ..drawPath(marks, trace..color = const Color(0x60062f52))
      ..restore()
      ..drawPath(wafer, rim..color = const Color(0xffc8eef6))
      ..restore();
  }

  @override
  bool shouldRepaint(_WaferPainter oldDelegate) => false;
}
