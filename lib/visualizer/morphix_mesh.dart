/// Home-frame 3D geometry of the 26 Mastermorphix pieces.
///
/// Every piece is a convex polytope: its 3x3x3 mechanism cell (outer cells
/// reach far outwards) intersected with the tetrahedron half-spaces
/// `faceNormals[i] · p <= k`. Polygons lying on tetrahedron plane i carry
/// colour i; polygons on the cube cuts are internal (colour -1).
///
/// For rendering, every polygon is tessellated into small triangles and
/// pushed through a smooth "pillow" displacement field that depends only on
/// the HOME position, so each whole tetrahedron face forms one cushion that
/// bulges outward (zero at the tetra edges/tips) and the bulge moves rigidly
/// with the pieces. See [PieceSurface].
///
/// The geometry is built once (see [MorphixMesh.standard]); renderers only
/// transform it per frame by each piece's rotation.
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../engine/geometry.dart';
import '../engine/morphix_state.dart';

/// Minimal double-precision 3D vector.
class Vec3d {
  final double x, y, z;
  const Vec3d(this.x, this.y, this.z);

  static const zero = Vec3d(0, 0, 0);

  factory Vec3d.fromInt(Vec3 v) =>
      Vec3d(v.x.toDouble(), v.y.toDouble(), v.z.toDouble());

  Vec3d operator +(Vec3d o) => Vec3d(x + o.x, y + o.y, z + o.z);
  Vec3d operator -(Vec3d o) => Vec3d(x - o.x, y - o.y, z - o.z);
  Vec3d operator -() => Vec3d(-x, -y, -z);
  Vec3d operator *(double k) => Vec3d(x * k, y * k, z * k);
  double dot(Vec3d o) => x * o.x + y * o.y + z * o.z;
  Vec3d cross(Vec3d o) =>
      Vec3d(y * o.z - z * o.y, z * o.x - x * o.z, x * o.y - y * o.x);
  double get length => math.sqrt(x * x + y * y + z * z);
  Vec3d get normalized {
    final l = length;
    return l == 0 ? this : this * (1 / l);
  }

  @override
  String toString() =>
      '(${x.toStringAsFixed(3)},${y.toStringAsFixed(3)},${z.toStringAsFixed(3)})';
}

/// Colour index used for internal (cut) polygons.
const int plasticColor = -1;

/// One planar convex face of a piece, in the piece's HOME frame.
class MeshPolygon {
  /// Vertices, counter-clockwise when seen from outside (along [normal]).
  final List<Vec3d> vertices;

  /// Outward unit normal.
  final Vec3d normal;

  /// 0..3 = tetrahedron face colour (index into [faceNormals]); -1 = cut.
  final int color;

  const MeshPolygon(this.vertices, this.normal, this.color);

  bool get isColored => color >= 0;

  Vec3d get centroid {
    var s = Vec3d.zero;
    for (final v in vertices) {
      s = s + v;
    }
    return s * (1 / vertices.length);
  }

  double get area {
    var s = Vec3d.zero;
    for (var i = 0; i < vertices.length; i++) {
      s = s + vertices[i].cross(vertices[(i + 1) % vertices.length]);
    }
    return s.dot(normal).abs() / 2;
  }
}

/// Geometry of one piece (indexed like [MorphixState.homes]).
class PieceMesh {
  final int pieceId;
  final Vec3 home;

  /// Flat (undeformed) convex polygons.
  final List<MeshPolygon> polygons;

  /// Tessellated, pillowed render surface.
  final PieceSurface surface;
  const PieceMesh(this.pieceId, this.home, this.polygons, this.surface);

  Iterable<MeshPolygon> get colored => polygons.where((p) => p.isColored);
}

/// One tessellated polygon of a [PieceSurface].
class SurfacePatch {
  /// Model colour index 0..3. For internal (cut) patches this is the colour
  /// of the piece's nearest coloured face (stickerless plastic).
  final int color;

  /// True for patches on the outer tetrahedron surface.
  final bool isColored;

