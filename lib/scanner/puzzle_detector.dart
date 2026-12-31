/// Document-scanner style detection of the puzzle outline (pure Dart).
///
/// 1. Mask of saturated puzzle colours ([puzzleMask]): rejects the
///    background, walls, skin and glare.
/// 2. Morphological opening (removes thin saturated clutter such as a red
///    cable) then closing (bridges the dark seams between pieces).
/// 3. Largest 4-connected blob, its convex hull (fills glare holes).
/// 4. Maximum-area quadrilateral inscribed in the hull = the side outline.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'homography.dart';
import 'puzzle_mask.dart';
import 'scan_image.dart';

class PuzzleDetection {
  /// Detected outline in the coordinates of the image passed to
  /// [detectPuzzle], corners ordered TL, TR, BR, BL.
  final Quad quad;

  /// Convex hull of the blob (same coordinates).
  final List<P2> hull;

  /// Blob area / image area.
  final double areaFraction;

  /// Blob area / hull area (1 = perfectly convex blob).
  final double solidity;

  /// Quad area / hull area: close to 1 when the outline is a (slightly
  /// pillowed) quadrilateral, i.e. the puzzle is seen along a cube axis.
  final double squareness;

  const PuzzleDetection({
    required this.quad,
    required this.hull,
    required this.areaFraction,
    required this.solidity,
    required this.squareness,
  });

  /// Good enough for auto-capture.
  bool get looksLikeSide =>
      areaFraction >= 0.06 && solidity >= 0.6 && squareness >= 0.72 &&
      _aspectOk;

  bool get _aspectOk {
    final q = quad.corners;
    final w = (q[0].distanceTo(q[1]) + q[3].distanceTo(q[2])) / 2;
    final h = (q[0].distanceTo(q[3]) + q[1].distanceTo(q[2])) / 2;
    if (w <= 0 || h <= 0) return false;
    final r = w / h;
    return r > 0.55 && r < 1.8;
  }

  PuzzleDetection scaled(double sx, double sy) => PuzzleDetection(
        quad: quad.scaled(sx, sy),
        hull: [for (final p in hull) P2(p.x * sx, p.y * sy)],
        areaFraction: areaFraction,
        solidity: solidity,
        squareness: squareness,
      );
}

/// How strongly the puzzle-coloured pixels in [img] touch the photo borders
/// (used to catch cropped or zoomed-in shots even after morphological erosion).
({double borderShare, int sidesTouching}) maskBorderTouch(ScanImage img) {
  final mask = puzzleMask(img);
  final w = img.width, h = img.height;
  var top = 0, bot = 0, left = 0, right = 0, total = 0;
  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      if (mask[row + x] == 0) continue;
      total++;
      if (y < 3) top++;
      if (y >= h - 3) bot++;
      if (x < 3) left++;
      if (x >= w - 3) right++;
    }
  }
  var sides = 0;
  if (top > w * 0.08 * 3) sides++;
  if (bot > w * 0.08 * 3) sides++;
  if (left > h * 0.08 * 3) sides++;
  if (right > h * 0.08 * 3) sides++;
  return (
    borderShare: total == 0 ? 0.0 : (top + bot + left + right) / total,
    sidesTouching: sides,
  );
}

/// Detects the puzzle in [img]. Works on a copy downscaled to [workSize]
/// (longer side); the result is in [img]'s coordinates. Null when no
/// plausible blob is found.
PuzzleDetection? detectPuzzle(ScanImage img, {int workSize = 160}) {
  final small = img.downscaled(workSize);
  final det = _detect(small);
  if (det == null) return null;
  if (identical(small, img)) return det;
  return det.scaled(img.width / small.width, img.height / small.height);
}

