import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/colour_scheme.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/scramble.dart';
import 'package:megamorphic_cube_solver/scanner/color_classifier.dart';
import 'package:megamorphic_cube_solver/scanner/scan_geometry.dart';
import 'package:megamorphic_cube_solver/scanner/scan_image.dart';

/// "True" plastic colours under neutral light, a bit off the defaults.
const _truth = [
  Rgb(205, 215, 25), // Yellow
  Rgb(200, 50, 70), // Red (pink)
  Rgb(15, 175, 210), // Blue (cyan)
  Rgb(55, 210, 105), // Green (lime)
];

/// Pixels measured on the reference photos of the user's puzzle, including
/// shaded faces.
const _measured = {
  kYellow: [Rgb(139, 131, 7), Rgb(185, 194, 16), Rgb(200, 225, 15), Rgb(195, 206, 9)],
  kRed: [Rgb(159, 33, 45), Rgb(153, 29, 38), Rgb(211, 53, 75), Rgb(185, 36, 52)],
  kBlue: [
    Rgb(6, 61, 81), Rgb(1, 184, 225), Rgb(5, 85, 112), Rgb(12, 178, 214),
    Rgb(12, 137, 162), Rgb(3, 197, 234), Rgb(25, 106, 119),
  ],
  kGreen: [
    Rgb(30, 211, 100), Rgb(18, 63, 17), Rgb(44, 229, 119), Rgb(68, 215, 107),
    Rgb(54, 111, 34), Rgb(71, 239, 133),
  ],
};

const _background = {
  'skin': [
    Rgb(192, 165, 159), Rgb(175, 145, 136), Rgb(161, 124, 111),
    Rgb(120, 87, 68), Rgb(174, 128, 112), Rgb(188, 155, 148),
    Rgb(177, 134, 124), Rgb(186, 142, 126), Rgb(171, 135, 121),
  ],
  'black cloth': [Rgb(14, 14, 14), Rgb(19, 19, 19), Rgb(22, 22, 22)],
  'wall': [Rgb(143, 147, 144), Rgb(115, 111, 99)],
  'wood': [Rgb(89, 66, 47)],
  'glare': [Rgb(255, 255, 255), Rgb(240, 245, 235)],
};

bool _isPuzzle(Rgb c) => isPuzzleRgb(c.r.round(), c.g.round(), c.b.round());

Rgb _light(Rgb c, double kr, double kg, double kb, Random rng) {
  double n() => (rng.nextDouble() - 0.5) * 16; // sensor noise +-8
  return Rgb(
    (c.r * kr + n()).clamp(0, 255).toDouble(),
    (c.g * kg + n()).clamp(0, 255).toDouble(),
    (c.b * kb + n()).clamp(0, 255).toDouble(),
  );
}

List<int> _sideLabels(Side side) {
  final s = sampleScrambleState().stickers;
  return s.sublist(side.index * 36, side.index * 36 + 36);
}