  /// Triangle range `[triStart, triEnd)` in [PieceSurface.triangles].
  final int triStart, triEnd;

  /// Closed outline (local vertex indices, CCW from outside).
  final Uint16List boundary;

  const SurfacePatch(
      this.color, this.isColored, this.triStart, this.triEnd, this.boundary);
}

/// Render geometry of one piece in its HOME frame: pillowed vertex
/// positions, smooth per-vertex normals and CCW triangles.
class PieceSurface {
  /// x,y,z per vertex.
  final Float64List positions;

  /// Unit normal (x,y,z) per vertex.
  final Float64List normals;

  /// Model colour (0..3) per vertex, +4 for internal (darkened) plastic.
  final Uint8List shades;

  /// 3 local vertex indices per triangle, CCW seen from outside.
  final Uint16List triangles;
  final List<SurfacePatch> patches;

  const PieceSurface(
      this.positions, this.normals, this.shades, this.triangles, this.patches);

  int get vertexCount => positions.length ~/ 3;
  int get triangleCount => triangles.length ~/ 3;
}

class MorphixMesh {
  /// Tetrahedron plane offset: face i is `faceNormals[i] · p = k`.
  /// The tetrahedron tips sit at distance k along each cube diagonal
  /// coordinate, e.g. tip (k, k, k).
  final double k;

  /// Half-width of the visual gap between neighbouring pieces.
  final double gap;

  /// Maximum outward bulge of a face cushion (at the face centre).
  final double bulge;

  final List<PieceMesh> pieces;

  const MorphixMesh._(this.k, this.gap, this.bulge, this.pieces);

  static const double defaultK = 2.25;
  static const double defaultGap = 0.012;
  static const double defaultBulge = 0.8;

  /// Sphere radius of the pillow blend, as a fraction between the inscribed
  /// (0) and tip (1) radius. Larger = edges bow out more, tips stay longer.
  static const double _sphereFactor = 0.8;

  /// Depth below the surface over which the pillow displacement fades out.
  static const double _falloff = 0.9;

  /// Maximum tessellated edge length.
  static const double _maxSeg = 0.5;

  /// Rings per coloured / shallow internal polygon.
  static const int _ringsColored = 3, _ringsCut = 1;

  int get triangleCount =>
      pieces.fold(0, (s, p) => s + p.surface.triangleCount);
  int get vertexCount => pieces.fold(0, (s, p) => s + p.surface.vertexCount);

  /// Shared, lazily built standard mesh.
  static final MorphixMesh standard = MorphixMesh.build();

  /// The same pieces as a plain 3x3 cube, for the guide.
  static final MorphixMesh cube = MorphixMesh._cube();

  /// Bounding radius of the solved shape (distance of a tip from the centre).
  double get radius => k * math.sqrt(3);

  factory MorphixMesh.build({
    double k = defaultK,
    double gap = defaultGap,
    double bulge = defaultBulge,
  }) {
    final bound = k + 1.0; // outer cells reach beyond every tetra tip
    final planes = [
      for (final n in faceNormals)
        (Vec3d.fromInt(n).normalized, k / math.sqrt(3)),
    ];
    final out = <PieceMesh>[];
    for (var id = 0; id < MorphixState.homes.length; id++) {
      final h = MorphixState.homes[id];
      (double, double) range(int c) => switch (c) {
            -1 => (-bound, -0.5 - gap),
            0 => (-0.5 + gap, 0.5 - gap),
            _ => (0.5 + gap, bound),
          };
      var polys = _box(range(h.x), range(h.y), range(h.z));
      for (var i = 0; i < 4; i++) {
        polys = _clip(polys, planes[i].$1, planes[i].$2, i);
      }
      final field = _Pillow(k, bulge);
      out.add(PieceMesh(id, h, List.unmodifiable(polys), _surface(polys, field)));
    }
    return MorphixMesh._(k, gap, bulge, List.unmodifiable(out));
  }