PuzzleDetection? _detect(ScanImage img) {
  final w = img.width, h = img.height;
  var mask = puzzleMask(img);
  // Opening (3x3): drops 1-2 px wide structures.
  mask = _dilate(_erode(mask, w, h, 1), w, h, 1);
  // Closing: bridges seams/shadow lines between pieces.
  final r = math.max(2, (math.max(w, h) / 64).round());
  mask = _erode(_dilate(mask, w, h, r), w, h, r);

  final (labels, l0, a0) = _largestComponent(mask, w, h);
  var bestLabel = l0, bestArea = a0;
  if (bestLabel == 0 || bestArea < w * h * 0.01 || bestArea < 30) return null;

  // Blob-scaled opening: cuts off attached appendages (a cable or another
  // saturated object touching the puzzle) narrower than ~12% of its size.
  final r2 = (math.sqrt(bestArea) * 0.06).round();
  if (r2 >= 2) {
    final blob = Uint8List(w * h);
    for (var i = 0; i < blob.length; i++) {
      if (labels[i] == bestLabel) blob[i] = 1;
    }
    final opened = _dilate(_erode(blob, w, h, r2), w, h, r2);
    final (l2, b2, a2) = _largestComponent(opened, w, h);
    if (b2 != 0 && a2 >= bestArea * 0.5) {
      // Keep the original blob pixels near the opened core: restores the
      // corners the opening rounded off, but not the cut appendages.
      final core = Uint8List(w * h);
      for (var i = 0; i < core.length; i++) {
        if (l2[i] == b2) core[i] = 1;
      }
      final near = _dilate(core, w, h, r2 + 1);
      var area = 0;
      for (var i = 0; i < blob.length; i++) {
        if (blob[i] != 0 && near[i] != 0) {
          labels[i] = 1;
          area++;
        } else {
          labels[i] = 0;
        }
      }
      bestLabel = 1;
      bestArea = area;
    }
  }

  // Hull of the blob from its per-row extents (pixel-corner coordinates).
  final pts = <P2>[];
  for (var y = 0; y < h; y++) {
    var lo = -1, hi = -1;
    final row = y * w;
    for (var x = 0; x < w; x++) {
      if (labels[row + x] == bestLabel) {
        if (lo < 0) lo = x;
        hi = x;
      }
    }
    if (lo < 0) continue;
    pts
      ..add(P2(lo.toDouble(), y.toDouble()))
      ..add(P2(hi + 1.0, y.toDouble()))
      ..add(P2(lo.toDouble(), y + 1.0))
      ..add(P2(hi + 1.0, y + 1.0));
  }
  final hull = convexHull(pts);
  if (hull.length < 4) return null;
  final hullArea = polygonArea(hull);
  if (hullArea <= 0) return null;
  final corners = maxAreaQuad(hull);
  final quad = Quad.ordered(corners);
  return PuzzleDetection(
    quad: quad,
    hull: hull,
    areaFraction: bestArea / (w * h),
    solidity: (bestArea / hullArea).clamp(0.0, 1.0).toDouble(),
    squareness: (quad.area / hullArea).clamp(0.0, 1.0).toDouble(),
  );
}

/// Labels the 4-connected components of [mask]; returns the label image,
/// the label of the largest component (0 if none) and its area.
(Int32List, int, int) _largestComponent(Uint8List mask, int w, int h) {
  final labels = Int32List(w * h);
  final stack = Int32List(w * h);
  var bestLabel = 0, bestArea = 0, next = 0;
  for (var i = 0; i < w * h; i++) {
    if (mask[i] == 0 || labels[i] != 0) continue;
    next++;
    var sp = 0, area = 0;
    stack[sp++] = i;
    labels[i] = next;
    while (sp > 0) {
      final p = stack[--sp];
      area++;
      final x = p % w, y = p ~/ w;
      if (x > 0 && mask[p - 1] != 0 && labels[p - 1] == 0) {
        labels[p - 1] = next;
        stack[sp++] = p - 1;
      }
      if (x < w - 1 && mask[p + 1] != 0 && labels[p + 1] == 0) {
        labels[p + 1] = next;
        stack[sp++] = p + 1;
      }
      if (y > 0 && mask[p - w] != 0 && labels[p - w] == 0) {
        labels[p - w] = next;
        stack[sp++] = p - w;
      }
      if (y < h - 1 && mask[p + w] != 0 && labels[p + w] == 0) {
        labels[p + w] = next;
        stack[sp++] = p + w;
      }
    }
    if (area > bestArea) {
      bestArea = area;
      bestLabel = next;
    }
  }
  return (labels, bestLabel, bestArea);
}

/// Binary dilation with a (2r+1)^2 square (separable running window).
Uint8List _dilate(Uint8List m, int w, int h, int r) {
  final tmp = Uint8List(w * h), out = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    final row = y * w;
    var count = 0;
    for (var x = 0; x < math.min(r, w); x++) {
      count += m[row + x];
    }
    for (var x = 0; x < w; x++) {
      if (x + r < w) count += m[row + x + r];
      if (x - r - 1 >= 0) count -= m[row + x - r - 1];
      tmp[row + x] = count > 0 ? 1 : 0;
    }
  }
  for (var x = 0; x < w; x++) {
    var count = 0;
    for (var y = 0; y < math.min(r, h); y++) {
      count += tmp[y * w + x];
    }
    for (var y = 0; y < h; y++) {
      if (y + r < h) count += tmp[(y + r) * w + x];
      if (y - r - 1 >= 0) count -= tmp[(y - r - 1) * w + x];
      out[y * w + x] = count > 0 ? 1 : 0;
    }
  }
  return out;
}

