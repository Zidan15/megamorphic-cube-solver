import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/engine/scramble.dart';
import 'package:megamorphic_cube_solver/solve/solve_views.dart';
import 'package:megamorphic_cube_solver/visualizer/morphix_painter.dart';

void main() {
  // Half way through this turn an edge behind the red face used to show
  // through it as a loose line.
  testWidgets('a piece does not show its own hidden edge', (tester) async {
    await tester.runAsync(() async {
      final (yaw, pitch) = viewFor(Side.F);
      final cam = MorphixCamera(defaultYaw: yaw, defaultPitch: pitch);
      final rec = ui.PictureRecorder();
      MorphixPainter(
        state: MorphixState.solved().applyAll(randomScramble(Random(2))),
        camera: cam,
        activeMove: Move.parse('F'),
        progress: 0.74,
      ).paint(ui.Canvas(rec), const ui.Size(480, 480));
      final img = await rec.endRecording().toImage(480, 480);
      final px = (await img.toByteData())!;
      var darkest = 255;
      for (var y = 119; y <= 125; y++) {
        darkest = min(darkest, px.getUint8((y * 480 + 254) * 4));
      }
      expect(darkest, greaterThan(200));
      cam.dispose();
    });
  });
}
