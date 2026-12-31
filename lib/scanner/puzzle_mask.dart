/// Which pixels of a photo are puzzle plastic, adapted to the photo itself
/// (pure Dart).
///
/// Fixed colour limits only work on a dark or grey table in good light. Here
///  * the brightness limits follow how bright the photo is, and
///  * a coloured background (blanket, wood, carpet) is learned from the
///    edge of the photo, where the puzzle is not, and removed as far as it
///    reaches in from there.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'color_classifier.dart';
import 'scan_image.dart';

/// [isPuzzleRgb] with the brightness limits of one photo.
class PuzzleLimits {
  const PuzzleLimits(this.level);

  /// 1 in normal light, less in a dark photo.
  final double level;

  static const PuzzleLimits normal = PuzzleLimits(1);

  /// Measures the bright end of [img].
  factory PuzzleLimits.of(ScanImage img) {
    final px = img.rgb;
    final hist = Int32List(256);
    final step = math.max(1, (img.width * img.height) ~/ 20000) * 3;
    var n = 0;
    for (var i = 0; i + 2 < px.length; i += step) {
      hist[math.max(px[i], math.max(px[i + 1], px[i + 2]))]++;
      n++;
    }
    var left = (n * 0.04).round();
    var v = 255;
    while (v > 0 && left > hist[v]) {
      left -= hist[v--];
    }
    return PuzzleLimits((v / 245).clamp(0.3, 1.0));
  }

  bool accepts(int r, int g, int b) {
    if (level >= 1) return isPuzzleRgb(r, g, b);
    final k = 1 / level;
    return isPuzzleRgb(math.min(255, (r * k).round()),
        math.min(255, (g * k).round()), math.min(255, (b * k).round()));
  }
}

/// Colour without brightness, in [_bins] x [_bins] steps.
const int _bins = 40;

int _chroma(int r, int g, int b) {
  final s = r + g + b + 1;
  return (r * _bins ~/ s) * _bins + g * _bins ~/ s;
}

/// Binary mask (1 = puzzle plastic) of [img].
Uint8List puzzleMask(ScanImage img) {
  final w = img.width, h = img.height;
  final px = img.rgb;
  final limits = PuzzleLimits.of(img);
  final mask = Uint8List(w * h);
  for (var i = 0, j = 0; i < mask.length; i++, j += 3) {
    if (limits.accepts(px[j], px[j + 1], px[j + 2])) mask[i] = 1;
  }
  _removeBackground(mask, px, w, h);
  return mask;
}

void _removeBackground(Uint8List mask, Uint8List px, int w, int h) {
  // Colours along the edge of the photo that pass for puzzle colours.
  final edge = math.max(2, (math.min(w, h) * 0.03).round());
  final counts = Int32List(_bins * _bins);
  var total = 0, coloured = 0;
  for (var y = 0; y < h; y++) {
    final inner = y >= edge && y < h - edge;
    for (var x = 0; x < w; x++) {
      if (inner && x == edge) x = math.max(edge, w - edge);
      total++;
      final i = y * w + x;
      if (mask[i] == 0) continue;
      coloured++;
      counts[_chroma(px[i * 3], px[i * 3 + 1], px[i * 3 + 2])]++;
    }
  }
  if (coloured < total * 0.04) return;
  // Common edge colours and their direct neighbours.
  final background = Uint8List(_bins * _bins);
  final enough = math.max(2, total * 0.004);
  for (var a = 0; a < _bins; a++) {
    for (var b = 0; b < _bins; b++) {
      if (counts[a * _bins + b] < enough) continue;
      for (var da = -1; da <= 1; da++) {
        for (var db = -1; db <= 1; db++) {
          final p = a + da, q = b + db;
          if (p < 0 || q < 0 || p >= _bins || q >= _bins) continue;
          background[p * _bins + q] = 1;
        }
      }
    }
  }
  // Spread in from the edge; pixels that are no puzzle colour do not stop it.
  final seen = Uint8List(w * h);
  final stack = Int32List(w * h);
  var sp = 0;
  void visit(int i) {
    if (seen[i] != 0) return;
    if (mask[i] != 0 &&
        background[_chroma(px[i * 3], px[i * 3 + 1], px[i * 3 + 2])] == 0) {
      return;
    }
    seen[i] = 1;
    stack[sp++] = i;
  }

  for (var x = 0; x < w; x++) {
    visit(x);
    visit((h - 1) * w + x);
  }
  for (var y = 0; y < h; y++) {
    visit(y * w);
    visit(y * w + w - 1);
  }
  while (sp > 0) {
    final i = stack[--sp];
    mask[i] = 0;
    final x = i % w;
    if (x > 0) visit(i - 1);
    if (x < w - 1) visit(i + 1);
    if (i >= w) visit(i - w);
    if (i < w * (h - 1)) visit(i + w);
  }
}
