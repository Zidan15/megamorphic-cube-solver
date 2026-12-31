import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/colour_scheme.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/engine/move_language.dart';
import 'package:megamorphic_cube_solver/solve/solve_views.dart';
import 'package:megamorphic_cube_solver/visualizer/morphix_camera.dart';

/// The painter's perspective projection (screen x right, y down, view z)
/// for a camera at the default distance.
class _Projection {
  _Projection(MorphixCamera cam) : _m = cam.viewMatrix;

  final List<double> _m;
  static const double _distance = 14.0;

  (double, double, double) call(Vec3 p) {
    final x = _m[0] * p.x + _m[1] * p.y + _m[2] * p.z;
    final y = _m[3] * p.x + _m[4] * p.y + _m[5] * p.z;
    final z = _m[6] * p.x + _m[7] * p.y + _m[8] * p.z;
    final f = _distance / (_distance - z);
    return (x * f, -y * f, z);
  }
}

/// Screen direction claimed by a turn's wording, or null for a half turn
/// (which claims no direction, only "twice").
(double, double)? _claimedDirection(String action) {
  if (action.contains('twice')) return null;
  if (action.contains('counter-clockwise')) return (-1, 0);
  if (action.contains('clockwise')) return (1, 0);
  const words = [
    ('turn it up', (0.0, -1.0)),
    ('turn it down', (0.0, 1.0)),
    ('turn it left', (-1.0, 0.0)),
    ('turn it right', (1.0, 0.0)),
    ('top moves to the right', (1.0, 0.0)),
    ('top moves to the left', (-1.0, 0.0)),
  ];
  for (final (word, dir) in words) {
    if (action.contains(word)) return dir;
  }
  fail('No direction claimed by "$action"');
}

void main() {
  test('the camera really looks at every turning side', () {
    for (final side in Side.values) {
      final (yaw, pitch) = viewFor(side);
      final cam = MorphixCamera(defaultYaw: yaw, defaultPitch: pitch);
      final d = cam.viewDirection;
      final n = side.normal;
      expect(
        d.x * n.x + d.y * n.y + d.z * n.z,
        greaterThan(0.85),
        reason: '${side.name} view is too oblique to show the turning side',
      );
      cam.dispose();
    }
  });

  test('the wording screen basis is the actual camera', () {
    for (final side in Side.values) {
      final (yaw, pitch) = viewFor(side);
      final cam = MorphixCamera(defaultYaw: yaw, defaultPitch: pitch);
      final m = cam.viewMatrix;
      final basis = screenBasisFor(side);
      expect(basis.rightX, closeTo(m[0], 1e-9), reason: side.name);
      expect(basis.rightY, closeTo(m[1], 1e-9), reason: side.name);
      expect(basis.rightZ, closeTo(m[2], 1e-9), reason: side.name);
      expect(basis.upX, closeTo(m[3], 1e-9), reason: side.name);
      expect(basis.upY, closeTo(m[4], 1e-9), reason: side.name);
      expect(basis.upZ, closeTo(m[5], 1e-9), reason: side.name);
      cam.dispose();
    }
  });

  test('wording matches the on-screen motion of all 18 moves', () {
    for (final move in Move.all) {
      final (yaw, pitch) = viewFor(move.side);
      final cam = MorphixCamera(defaultYaw: yaw, defaultPitch: pitch);
      final project = _Projection(cam);
      final phrase = describeMove(
          move, ColourScheme.standard, screenBasisFor(move.side));
      final a = project(phrase.probe);
      final b = project(phrase.probeTo);
      final dx = b.$1 - a.$1, dy = b.$2 - a.$2;
      final len = math.sqrt(dx * dx + dy * dy);
      final claim = _claimedDirection(phrase.action);
      if (claim == null) {
        // Half turn: the wording says "twice".
        final n = move.side.normal;
        expect(phrase.probeTo.x + phrase.probe.x, 2 * n.x,
            reason: move.notation);
        expect(phrase.probeTo.y + phrase.probe.y, 2 * n.y,
            reason: move.notation);
        expect(phrase.probeTo.z + phrase.probe.z, 2 * n.z,
            reason: move.notation);
        expect(len, greaterThan(0.3),
            reason: '${move.notation}: half turn barely moves on screen');
        if (move.side == Side.F || move.side == Side.B) {
          // "its top ends up at the bottom" -> moves down on screen.
          expect(dy, greaterThan(0), reason: '${move.notation}: $dy');
        } else {
          // "the part facing you ends up at the back" -> moves away.
          expect(b.$3, lessThan(a.$3), reason: move.notation);
        }
      } else {
        final along = dx * claim.$1 + dy * claim.$2;
        expect(
          along,
          greaterThan(0.25 * len),
          reason: '${move.notation}: says "${phrase.action}" but the probe '
              'moves ($dx, $dy) on screen',
        );
      }
      cam.dispose();
    }
  });

  test('back turns also tell the hands the right way, held front first', () {
    for (final move in Move.all) {
      if (move.side != Side.B || move.turns == 2) continue;
      final phrase = describeMove(
          move, ColourScheme.standard, screenBasisFor(move.side));
      // Seen from the front, +x is the user's right.
      final right = phrase.probeTo.x > phrase.probe.x;
      expect(phrase.detail, endsWith(right ? 'your right' : 'your left'),
          reason: move.notation);
    }
  });
}