/// Binary erosion (complement of the dilated complement; outside = empty).
Uint8List _erode(Uint8List m, int w, int h, int r) {
  final inv = Uint8List(w * h);
  for (var i = 0; i < inv.length; i++) {
    inv[i] = 1 - m[i];
  }
  final d = _dilate(inv, w, h, r);
  final out = Uint8List(w * h);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      // Pixels within r of the border also erode (outside counts as empty).
      final border = x < r || y < r || x >= w - r || y >= h - r;
      out[i] = (d[i] == 0 && !border) ? 1 : 0;
    }
  }
  return out;
}

/// Convex hull (Andrew's monotone chain), clockwise on screen (y down).
List<P2> convexHull(List<P2> points) {
  final p = [...points]
    ..sort((a, b) => a.x != b.x ? a.x.compareTo(b.x) : a.y.compareTo(b.y));
  if (p.length < 3) return p;
  double cross(P2 o, P2 a, P2 b) =>
      (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);
  final lower = <P2>[], upper = <P2>[];
  for (final q in p) {
    while (lower.length >= 2 &&
        cross(lower[lower.length - 2], lower.last, q) <= 0) {
      lower.removeLast();
    }
    lower.add(q);
  }
  for (final q in p.reversed) {
    while (upper.length >= 2 &&
        cross(upper[upper.length - 2], upper.last, q) <= 0) {
      upper.removeLast();
    }
    upper.add(q);
  }
  lower.removeLast();
  upper.removeLast();
  return [...lower, ...upper];
}

double polygonArea(List<P2> poly) {
  var s = 0.0;
  for (var i = 0; i < poly.length; i++) {
    final a = poly[i], b = poly[(i + 1) % poly.length];
    s += a.x * b.y - b.x * a.y;
  }
  return s.abs() / 2;
}

double _tri(P2 a, P2 b, P2 c) =>
    ((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)).abs() / 2;

/// The 4 vertices of the convex polygon [hull] spanning the largest
/// quadrilateral (O(n^3) after subsampling to at most 64 vertices).
List<P2> maxAreaQuad(List<P2> hull) {
  var poly = hull;
  if (poly.length > 64) {
    final step = poly.length / 64;
    poly = [for (var i = 0; i < 64; i++) poly[(i * step).floor()]];
  }
  final n = poly.length;
  if (n <= 4) {
    return [for (var i = 0; i < 4; i++) poly[i % n]];
  }
  var best = -1.0;
  var res = [0, 1, 2, 3];
  for (var i = 0; i < n; i++) {
    for (var k = i + 2; k < n; k++) {
      // Best j strictly between i and k, best l strictly after k (wrapping
      // before i).
      var a1 = -1.0, j1 = -1;
      for (var j = i + 1; j < k; j++) {
        final a = _tri(poly[i], poly[j], poly[k]);
        if (a > a1) {
          a1 = a;
          j1 = j;
        }
      }
      var a2 = -1.0, l1 = -1;
      for (var l = k + 1; l < n + i; l++) {
        final a = _tri(poly[i], poly[k], poly[l % n]);
        if (a > a2) {
          a2 = a;
          l1 = l % n;
        }
      }
      if (j1 < 0 || l1 < 0) continue;
      if (a1 + a2 > best) {
        best = a1 + a2;
        res = [i, j1, k, l1];
      }
    }
  }
  return [for (final i in res) poly[i]];
}

/// Auto-capture helper: fills up (0..1) while the target matches and drains
/// while it does not, so a shaky hand or one bad frame only slows it down.
class HoldMeter {
  HoldMeter({this.hold = const Duration(milliseconds: 700)});

  /// Matching time needed to fill up.
  final Duration hold;

  double _value = 0;
  DateTime? _last;

  void reset() {
    _value = 0;
    _last = null;
  }

  double update(bool matches, DateTime now) {
    final last = _last;
    _last = now;
    if (last == null) return _value;
    // A slow frame counts as at most 350 ms.
    final ms = now.difference(last).inMilliseconds.clamp(0, 350);
    _value = (_value + (matches ? 1 : -1) * ms / hold.inMilliseconds)
        .clamp(0.0, 1.0);
    return _value;
  }
}
