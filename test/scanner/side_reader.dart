/// Reads the 36 triangle colours of one side from a still image and the
/// side's outline quad (pure Dart).
///
/// The quad is perspective-warped to a canonical square, split into the
/// 3x3 cut-line grid (the cut planes project to straight lines when the
/// puzzle is seen along a cube axis) and every cell into its 4 diagonal
/// triangles (0 top, 1 right, 2 bottom, 3 left). Each triangle, shrunk
/// away from its borders, is read by a robust per-pixel vote that ignores
/// background, skin, shadow and glare, so slightly misaligned layers or
/// partly hidden pieces only lower the confidence instead of corrupting
/// the result. Weak triangles come back as -1 for the user to fix.
library;

import 'dart:typed_data';

import 'package:megamorphic_cube_solver/scanner/color_classifier.dart';
import 'package:megamorphic_cube_solver/scanner/homography.dart';
import 'package:megamorphic_cube_solver/scanner/scan_image.dart';

class SideReading {
  /// 36 PHYSICAL colour ids (cell * 4 + triangle), -1 = unknown.
  final List<int> colors;

  /// Winner share of the vote per triangle (0 when nothing valid).
  final List<double> confidence;

  /// Number of usable (puzzle-coloured) pixels per triangle.
  final List<int> validPixels;

  /// White-balance gains that were applied.
  final List<double> gains;

  const SideReading(this.colors, this.confidence, this.validPixels, this.gains);

  static final SideReading unknown = SideReading(
      List.filled(36, -1), List.filled(36, 0), List.filled(36, 0),
      const [1, 1, 1]);

  int get unknownCount => colors.where((c) => c < 0).length;
}

/// Perspective-warps [quad] of [img] onto a [size] x [size] square
/// (nearest neighbour). Pixels mapping outside [img] are black.
ScanImage warpQuad(ScanImage img, Quad quad, int size) {
  final out = Uint8List(size * size * 3);
  final h = quad.fromUnitSquare;
  if (h == null) return ScanImage(size, size, out);
  final m = h.m;
  final src = img.rgb;
  final w = img.width, ht = img.height;
  for (var y = 0; y < size; y++) {
    final v = (y + 0.5) / size;
    for (var x = 0; x < size; x++) {
      final u = (x + 0.5) / size;
      final d = m[6] * u + m[7] * v + m[8];
      final sx = ((m[0] * u + m[1] * v + m[2]) / d).floor();
      final sy = ((m[3] * u + m[4] * v + m[5]) / d).floor();
      if (sx < 0 || sy < 0 || sx >= w || sy >= ht) continue;
      final i = (sy * w + sx) * 3, o = (y * size + x) * 3;
      out[o] = src[i];
      out[o + 1] = src[i + 1];
      out[o + 2] = src[i + 2];
    }
  }
  return ScanImage(size, size, out);
}

/// Pixel indices (into a [size]^2 square) of triangle [tri] of [cell],
/// shrunk towards its centroid by [shrink] (fraction of its extent removed
/// on every side).
List<int> trianglePixels(int size, int cell, int tri, {double shrink = 0.15}) {
  final c = size / 3;
  final x0 = (cell % 3) * c, y0 = (cell ~/ 3) * c;
  final tl = (x0, y0), tr = (x0 + c, y0), br = (x0 + c, y0 + c);
  final bl = (x0, y0 + c), ce = (x0 + c / 2, y0 + c / 2);
  final (a, b) = switch (tri) {
    0 => (tl, tr),
    1 => (tr, br),
    2 => (br, bl),
    _ => (bl, tl),
  };
  final gx = (a.$1 + b.$1 + ce.$1) / 3, gy = (a.$2 + b.$2 + ce.$2) / 3;
  final k = 1 - 2 * shrink;
  (double, double) s((double, double) p) =>
      (gx + (p.$1 - gx) * k, gy + (p.$2 - gy) * k);
  final p0 = s(a), p1 = s(b), p2 = s(ce);
  double edge((double, double) p, (double, double) q, double x, double y) =>
      (q.$1 - p.$1) * (y - p.$2) - (q.$2 - p.$2) * (x - p.$1);
  final area = edge(p0, p1, p2.$1, p2.$2);
  final out = <int>[];
  final xs = x0.floor(), xe = (x0 + c).ceil();
  final ys = y0.floor(), ye = (y0 + c).ceil();
  for (var y = ys; y < ye && y < size; y++) {
    for (var x = xs; x < xe && x < size; x++) {
      final px = x + 0.5, py = y + 0.5;
      final e0 = edge(p0, p1, px, py), e1 = edge(p1, p2, px, py);
      final e2 = edge(p2, p0, px, py);
      final inside = area > 0
          ? (e0 >= 0 && e1 >= 0 && e2 >= 0)
          : (e0 <= 0 && e1 <= 0 && e2 <= 0);
      if (inside) out.add(y * size + x);
    }
  }
  return out;
}