  factory MorphixMesh._cube() {
    (double, double) range(int c) => switch (c) {
          -1 => (-1.5, -0.5 - defaultGap),
          0 => (-0.5 + defaultGap, 0.5 - defaultGap),
          _ => (0.5 + defaultGap, 1.5),
        };
    // Every side of the cube has two of the colours, one on each side of a
    // diagonal.
    Iterable<MeshPolygon> painted(MeshPolygon p) sync* {
      if (p.centroid.dot(p.normal) < 1.4) {
        yield p;
        return;
      }
      for (var i = 0; i < 4; i++) {
        final mine = Vec3d.fromInt(faceNormals[i]);
        var part = [p];
        for (var j = 0; j < 4; j++) {
          if (j == i) continue;
          final away = Vec3d.fromInt(faceNormals[j]) - mine;
          part = [
            for (final q in _clip(part, away.normalized, 0, i))
              if ((q.normal - p.normal).length < 1e-6) q,
          ];
        }
        for (final q in part) {
          yield MeshPolygon(q.vertices, q.normal, i);
        }
      }
    }

    final flat = _Pillow(defaultK, 0);
    return MorphixMesh._(defaultK, defaultGap, 0, List.unmodifiable([
      for (final (id, h) in MorphixState.homes.indexed)
        () {
          final polys = [
            for (final p in _box(range(h.x), range(h.y), range(h.z)))
              ...painted(p),
          ];
          return PieceMesh(id, h, polys, _surface(polys, flat));
        }(),
    ]));
  }

  // ---------------------------------------------------------------------
  // Tessellation.

  static PieceSurface _surface(List<MeshPolygon> polys, _Pillow field) {
    final pos = <double>[];
    final shades = <int>[];
    final tris = <int>[];
    final patches = <SurfacePatch>[];
    final colored = polys.where((p) => p.isColored).toList();

    for (final poly in polys) {
      final vs = poly.vertices;
      // Internal plastic takes the colour of the nearest coloured face.
      var color = poly.color;
      if (!poly.isColored) {
        final c = poly.centroid;
        var best = double.negativeInfinity;
        for (final cp in colored) {
          final v = Vec3d.fromInt(faceNormals[cp.color]).dot(c);
          if (v > best) {
            best = v;
            color = cp.color;
          }
        }
      }
      final shallow = poly.isColored || vs.any((v) => field.depth(v) < _falloff);
      // Boundary samples (edge subdivision depends only on the edge itself).
      final boundary = <Vec3d>[];
      for (var i = 0; i < vs.length; i++) {
        final a = vs[i], b = vs[(i + 1) % vs.length];
        final inZone = math.min(field.depth(a), field.depth(b)) < _falloff;
        final n = inZone ? math.max(1, ((b - a).length / _maxSeg).ceil()) : 1;
        for (var s = 0; s < n; s++) {
          boundary.add(a + (b - a) * (s / n));
        }
      }
      final rings = poly.isColored ? _ringsColored : (shallow ? _ringsCut : 1);
      final centre = poly.centroid;
      final base = pos.length ~/ 3;
      final nb = boundary.length;
      void add(Vec3d p) {
        final d = field.displaced(p);
        pos
          ..add(d.x)
          ..add(d.y)
          ..add(d.z);
        shades.add(poly.isColored ? color : color + 4);
      }

      add(centre);
      for (var r = 1; r <= rings; r++) {
        for (final b in boundary) {
          add(centre + (b - centre) * (r / rings));
        }
      }
      int at(int r, int k) => base + 1 + (r - 1) * nb + (k % nb);
      final t0 = tris.length ~/ 3;
      for (var k = 0; k < nb; k++) {
        tris.addAll([base, at(1, k), at(1, k + 1)]);
        for (var r = 1; r < rings; r++) {
          tris.addAll([at(r, k), at(r + 1, k), at(r + 1, k + 1)]);
          tris.addAll([at(r, k), at(r + 1, k + 1), at(r, k + 1)]);
        }
      }
      patches.add(SurfacePatch(
        color,
        poly.isColored,
        t0,
        tris.length ~/ 3,
        Uint16List.fromList([for (var k = 0; k < nb; k++) at(rings, k)]),
      ));
    }

    // Smooth normals: area-weighted average within each patch (patches do
    // not share vertices, so creases between polygons stay sharp).
    final nv = pos.length ~/ 3;
    final nrm = Float64List(nv * 3);
    for (var t = 0; t < tris.length; t += 3) {
      final a = tris[t] * 3, b = tris[t + 1] * 3, c = tris[t + 2] * 3;
      final ux = pos[b] - pos[a], uy = pos[b + 1] - pos[a + 1];
      final uz = pos[b + 2] - pos[a + 2];
      final vx = pos[c] - pos[a], vy = pos[c + 1] - pos[a + 1];
      final vz = pos[c + 2] - pos[a + 2];
      final nx = uy * vz - uz * vy, ny = uz * vx - ux * vz;
      final nz = ux * vy - uy * vx;
      for (final i in [a, b, c]) {
        nrm[i] += nx;
        nrm[i + 1] += ny;
        nrm[i + 2] += nz;
      }
    }
    for (var i = 0; i < nrm.length; i += 3) {
      final l = math.sqrt(
          nrm[i] * nrm[i] + nrm[i + 1] * nrm[i + 1] + nrm[i + 2] * nrm[i + 2]);
      if (l > 0) {
        nrm[i] /= l;
        nrm[i + 1] /= l;
        nrm[i + 2] /= l;
      }
    }
    return PieceSurface(
      Float64List.fromList(pos),
      nrm,
      Uint8List.fromList(shades),
      Uint16List.fromList(tris),
      List.unmodifiable(patches),
    );
  }

