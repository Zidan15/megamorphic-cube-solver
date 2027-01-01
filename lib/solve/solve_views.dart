import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../engine/geometry.dart';
import '../engine/move_language.dart';
import '../ui/diamond_painter.dart';
import '../ui/puzzle_palette.dart';
import '../visualizer/morphix_painter.dart' show morphixHighlightColor;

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
        painter: DiamondPainter(
          physicalColour(cols[0]),
          physicalColour(cols[1]),
          outlined: true,
        ),
      ),
    );
  }
}

/// Soft spotlight behind a puzzle: the glossy stickerless plastic reads best
/// against a dark, slightly lit surface.
BoxDecoration puzzleBackdrop(ColorScheme scheme) => BoxDecoration(
      gradient: RadialGradient(
        radius: 0.95,
        colors: [
          Color.lerp(
              scheme.surfaceContainerHighest, const Color(0xFF2A2C33), 0.5)!,
          Color.lerp(scheme.surface, const Color(0xFF0E0F12), 0.6)!,
        ],
      ),
    );

/// "Back to step 7" after jumping somewhere else.
class BackChip extends StatelessWidget {
  const BackChip({
    super.key,
    required this.label,
    required this.onBack,
    required this.onDismiss,
  });
  final String label;
  final VoidCallback onBack;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return InputChip(
      backgroundColor: morphixHighlightColor,
      side: BorderSide.none,
      avatar: const Icon(Icons.undo, size: 18, color: Colors.black),
      label: Text(label),
      labelStyle: const TextStyle(
        color: Colors.black,
        fontWeight: FontWeight.w700,
      ),
      onPressed: onBack,
      onDeleted: onDismiss,
      deleteIconColor: Colors.black,
      deleteButtonTooltipMessage: 'Stay here',
    );
  }
}
