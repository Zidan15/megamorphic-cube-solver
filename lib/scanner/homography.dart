/// Planar projective geometry for the document-scanner style capture.
library;

import 'dart:math' as math;

typedef P2 = math.Point<double>;

/// 3x3 projective transform (row-major, normalised so m[8] == 1).
class Homography {
  final List<double> m;
  const Homography(this.m);

  /// The transform mapping the 4 [src] points onto the 4 [dst] points, or
  /// null when the points are degenerate (3 collinear).
  static Homography? fromPoints(List<P2> src, List<P2> dst) {
    assert(src.length == 4 && dst.length == 4);
    // Unknowns h0..h7 (h8 = 1):
    //   u = (h0 x + h1 y + h2) / (h6 x + h7 y + 1)
    //   v = (h3 x + h4 y + h5) / (h6 x + h7 y + 1)
    final a = List.generate(8, (_) => List<double>.filled(9, 0));
    for (var i = 0; i < 4; i++) {
      final x = src[i].x, y = src[i].y, u = dst[i].x, v = dst[i].y;
      a[2 * i]
        ..[0] = x
        ..[1] = y
        ..[2] = 1
        ..[6] = -u * x
        ..[7] = -u * y
        ..[8] = u;
      a[2 * i + 1]
        ..[3] = x
        ..[4] = y
        ..[5] = 1
        ..[6] = -v * x
        ..[7] = -v * y
        ..[8] = v;
    }
    final h = _solve(a);
    if (h == null) return null;
    return Homography([...h, 1]);
  }

  /// Gaussian elimination with partial pivoting on an n x (n+1) system.
  static List<double>? _solve(List<List<double>> a) {
    final n = a.length;
    for (var c = 0; c < n; c++) {
      var p = c;
      for (var r = c + 1; r < n; r++) {
        if (a[r][c].abs() > a[p][c].abs()) p = r;
      }
      if (a[p][c].abs() < 1e-12) return null;
      final t = a[p];
      a[p] = a[c];
      a[c] = t;
      for (var r = 0; r < n; r++) {
        if (r == c) continue;
        final f = a[r][c] / a[c][c];
        if (f == 0) continue;
        for (var k = c; k <= n; k++) {
          a[r][k] -= f * a[c][k];
        }
      }
    }
    return [for (var i = 0; i < n; i++) a[i][n] / a[i][i]];
  }

  P2 apply(double x, double y) {
    final w = m[6] * x + m[7] * y + m[8];
    return P2((m[0] * x + m[1] * y + m[2]) / w,
        (m[3] * x + m[4] * y + m[5]) / w);
  }

  P2 applyP(P2 p) => apply(p.x, p.y);

  Homography? inverse() {
    final a = m[0], b = m[1], c = m[2], d = m[3], e = m[4], f = m[5];
    final g = m[6], h = m[7], i = m[8];
    final det = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g);
    if (det.abs() < 1e-15) return null;
    final inv = [
      (e * i - f * h), -(b * i - c * h), (b * f - c * e), //
      -(d * i - f * g), (a * i - c * g), -(a * f - c * d), //
      (d * h - e * g), -(a * h - b * g), (a * e - b * d),
    ];
    final s = inv[8].abs() > 1e-15 ? inv[8] : det;
    return Homography([for (final v in inv) v / s]);
  }
}

/// A quadrilateral in image pixel coordinates, corners ordered
/// top-left, top-right, bottom-right, bottom-left of the scanned side as it
/// should be read (TL = top-left cell of the side in the net view).
class Quad {
  final List<P2> corners;
  Quad(List<P2> corners) : corners = List.unmodifiable(corners) {
    assert(corners.length == 4);
  }

  /// Axis-aligned square centred at ([cx], [cy]).
  factory Quad.square(double cx, double cy, double half) => Quad([
        P2(cx - half, cy - half),
        P2(cx + half, cy - half),
        P2(cx + half, cy + half),
        P2(cx - half, cy + half),
      ]);

  P2 operator [](int i) => corners[i];

  Quad scaled(double sx, double sy) =>
      Quad([for (final p in corners) P2(p.x * sx, p.y * sy)]);

  Quad withCorner(int i, P2 p) => Quad([...corners]..[i] = p);

  /// The same outline read with the image rotated a quarter turn: the
  /// previous bottom-left corner becomes the top-left one.
  Quad rotated() => Quad([corners[3], corners[0], corners[1], corners[2]]);

  P2 get centroid {
    var x = 0.0, y = 0.0;
    for (final p in corners) {
      x += p.x;
      y += p.y;
    }
    return P2(x / 4, y / 4);
  }

  /// Signed shoelace area (positive when clockwise on screen, y down).
  double get signedArea {
    var s = 0.0;
    for (var i = 0; i < 4; i++) {
      final a = corners[i], b = corners[(i + 1) % 4];
      s += a.x * b.y - b.x * a.y;
    }
    return s / 2;
  }

  double get area => signedArea.abs();

  /// True when the quad is convex and not self-intersecting.
  bool get isConvex {
    var sign = 0;
    for (var i = 0; i < 4; i++) {
      final a = corners[i], b = corners[(i + 1) % 4], c = corners[(i + 2) % 4];
      final cr = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x);
      if (cr.abs() < 1e-9) return false;
      final s = cr > 0 ? 1 : -1;
      if (sign == 0) {
        sign = s;
      } else if (s != sign) {
        return false;
      }
    }
    return true;
  }

  /// Maps the unit square (u right, v down) onto this quad.
  Homography? get fromUnitSquare => Homography.fromPoints(
      const [P2(0, 0), P2(1, 0), P2(1, 1), P2(0, 1)], corners);

  /// Orders 4 arbitrary corner points as TL, TR, BR, BL: clockwise on screen
  /// starting at the left end of the most upward-facing edge.
  static Quad ordered(List<P2> pts) {
    assert(pts.length == 4);
    final cx = pts.fold<double>(0, (s, p) => s + p.x) / 4;
    final cy = pts.fold<double>(0, (s, p) => s + p.y) / 4;
    final sorted = [...pts]..sort((a, b) => math
        .atan2(a.y - cy, a.x - cx)
        .compareTo(math.atan2(b.y - cy, b.x - cx)));
    var best = 0;
    var bestY = double.infinity;
    for (var i = 0; i < 4; i++) {
      final my = (sorted[i].y + sorted[(i + 1) % 4].y) / 2;
      if (my < bestY) {
        bestY = my;
        best = i;
      }
    }
    return Quad([for (var i = 0; i < 4; i++) sorted[(best + i) % 4]]);
  }

  /// Largest corner displacement relative to [other], as a fraction of this
  /// quad's diagonal.
  double relativeDistance(Quad other) {
    final d = math.sqrt(area * 2);
    if (d <= 0) return double.infinity;
    var mx = 0.0;
    for (var i = 0; i < 4; i++) {
      mx = math.max(mx, corners[i].distanceTo(other.corners[i]));
    }
    return mx / d;
  }

  @override
  String toString() => 'Quad(${corners.map((p) => '(${p.x.toStringAsFixed(1)},'
      '${p.y.toStringAsFixed(1)})').join(' ')})';
}