  // ---------------------------------------------------------------------
  // Convex clipping helpers.

  static const double _eps = 1e-9;

  static List<MeshPolygon> _box(
      (double, double) xr, (double, double) yr, (double, double) zr) {
    final xs = [xr.$1, xr.$2], ys = [yr.$1, yr.$2], zs = [zr.$1, zr.$2];
    Vec3d c(int i, int j, int l) => Vec3d(xs[i], ys[j], zs[l]);
    final faces = <(List<Vec3d>, Vec3d)>[
      ([c(1, 0, 0), c(1, 1, 0), c(1, 1, 1), c(1, 0, 1)], const Vec3d(1, 0, 0)),
      ([c(0, 0, 0), c(0, 0, 1), c(0, 1, 1), c(0, 1, 0)], const Vec3d(-1, 0, 0)),
      ([c(0, 1, 0), c(0, 1, 1), c(1, 1, 1), c(1, 1, 0)], const Vec3d(0, 1, 0)),
      ([c(0, 0, 0), c(1, 0, 0), c(1, 0, 1), c(0, 0, 1)], const Vec3d(0, -1, 0)),
      ([c(0, 0, 1), c(1, 0, 1), c(1, 1, 1), c(0, 1, 1)], const Vec3d(0, 0, 1)),
      ([c(0, 0, 0), c(0, 1, 0), c(1, 1, 0), c(1, 0, 0)], const Vec3d(0, 0, -1)),
    ];
    return [
      for (final (vs, n) in faces) MeshPolygon(_orient(vs, n), n, plasticColor)
    ];
  }

  /// Ensures CCW order around [n].
  static List<Vec3d> _orient(List<Vec3d> vs, Vec3d n) {
    var s = Vec3d.zero;
    for (var i = 0; i < vs.length; i++) {
      s = s + vs[i].cross(vs[(i + 1) % vs.length]);
    }
    return s.dot(n) >= 0 ? vs : vs.reversed.toList();
  }

