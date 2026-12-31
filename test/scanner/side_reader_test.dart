import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/scramble.dart';
import 'package:megamorphic_cube_solver/scanner/homography.dart';
import 'package:megamorphic_cube_solver/scanner/scan_image.dart';
import 'package:megamorphic_cube_solver/scanner/side_reader.dart';

import 'scan_test_utils.dart';

void main() {
  final stickers = sampleScrambleState().stickers;
  List<int> sideOf(Side s) => stickers.sublist(s.index * 36, s.index * 36 + 36);

  test('reads every triangle of a perspective-distorted side', () {
    for (final s in Side.values) {
      const w = 320, h = 420;
      final quad = tiltedQuad(w.toDouble(), h.toDouble());
      final img = renderSide(sideOf(s), quad, w, h, seed: s.index);
      final r = readSide(img, quad);
      expect(r.colors, sideOf(s), reason: s.name);
      expect(r.confidence.every((c) => c > 0.9), isTrue, reason: s.name);
    }
  });

  test('a slightly wrong outline still reads correctly', () {
    const w = 320, h = 420;
    final quad = tiltedQuad(w.toDouble(), h.toDouble());
    final img = renderSide(sideOf(Side.R), quad, w, h);
    // User/detector error of ~3% of the side length on every corner.
    final off = Quad([
      P2(quad[0].x + 5, quad[0].y - 4),
      P2(quad[1].x - 4, quad[1].y + 5),
      P2(quad[2].x + 4, quad[2].y - 5),
      P2(quad[3].x - 5, quad[3].y + 4),
    ]);
    expect(readSide(img, off).colors, sideOf(Side.R));
  });

  test('background-only regions are unknown (-1)', () {
    final dark = ScanImage.filled(200, 200, 15, 15, 15);
    final q = Quad.square(100, 100, 60);
    expect(readSide(dark, q).colors, everyElement(-1));

    final hand = ScanImage.filled(200, 200, skin[0], skin[1], skin[2]);
    expect(readSide(hand, q).colors, everyElement(-1));
  });

  test('a finger over part of the side only blanks those triangles', () {
    const w = 320, h = 420;
    final quad = tiltedQuad(w.toDouble(), h.toDouble());
    final truth = sideOf(Side.U);
    final img = renderSide(truth, quad, w, h);
    // Skin covering the bottom-left cell (cell 6).
    final hm = quad.fromUnitSquare!;
    final inv = hm.inverse()!;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final uv = inv.apply(x + 0.5, y + 0.5);
        if (uv.x >= 0 && uv.x < 0.34 && uv.y > 0.66 && uv.y <= 1) {
          img.setPixel(x, y, skin[0], skin[1], skin[2]);
        }
      }
    }
    final r = readSide(img, quad);
    for (var i = 0; i < 36; i++) {
      if (i ~/ 4 == 6) {
        expect(r.colors[i], -1, reason: 'covered triangle $i');
      } else {
        expect(r.colors[i], truth[i], reason: 'triangle $i');
      }
    }
  });

  test('triangle masks are disjoint and stay inside their cell', () {
    const size = 150;
    final seen = <int>{};
    for (var cell = 0; cell < 9; cell++) {
      for (var t = 0; t < 4; t++) {
        final px = trianglePixels(size, cell, t);
        expect(px.length, greaterThan(150));
        for (final p in px) {
          expect(seen.add(p), isTrue);
          expect((p % size) ~/ 50 + (p ~/ size) ~/ 50 * 3, cell);
        }
      }
    }
  });
}
