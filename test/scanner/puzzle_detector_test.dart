import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/scramble.dart';
import 'package:megamorphic_cube_solver/scanner/puzzle_detector.dart';
import 'package:megamorphic_cube_solver/scanner/scan_image.dart';

import 'scan_test_utils.dart';

void main() {
  final side = sampleScrambleState().stickers.sublist(
      Side.F.index * 36, Side.F.index * 36 + 36);

  test('finds the puzzle quad next to a hand and a thin red cable', () {
    const w = 300, h = 400;
    final quad = tiltedQuad(w.toDouble(), h.toDouble());
    final img = renderSide(side, quad, w, h);
    // A skin-coloured hand on the left, touching the puzzle's edge.
    for (var y = 150; y < 330; y++) {
      for (var x = 0; x < 64; x++) {
        img.setPixel(x, y, skin[0], skin[1], skin[2]);
      }
    }
    // A saturated red cable crossing the frame and touching the puzzle.
    for (var x = 0; x < w; x++) {
      for (var t = 0; t < 3; t++) {
        img.setPixel(x, 60 + x ~/ 4 + t, 150, 30, 30);
      }
    }
    final det = detectPuzzle(img)!;
    expect(det.looksLikeSide, isTrue);
    for (var i = 0; i < 4; i++) {
      expect(det.quad[i].distanceTo(quad[i]), lessThan(w * 0.05),
          reason: 'corner $i: ${det.quad} vs $quad');
    }
  });

  test('no puzzle in a frame of background and skin', () {
    final img = ScanImage.filled(200, 300, 15, 15, 15);
    for (var y = 50; y < 250; y++) {
      for (var x = 40; x < 160; x++) {
        img.setPixel(x, y, skin[0], skin[1], skin[2]);
      }
    }
    expect(detectPuzzle(img), isNull);
  });

  test('the hold meter fills while matching and survives a shaky hand', () {
    final m = HoldMeter();
    var now = DateTime(2026);
    double step(bool ok) =>
        m.update(ok, now = now.add(const Duration(milliseconds: 175)));
    expect(step(true), 0);
    expect(step(true), closeTo(0.25, 1e-9));
    expect(step(true), closeTo(0.5, 1e-9));
    // One bad frame only costs a little.
    expect(step(false), closeTo(0.25, 1e-9));
    for (var i = 0; i < 3; i++) {
      step(true);
    }
    expect(step(true), 1);
    for (var i = 0; i < 4; i++) {
      step(false);
    }
    expect(step(false), 0);
  });
}