  /// Clips the convex polytope [polys] by the half-space `n·p <= d` and adds
  /// the cap polygon (tagged [tag]) on the plane.
  static List<MeshPolygon> _clip(
      List<MeshPolygon> polys, Vec3d n, double d, int tag) {
    final result = <MeshPolygon>[];
    final capPts = <Vec3d>[];
    var anyOutside = false;
    for (final poly in polys) {
      final vs = poly.vertices;
      final outPts = <Vec3d>[];
      for (var i = 0; i < vs.length; i++) {
        final a = vs[i], b = vs[(i + 1) % vs.length];
        final da = n.dot(a) - d, db = n.dot(b) - d;
        final aIn = da <= _eps, bIn = db <= _eps;
        if (!aIn) anyOutside = true;
        if (aIn) {
          outPts.add(a);
          if (da.abs() <= _eps) capPts.add(a);
        }
        if (aIn != bIn && (da.abs() > _eps && db.abs() > _eps)) {
          final t = da / (da - db);
          final p = a + (b - a) * t;
          outPts.add(p);
          capPts.add(p);
        }
      }
      final cleaned = _dedupe(outPts);
      if (cleaned.length >= 3) {
        final mp = MeshPolygon(cleaned, poly.normal, poly.color);
        if (mp.area > 1e-7) result.add(mp);
      }
    }
    if (anyOutside) {
      final pts = _dedupeAll(capPts);
      if (pts.length >= 3) {
        var c = Vec3d.zero;
        for (final p in pts) {
          c = c + p;
        }
        c = c * (1 / pts.length);
        final helper =
            n.x.abs() < 0.9 ? const Vec3d(1, 0, 0) : const Vec3d(0, 1, 0);
        final u = n.cross(helper).normalized;
        final v = n.cross(u); // u x v = n
        double ang(Vec3d p) => math.atan2((p - c).dot(v), (p - c).dot(u));
        pts.sort((a, b) => ang(a).compareTo(ang(b)));
        final cap = MeshPolygon(pts, n, tag);
        if (cap.area > 1e-7) result.add(cap);
      }
    }
    return result;
  }

  static List<Vec3d> _dedupe(List<Vec3d> pts) {
    final out = <Vec3d>[];
    for (final p in pts) {
      if (out.isEmpty || (out.last - p).length > 1e-7) out.add(p);
    }
    while (out.length > 1 && (out.first - out.last).length <= 1e-7) {
      out.removeLast();
    }
    return out;
  }

  static List<Vec3d> _dedupeAll(List<Vec3d> pts) {
    final out = <Vec3d>[];
    for (final p in pts) {
      if (out.every((q) => (q - p).length > 1e-7)) out.add(p);
    }
    return out;
  }
}

/// Pillow displacement field in the HOME frame.
///
/// A smooth radial blend of the tetrahedron toward a sphere of radius S:
/// `p -> p * rho(|p|) / |p|`, `rho(r) = r + a * (S - r) * m(r)`, where m
/// ramps smoothly from 0 at the centre to 1 at the inscribed radius. Face
/// centres (r = inscribed radius) bulge outward the most, the edges bow out a
/// little and the tips are pulled in slightly (blunter), giving the rounded,
/// cushioned look of the real pillowed Mastermorphix. rho is strictly
/// increasing, so the map never folds and neighbouring pieces stay
/// seamlessly aligned; it depends only on the HOME position.
class _Pillow {
  _Pillow(this.k, this.bulge)
      : _n = [for (final n in faceNormals) Vec3d.fromInt(n).normalized],
        _c = k / math.sqrt(3),
        _r = k * math.sqrt(3);

  final double k, bulge;
  final List<Vec3d> _n;

  /// Inscribed (face-centre) and circumscribed (tip) radius.
  final double _c, _r;

  /// Distance below the nearest tetra plane (>= 0 inside).
  double depth(Vec3d p) {
    var d = double.infinity;
    for (final n in _n) {
      d = math.min(d, _c - n.dot(p));
    }
    return math.max(0, d);
  }

  static double _smooth(double t) {
    final u = t.clamp(0.0, 1.0);
    return u * u * (3 - 2 * u);
  }

  /// Blend amount toward the sphere (from [bulge] = face-centre lift).
  double get _a => bulge / (_sphere - _c);
  double get _sphere => _c + MorphixMesh._sphereFactor * (_r - _c);

  double _rho(double r) => r + _a * (_sphere - r) * _smooth(r / _c);

  Vec3d displaced(Vec3d p) {
    final r = p.length;
    if (r < 1e-9) return p;
    return p * (_rho(r) / r);
  }
}
