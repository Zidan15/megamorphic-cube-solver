// Regression: orbiting the camera in small steps must not make seams or
// pieces pop (sort-order flips near cell planes, hidden seams drawn on top).
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/engine/scramble.dart';
import 'package:megamorphic_cube_solver/visualizer/morphix_painter.dart';

const _size = 480;
const _maxArea = 600;

Future<Uint8List> _render(
  MorphixState s,
  double yaw,
  double pitch, {
  Move? move,
}) async {
  final cam = MorphixCamera(defaultYaw: yaw, defaultPitch: pitch);
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, _size + 0.0, _size + 0.0),
    Paint()..color = const Color(0xFF1E1F24),
  );
  MorphixPainter(
    state: s,
    camera: cam,
    activeMove: move,
    progress: 0.4,
    showArrow: false,
  ).paint(canvas, const Size(_size + 0.0, _size + 0.0));
  final img = await rec.endRecording().toImage(_size, _size);
  cam.dispose();
  final data = await img.toByteData();
  img.dispose();
  return data!.buffer.asUint8List();
}

/// Pixels inside large changed areas (a 5x5 neighbourhood entirely
/// changed): edges sliding by a few pixels do not count, popping slivers or
/// pieces do.
int _changed(Uint8List a, Uint8List b) {
  final m = Uint8List(_size * _size);
  for (var p = 0, k = 0; p < m.length; p++, k += 4) {
    final d =
        (a[k] - b[k]).abs() +
        (a[k + 1] - b[k + 1]).abs() +
        (a[k + 2] - b[k + 2]).abs();
    if (d > 60) m[p] = 1;
  }
  var n = 0;
  for (var y = 2; y < _size - 2; y++) {
    next:
    for (var x = 2; x < _size - 2; x++) {
      for (var dy = -2; dy <= 2; dy++) {
        for (var dx = -2; dx <= 2; dx++) {
          if (m[(y + dy) * _size + x + dx] == 0) continue next;
        }
      }
      n++;
    }
  }
  return n;
}

void main() {
  // Sweeps that used to cross a cell / turning plane edge-on, where the old
  // grid-order sort flipped and cut faces or ghost seams popped in and out.
  final cases = <String, (MorphixState, Move?, double, double)>{
    'solved': (MorphixState.solved(), null, 1.2735, -0.015),
    'scrambled': (sampleScrambleState(), null, -0.1413, 0.39),
  };
  for (final e in cases.entries) {
    testWidgets('orbit is pop-free: ${e.key}', (tester) async {
      await tester.runAsync(() async {
        final (state, move, yaw0, pitch0) = e.value;
        const steps = 14;
        const dYaw = 0.0175, dPitch = -0.005; // ~1 degree steps
        Uint8List? prev;
        final diffs = <int>[];
        for (var i = 0; i < steps; i++) {
          final f = await _render(
            state,
            yaw0 + i * dYaw,
            pitch0 + i * dPitch,
            move: move,
          );
          if (prev != null) diffs.add(_changed(prev, f));
          prev = f;
        }
        // A smooth orbit only slides edges by a few pixels per step.
        for (var i = 0; i < diffs.length; i++) {
          expect(diffs[i], lessThan(_maxArea), reason: 'step $i: $diffs');
        }
      });
    });
  }
}
