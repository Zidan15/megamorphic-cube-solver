// Renders the launcher-icon source images.
//
//   flutter test test/visualizer/icon_render_test.dart --dart-define=ICON=true
//
// Writes assets/icon/icon.png (full icon) and assets/icon/icon_fg.png
// (transparent adaptive-icon foreground). Skipped without the define.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/visualizer/morphix_painter.dart';

const _icon = bool.fromEnvironment('ICON');
const double _size = 1024;

Future<void> _write(String path, MorphixPainter painter,
    {required bool background, required double scale}) async {
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec);
  const full = Rect.fromLTWH(0, 0, _size, _size);
  if (background) {
    canvas.drawRect(
        full,
        Paint()
          ..shader = ui.Gradient.radial(
            const Offset(_size * 0.5, _size * 0.42),
            _size * 0.75,
            [const Color(0xFF2B3550), const Color(0xFF0B0E17)],
          ));
  }
  final s = _size * scale;
  canvas.save();
  canvas.translate((_size - s) / 2, (_size - s) / 2 + _size * 0.02);
  painter.paint(canvas, Size(s, s));
  canvas.restore();
  final img = await rec.endRecording().toImage(_size.toInt(), _size.toInt());
  final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
  final f = File(path)..parent.createSync(recursive: true);
  f.writeAsBytesSync(bytes!.buffer.asUint8List());
}

void main() {
  testWidgets('render icon', (tester) async {
    await tester.runAsync(() async {
      const variants = {
        'a': [-0.7, 0.55, ''],
        'b': [-0.7, 0.2, ''],
        'c': [0.75, 0.6, ''],
        'd': [-0.7, 0.55, 'R'],
      };
      const pick = String.fromEnvironment('PICK');
      for (final e in variants.entries) {
        if (pick.isNotEmpty && e.key != pick) continue;
        final v = e.value;
        final cam = MorphixCamera(
            defaultYaw: v[0] as double, defaultPitch: v[1] as double);
        final mv = v[2] as String;
        final painter = MorphixPainter(
            state: MorphixState.solved(),
            camera: cam,
            activeMove: mv.isEmpty ? null : Move.parse(mv),
            progress: 0.12,
            showArrow: false);
        final dir = pick.isEmpty ? 'build/icon_variants/${e.key}_' : 'assets/icon/';
        await _write('${dir}icon.png', painter, background: true, scale: 1.15);
        await _write('${dir}icon_fg.png', painter,
            background: false, scale: 0.74);
        cam.dispose();
      }
    });
  }, skip: !_icon);
}