void main() {
  group('ColorClassifier', () {
    test('default references classify as themselves', () {
      final c = ColorClassifier();
      for (var i = 0; i < 4; i++) {
        expect(c.classify(ColorClassifier.defaultReferences[i]).color, i);
        expect(c.classify(_truth[i]).color, i);
      }
    });

    test('measured pixels of the real puzzle classify correctly', () {
      final c = ColorClassifier();
      final lut = c.lut();
      for (final e in _measured.entries) {
        for (final px in e.value) {
          expect(c.classify(px).color, e.key, reason: '$px');
          expect(lut.classify(px.r.round(), px.g.round(), px.b.round()),
              e.key,
              reason: 'LUT $px');
          expect(_isPuzzle(px), isTrue, reason: 'mask $px');
        }
      }
    });

    test('segmentation rejects skin, black cloth, wall, wood and glare', () {
      for (final e in _background.entries) {
        for (final px in e.value) {
          expect(_isPuzzle(px), isFalse, reason: '${e.key} $px');
        }
      }
    });

    // Phones auto white balance, so only moderate casts are expected.
    final lights = <String, List<double>>{
      'neutral': [1, 1, 1],
      'slightly warm': [1.12, 1.0, 0.85],
      'cool daylight/LED': [0.85, 1.0, 1.15],
      'dim': [0.6, 0.6, 0.6],
      'bright': [1.1, 1.1, 1.1],
    };

    for (final e in lights.entries) {
      test('scanned sides classify correctly under ${e.key} light', () {
        final rng = Random(42);
        final c = ColorClassifier();
        final [kr, kg, kb] = e.value;
        for (final side in Side.values) {
          final labels = _sideLabels(side);
          final samples = [
            for (final l in labels) _light(_truth[l], kr, kg, kb, rng)
          ];
          final got = [for (final m in c.classifyAll(samples)) m.color];
          expect(got, labels, reason: '${side.name} under ${e.key}');
        }
      });
    }

    test('single-sticker samples under warm and cool light (no context)', () {
      final rng = Random(1);
      final c = ColorClassifier();
      for (var i = 0; i < 4; i++) {
        expect(c.classify(_light(_truth[i], 1.12, 1.0, 0.85, rng)).color, i,
            reason: 'warm ${kPuzzleColorNames[i]}');
        expect(c.classify(_light(_truth[i], 0.85, 1.0, 1.15, rng)).color, i,
            reason: 'cool ${kPuzzleColorNames[i]}');
      }
    });

    test('mono-colour side under slightly warm light', () {
      final rng = Random(3);
      final c = ColorClassifier();
      for (var col = 0; col < 4; col++) {
        final samples = [
          for (var i = 0; i < 36; i++) _light(_truth[col], 1.12, 1.0, 0.85, rng)
        ];
        expect(c.classifyAll(samples).every((m) => m.color == col), isTrue,
            reason: kPuzzleColorNames[col]);
      }
    });

    test('calibration teaches an unusual shade', () {
      const odd = Rgb(150, 150, 40); // olive: not clearly any default
      final c = ColorClassifier();
      final before = c.classify(odd).color;
      final target = before == kGreen ? kYellow : kGreen;
      c.calibrate(target, const [odd, Rgb(148, 152, 44)]);
      expect(c.calibrated[target], isTrue);
      expect(c.classify(odd).color, target);
      c.resetCalibration();
      expect(c.classify(odd).color, before);
    });
  });

  group('pixel sources', () {
    test('YUV420 (semi-planar, pixel stride 2) converts back to RGB', () {
      const w = 16, h = 16;
      const col = Rgb(200, 40, 60);
      // BT.601 full range forward transform.
      final y = (0.299 * col.r + 0.587 * col.g + 0.114 * col.b).round();
      final u = (128 - 0.168736 * col.r - 0.331264 * col.g + 0.5 * col.b).round();
      final v = (128 + 0.5 * col.r - 0.418688 * col.g - 0.081312 * col.b).round();
      final yPlane = Uint8List(w * h)..fillRange(0, w * h, y);
      final uv = Uint8List(w * h ~/ 2);
      for (var i = 0; i < uv.length; i += 2) {
        uv[i] = u;
        uv[i + 1] = v;
      }
      final src = Yuv420Source(
        width: w,
        height: h,
        yPlane: yPlane,
        uPlane: uv,
        vPlane: Uint8List.sublistView(uv, 1),
        yRowStride: w,
        uvRowStride: w,
        uvPixelStride: 2,
      );
      final got = averagePatch(src, 8, 8, radius: 3, step: 1);
      expect(got.r, closeTo(col.r, 3));
      expect(got.g, closeTo(col.g, 3));
      expect(got.b, closeTo(col.b, 3));
    });

    test('BGRA source', () {
      final bytes = Uint8List.fromList([10, 20, 30, 255]);
      final p = Bgra8888Source(width: 1, height: 1, bytes: bytes).pixel(0, 0);
      expect([p.r, p.g, p.b], [30, 20, 10]);
    });

    test('trimmed patch mean ignores glare', () {
      final px = List<Rgb>.filled(100, const Rgb(30, 150, 80));
      for (var i = 0; i < 12; i++) {
        px[i * 8] = const Rgb(255, 255, 255);
      }
      final got = averagePatch(RgbImageSource(10, 10, px), 5, 5,
          radius: 5, step: 1);
      expect(got.g, closeTo(150, 1));
      expect(got.r, closeTo(30, 1));
    });
  });

  group('scan geometry', () {
    test('guidance names physical colours and real opposite sides', () {
      const b = ColourScheme.mirrored;
      expect(findInstruction(null, Side.F), 'Find the Red/Blue diamond');
      expect(findInstruction(null, Side.F, b), 'Find the Red/Green diamond');
      expect(holdInstruction(Side.F, b), 'Red on the left, Green on the right');
      for (final from in Side.values) {
        for (final to in Side.values) {
          expect(findInstruction(from, to).contains('opposite'),
              from.normal == -to.normal);
        }
      }
      // A solved diamond held with [holdUp] on top really has its first
      // colour on the left, in both layouts.
      for (final scheme in [ColourScheme.standard, b]) {
        for (final side in Side.values) {
          final up = holdUp(side, scheme);
          final right = Vec3(
              up.y * side.normal.z - up.z * side.normal.y,
              up.z * side.normal.x - up.x * side.normal.z,
              up.x * side.normal.y - up.y * side.normal.x);
          final c = centerPhysical(side, scheme);
          expect(faceNormals[scheme.toModel(c[0])].dot(right), lessThan(0));
          expect(faceNormals[scheme.toModel(c[1])].dot(right), greaterThan(0));
        }
      }
      // Every side has a distinct pair of centre colours.
      final pairs = {for (final s in Side.values) diamondName(s)};
      expect(pairs.length, 6);
    });

    test('ScanImage.fromSource turns a sensor-90 buffer upright', () {
      // Upright 2x3 image with a marker at upright (1, 0).
      const bw = 3, bh = 2; // raw buffer (landscape)
      final px = List<Rgb>.filled(bw * bh, const Rgb(0, 0, 0));
      final (bx, by) = displayToBuffer(1, 0, bw, bh, 90);
      px[by.round() * bw + bx.round()] = const Rgb(255, 0, 0);
      final img = ScanImage.fromSource(RgbImageSource(bw, bh, px), rotation: 90);
      expect([img.width, img.height], [2, 3]);
      expect(img.pixel(1, 0).r, 255);
      expect(img.pixel(0, 0).r, 0);
    });
  });
}