final Map<(int, double), List<List<int>>> _triCache = {};

List<List<int>> _triangles(int size, double shrink) =>
    _triCache.putIfAbsent((size, shrink), () => [
          for (var cell = 0; cell < 9; cell++)
            for (var t = 0; t < 4; t++)
              trianglePixels(size, cell, t, shrink: shrink)
        ]);

/// Reads one side. See the library docs.
///
/// * [minValidFraction]: share of a triangle's pixels that must be puzzle
///   coloured for it to be read at all.
/// * [minShare]: share of the valid pixels the winning colour needs.
SideReading readSide(
  ScanImage img,
  Quad quad, {
  ColorClassifier? classifier,
  int warpSize = 150,
  double shrink = 0.15,
  double minValidFraction = 0.2,
  double minShare = 0.6,
  bool whiteBalance = true,
}) {
  final cls = classifier ?? ColorClassifier();
  final warped = warpQuad(img, quad, warpSize);
  final px = warped.rgb;
  final tris = _triangles(warpSize, shrink);

  // Valid pixels per triangle and their mean (for white balance).
  final valid = <List<int>>[];
  final means = <Rgb>[];
  for (final t in tris) {
    final v = <int>[];
    var r = 0, g = 0, b = 0;
    for (final i in t) {
      final j = i * 3;
      if (isPuzzleRgb(px[j], px[j + 1], px[j + 2])) {
        v.add(j);
        r += px[j];
        g += px[j + 1];
        b += px[j + 2];
      }
    }
    valid.add(v);
    means.add(v.isEmpty
        ? const Rgb(0, 0, 0)
        : Rgb(r / v.length, g / v.length, b / v.length));
  }

  var gains = const <double>[1, 1, 1];
  if (whiteBalance) {
    final usable = [
      for (var i = 0; i < 36; i++)
        if (valid[i].length >= 6) means[i]
    ];
    if (usable.length >= 4) {
      cls.classifyAll(usable);
      gains = cls.lastGains;
    }
  }
  final lut = cls.lut(gains);

  final colors = List<int>.filled(36, -1);
  final conf = List<double>.filled(36, 0);
  final counts = List<int>.filled(36, 0);
  for (var i = 0; i < 36; i++) {
    final v = valid[i];
    counts[i] = v.length;
    if (v.isEmpty) continue;
    final votes = [0, 0, 0, 0];
    for (final j in v) {
      votes[lut.classify(px[j], px[j + 1], px[j + 2])]++;
    }
    var best = 0;
    for (var c = 1; c < 4; c++) {
      if (votes[c] > votes[best]) best = c;
    }
    final share = votes[best] / v.length;
    conf[i] = share;
    final enough = v.length >= 6 && v.length >= tris[i].length * minValidFraction;
    if (enough && share >= minShare) colors[i] = best;
  }
  return SideReading(colors, conf, counts, gains);
}
