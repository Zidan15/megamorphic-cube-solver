import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../engine/geometry.dart';
import '../engine/move_language.dart';
import '../ui/puzzle_palette.dart';
import '../ui/settings.dart';

/// Camera angles (yaw, pitch) of the canonical hold: Front diamond facing
/// the viewer, Up diamond on top, seen slightly from above.
const (double, double) holdView = (-0.3, 0.45);

/// Camera angles that show [side] clearly while keeping the user's hold
/// recognisable (front still partly visible where possible).
(double, double) viewFor(Side side) => switch (side) {
      Side.F => (-0.25, 0.3),
      Side.U => (-0.3, 1.2),
      // Look well up from underneath: at a shallower angle the front still
      // dominates and the bottom arrow is seen edge-on (squashed).
      Side.D => (-0.3, -1.25),
      Side.R => (-1.15, 0.35),
      Side.L => (1.15, 0.35),
      // Swing round the right-hand side to look from behind and above.
      Side.B => (-2.85, 0.4),
    };

/// Object-space screen axes of [side]'s view, for wording turns in terms of
/// what the viewer sees. Matches the camera used for [side] (see
/// [MorphixCamera], whose view is `Rx(pitch)·Ry(yaw)`).
ScreenBasis screenBasisFor(Side side) {
  final (yaw, pitch) = viewFor(side);
  final sy = math.sin(yaw), cy = math.cos(yaw);
  final sp = math.sin(pitch), cp = math.cos(pitch);
  return ScreenBasis(
    // Row 0 of Rx(p)·Ry(y): screen right.
    rightX: cy,
    rightY: 0,
    rightZ: sy,
    // Transpose rows: screen up = R^T (0,1,0).
    upX: sy * sp,
    upY: cp,
    upZ: -cy * sp,
  );
}

/// Two-colour diamond swatch of a side's centre piece (physical colours).
class DiamondSwatch extends StatelessWidget {
  const DiamondSwatch({super.key, required this.side, this.size = 22});
  final Side side;
  final double size;

  @override
  Widget build(BuildContext context) {
    final cols = diamondPhysicalColours(side, currentScheme.value);
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: _DiamondPainter(
          physicalColour(cols[0]),
          physicalColour(cols[1]),
        ),
      ),
    );
  }
}

class _DiamondPainter extends CustomPainter {
  _DiamondPainter(this.a, this.b);
  final Color a, b;

  @override
  void paint(Canvas canvas, Size s) {
    final top = Offset(s.width / 2, 0), bottom = Offset(s.width / 2, s.height);
    final left = Offset(0, s.height / 2), right = Offset(s.width, s.height / 2);
    canvas.drawPath(
        Path()..addPolygon([top, left, bottom], true), Paint()..color = a);
    canvas.drawPath(
        Path()..addPolygon([top, right, bottom], true), Paint()..color = b);
    drawColourLetter(canvas, Offset(s.width * 0.3, s.height / 2), s.width * 0.42, a);
    drawColourLetter(canvas, Offset(s.width * 0.7, s.height / 2), s.width * 0.42, b);
    canvas.drawPath(
      Path()..addPolygon([top, right, bottom, left], true),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = const Color(0xCC000000),
    );
  }

  @override
  bool shouldRepaint(_DiamondPainter old) => old.a != a || old.b != b;
}

