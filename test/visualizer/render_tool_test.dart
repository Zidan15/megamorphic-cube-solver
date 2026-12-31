// Render tool: writes PNGs of the 3D puzzle for visual inspection.
//
//   flutter test test/visualizer/render_tool_test.dart --dart-define=RENDER=true
//
// Output goes to build/renders/ (git-ignored). Without the define the test
// is skipped.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/engine/scramble.dart';
import 'package:megamorphic_cube_solver/visualizer/morphix_painter.dart';

const _render = bool.fromEnvironment('RENDER');

Future<void> _png(String name, MorphixPainter painter,
    {double size = 720}) async {
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec);
  canvas.drawRect(Rect.fromLTWH(0, 0, size, size),
      Paint()..color = const Color(0xFF1E1F24));
  painter.paint(canvas, Size(size, size));
  final img = await rec.endRecording().toImage(size.toInt(), size.toInt());
  final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
  final f = File('build/renders/$name.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(bytes!.buffer.asUint8List());
}

void main() {
  testWidgets('render PNGs', (tester) async {
    await tester.runAsync(() async {
      final cam = MorphixCamera();
      final solved = MorphixState.solved();
      final scrambled = sampleScrambleState();
      await _png('solved', MorphixPainter(state: solved, camera: cam));
      await _png('scrambled', MorphixPainter(state: scrambled, camera: cam));
      await _png(
          'midturn',
          MorphixPainter(
              state: solved.applyAll(Move.parseSequence("R U")),
              camera: cam,
              activeMove: Move.parse('F'),
              progress: 0.45));
      await _png(
          'shifted_pick',
          MorphixPainter(
            state: solved.applyAll(Move.parseSequence("R U'")),
            camera: cam,
            activeMove: Move.parse('R'),
            showArrow: true,
            highlightSlots: {const Vec3(0, 1, 1), const Vec3(1, 1, 1)},
            selectedSlot: const Vec3(0, 0, 1),
          ));
      final cam2 = MorphixCamera()..lookAt(faceNormals[0], animate: false);
      await _png('face_yellow', MorphixPainter(state: solved, camera: cam2));
      final cam3 = MorphixCamera(defaultYaw: 0.4, defaultPitch: -0.35);
      await _png('solved_below', MorphixPainter(state: solved, camera: cam3));
      cam.dispose();
      cam2.dispose();
      cam3.dispose();
    });
  }, skip: !_render);
}
