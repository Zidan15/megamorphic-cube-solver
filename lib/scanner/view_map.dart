/// Where each sticker of the 216-triangle model can be read in a photo
/// taken straight at one diamond (along one cube axis). Pure Dart.
///
/// Seen this way the Mastermorphix outline is roughly a square whose
/// corners are the 4 tips, but the picture inside is NOT a uniform 3x3
/// grid: the cut planes sit at ±0.5 while the tips reach ±k (k ≈ 2.25), the
/// near edge forms a ridge along one diagonal, near the two far tips you
/// look past the front layer onto deeper pieces, and once scrambled the
/// pieces stick out or sink in (shape mod).
///
/// So the map is LEARNED from the app's pillowed mesh ([MorphixMesh]): many
/// random states are rasterised with a phone-like perspective, and a
/// canonical pixel is labelled with a sticker CLASS only when, in (nearly)
/// every state, the colour shown there equals that class's colour. Classes
/// group stickers that always show the same colour (the 4 triangles of a
/// wedge facelet, the same part of a corner seen on two sides, ...): there
/// are 60, and each is readable in at least one of the 6 views.
///
/// The learned labels are embedded in view_map_data.dart; regenerate with
/// `flutter test test/scanner/view_map_test.dart --dart-define=GEN_VIEW_MAP=true`.
///
/// Canonical frame: unit square, u to the right ([SideGeometry.netRight]),
/// v downward (-[SideGeometry.netUp]); its corners are where the 4 tips of
/// the SOLVED shape appear.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../engine/cubie.dart' show allRotations;
import '../engine/geometry.dart';
import '../engine/morphix_state.dart';
import '../engine/move.dart';
import '../visualizer/morphix_mesh.dart';
import 'homography.dart';
import 'view_map_data.dart';

/// Resolution of the canonical grid (pixels per side).
const int kViewGrid = 64;

/// Camera distance (cube units, cut planes at ±0.5) assumed for photos.
const double kViewCameraDistance = 14;

class ViewMap {
  ViewMap(this.side, this.labels, this.depths, this.fitLabels);

  final Side side;

  /// Sticker class (see [classes]) readable at canonical pixel
  /// `y * kViewGrid + x`, or -1.
  final Int16List labels;

  /// Typical depth (view z, toward the camera) of the surface at each
  /// labelled pixel.
  final Float32List depths;

  /// Like [labels] but not eroded (reaches up to region borders): used to
  /// fit the camera pose, where borders are what pin the position down.
  final Int16List fitLabels;

  static final Map<Side, ViewMap> _cache = {};

  /// The embedded (learned) map of [side].
  static ViewMap of(Side side) =>
      _cache.putIfAbsent(side, () => _decode(side, kViewMapData[side.index]));

  /// Replaces the embedded maps (used by the generator test).
  static void override(List<String> data) {
    _cache.clear();
    for (final side in Side.values) {
      _cache[side] = _decode(side, data[side.index]);
    }
  }

  static const double _depthScale = 40;

  static ViewMap _decode(Side side, String data) {
    const np = kViewGrid * kViewGrid;
    final l = Int16List(np)..fillRange(0, np, -1);
    final d = Float32List(np);
    final f = Int16List(np)..fillRange(0, np, -1);
    if (data.isNotEmpty) {
      final bytes = base64Decode(data);
      for (var i = 0; i < np; i++) {
        l[i] = bytes[i] == 255 ? -1 : bytes[i];
        d[i] = (bytes[np + i] - 128) / _depthScale;
        f[i] = bytes[2 * np + i] == 255 ? -1 : bytes[2 * np + i];
      }
    }
    return ViewMap(side, l, d, f);
  }

  /// Labelled points in VIEW coordinates (x right, y up, z toward the
  /// camera; cube units), assuming the camera of [kViewCameraDistance]
  /// looking straight at the side: (class, x, y, z) per point.
  late final List<(int, double, double, double)> points = _points(labels);

  /// [points] for [fitLabels].
  late final List<(int, double, double, double)> fitPoints =
      _points(fitLabels);

  List<(int, double, double, double)> _points(Int16List ls) {
    final inv = ViewRasteriser().canonical(side).inverse()!;
    const n = kViewGrid;
    return [
      for (var i = 0; i < ls.length; i++)
        if (ls[i] >= 0)
          () {
            final p = inv.apply((i % n + 0.5) / n, (i ~/ n + 0.5) / n);
            final z = depths[i].toDouble();
            final k = (kViewCameraDistance - z) / kViewCameraDistance;
            return (ls[i], p.x * k, -p.y * k, z);
          }()
    ];
  }

  /// Pixel indices showing the side's own diamond.
  late final List<int> centrePixels = [
    for (var i = 0; i < labels.length; i++)
      if (labels[i] >= 0 && slotOfClass(labels[i]) == side.normal) i
  ];

  /// Cube slot (position) of a class.
  static Vec3 slotOfClass(int c) {
    final st = classes[c].first;
    return StickerIndex.sideOf(st).cellPosition(StickerIndex.cellOf(st));
  }

  /// Canonical pixel that pixel [i] of a photo shows when the photo is
  /// turned by [quarter] quarter turns.
  static int rotateIndex(int i, int quarter) {
    const n = kViewGrid;
    var x = i % n, y = i ~/ n;
    for (var q = 0; q < (quarter & 3); q++) {
      final nx = n - 1 - y, ny = x;
      x = nx;
      y = ny;
    }
    return y * n + x;
  }

  // ---------------------------------------------------------------- classes

  /// Sticker classes: index = class id, value = sticker indices that always
  /// show the same colour.
  static List<List<int>> get classes {
    _ensureClasses();
    return _classes;
  }

  /// Class id of every sticker index.
  static List<int> get classOfSticker {
    _ensureClasses();
    return _classOfSticker;
  }

  static final List<List<int>> _classes = [];
  static final List<int> _classOfSticker =
      List.filled(StickerIndex.total, -1);

  static void _ensureClasses() {
    if (_classes.isNotEmpty) return;
    final bySig = <(int, String), int>{};
    for (var s = 0; s < MorphixState.homes.length; s++) {
      final p = MorphixState.homes[s];
      final rots = p.nonZero == 1
          ? [for (final m in allRotations) if (m.apply(p) == p) m]
          : allRotations;
      for (final side in Side.values) {
        if (p.dot(side.normal) != 1) continue;
        final cell = List.generate(9, (c) => c)
            .firstWhere((c) => side.cellPosition(c) == p);
        for (var t = 0; t < 4; t++) {
          final q = StickerIndex.samplePoint(side, cell, t);
          final b = StringBuffer();
          for (final m in rots) {
            final h = m.transpose.applyD(q[0], q[1], q[2]);
            b.write(colorAtHomePoint(h[0], h[1], h[2]));
          }
          final id = bySig.putIfAbsent((s, b.toString()), () {
            _classes.add([]);
            return _classes.length - 1;
          });
          final idx = StickerIndex.of(side, cell, t);
          _classes[id].add(idx);
          _classOfSticker[idx] = id;
        }
      }
    }
  }

  // ---------------------------------------------------------------- learning

  /// Learns the 6 maps from [states] random states (see library docs).
  /// Returns one base64 string per side (Side.values order).
  static List<String> learn({
    int states = 400,
    int seed = 7,
    double minAgree = 0.985,
    int erode = 1,
    double maxTilt = 0,
  }) {
    _ensureClasses();
    final rng = math.Random(seed);
    const n = kViewGrid, np = n * n;
    final nc = _classes.length;
    final agree = [for (var s = 0; s < 6; s++) Int32List(np * nc)];
    final zSum = [for (var s = 0; s < 6; s++) Float64List(np)];
    final zN = [for (var s = 0; s < 6; s++) Int32List(np)];
    final depth = Float64List(np);
    final home = Int32List(np);
    final seen = [for (var s = 0; s < 6; s++) Int32List(np)];
    final stamp = Int32List(np);
    var stampV = 0;
    final r = ViewRasteriser();
    for (var k = 0; k < states; k++) {
      var st = MorphixState.solved();
      if (k > 0) {
        for (var m = 0; m < 30; m++) {
          st = st.apply(Move.all[rng.nextInt(Move.all.length)]);
        }
      }
      final stickers = st.stickers;
      final classColour = [for (final c in _classes) stickers[c.first]];
      for (final side in Side.values) {
        final col = r.render(st, side,
            yaw: (rng.nextDouble() * 2 - 1) * maxTilt,
            pitch: (rng.nextDouble() * 2 - 1) * maxTilt,
            depthOut: depth,
            homeOut: home);
        final a = agree[side.index];
        stampV++;
        for (var t = 0; t < np; t++) {
          final c = col[t];
          final i = home[t];
          if (c < 0 || i < 0 || stamp[i] == stampV) continue;
          stamp[i] = stampV;
          seen[side.index][i]++;
          zSum[side.index][i] += depth[t];
          zN[side.index][i]++;
          final base = i * nc;
          for (var j = 0; j < nc; j++) {
            if (classColour[j] == c) a[base + j]++;
          }
        }
      }
    }
    final out = <String>[];
    for (final side in Side.values) {
      final a = agree[side.index];
      var raw = Int16List(np)..fillRange(0, np, -1);
      for (var i = 0; i < np; i++) {
        var best = -1, bestV = 0;
        for (var j = 0; j < nc; j++) {
          final v = a[i * nc + j];
          if (v > bestV) {
            bestV = v;
            best = j;
          }
        }
        final sn = seen[side.index][i];
        if (sn >= states * 0.85 && bestV >= sn * minAgree &&
            bestV >= states * (minAgree - 0.15)) {
          raw[i] = best;
        }
      }
      final unEroded = raw;
      for (var e = 0; e < erode; e++) {
        raw = _erode(raw);
      }
      final bytes = Uint8List(3 * np);
      for (var i = 0; i < np; i++) {
        bytes[i] = raw[i] < 0 ? 255 : raw[i];
        bytes[2 * np + i] = unEroded[i] < 0 ? 255 : unEroded[i];
        final z = zN[side.index][i] == 0
            ? 0.0
            : zSum[side.index][i] / zN[side.index][i];
        bytes[np + i] = (z * _depthScale + 128).round().clamp(0, 255);
      }
      out.add(base64Encode(bytes));
    }
    return out;
  }

  /// Keeps pixels whose 8 neighbours carry the same label.
  static Int16List _erode(Int16List raw) {
    const n = kViewGrid;
    final out = Int16List(n * n)..fillRange(0, n * n, -1);
    for (var y = 1; y < n - 1; y++) {
      for (var x = 1; x < n - 1; x++) {
        final i = y * n + x;
        final l = raw[i];
        if (l < 0) continue;
        var ok = true;
        for (var dy = -1; dy <= 1 && ok; dy++) {
          for (var dx = -1; dx <= 1; dx++) {
            if (raw[i + dy * n + dx] != l) {
              ok = false;
              break;
            }
          }
        }
        if (ok) out[i] = l;
      }
    }
    return out;
  }
}

/// Rasterises a state seen straight at a side's diamond into the canonical
/// grid: per pixel the MODEL colour of the visible coloured surface, -1 for
/// background or internal (cut) plastic.
class ViewRasteriser {
  ViewRasteriser() : mesh = MorphixMesh.standard;
  final MorphixMesh mesh;

  /// Solved, pillowed tip distance along each axis (the pillow displaces
  /// radially toward a sphere, see MorphixMesh).
  double get _tipCoord {
    final k = mesh.k;
    final tipR = k * math.sqrt(3);
    final c = k / math.sqrt(3);
    final sphere = c + 0.8 * (tipR - c);
    final a = mesh.bulge / (sphere - c);
    return k * (tipR + a * (sphere - tipR)) / tipR;
  }

  /// Maps the projected solved tips (as a detector would find them) to the
  /// unit square.
  Homography _canon(Side side, List<double> cam) {
    final kk = _tipCoord;
    P2 at(int x, int y) {
      for (final t in tipCorners) {
        final v = _view(side, t.x.toDouble(), t.y.toDouble(), t.z.toDouble());
        if (v[0].round() == x && v[1].round() == y) {
          return _project(_tilt(cam, [v[0] * kk, v[1] * kk, v[2] * kk]));
        }
      }
      throw StateError('no tip');
    }

    return Homography.fromPoints(
        [at(-1, 1), at(1, 1), at(1, -1), at(-1, -1)],
        const [P2(0, 0), P2(1, 0), P2(1, 1), P2(0, 1)])!;
  }

  /// Camera tilt: rx(pitch) * ry(yaw), as in MorphixPainter.
  static List<double> _camera(double yaw, double pitch) {
    final cy = math.cos(yaw), sy = math.sin(yaw);
    final cp = math.cos(pitch), sp = math.sin(pitch);
    return [cy, 0, sy, sp * sy, cp, -sp * cy, -cp * sy, sp, cp * cy];
  }

  static List<double> _tilt(List<double> m, List<double> v) => [
        m[0] * v[0] + m[1] * v[1] + m[2] * v[2],
        m[3] * v[0] + m[4] * v[1] + m[5] * v[2],
        m[6] * v[0] + m[7] * v[1] + m[8] * v[2],
      ];

  static List<double> _view(Side s, double x, double y, double z) {
    final r = s.netRight, u = s.netUp, n = s.normal;
    return [
      r.x * x + r.y * y + r.z * z,
      u.x * x + u.y * y + u.z * z,
      n.x * x + n.y * y + n.z * z,
    ];
  }

  static P2 _project(List<double> v) {
    final f = kViewCameraDistance / (kViewCameraDistance - v[2]);
    return P2(v[0] * f, -v[1] * f);
  }

  /// Canonical frame of an untilted photo of [side].
  Homography canonical(Side side) => _canon(side, _camera(0, 0));

  Int8List render(MorphixState st, Side side,
      {double yaw = 0,
      double pitch = 0,
      Float64List? depthOut,
      Int32List? homeOut}) {
    const n = kViewGrid;
    final cam = _camera(yaw, pitch);
    final h = _canon(side, cam);
    final h0 = canonical(side);
    final home = Int32List(n * n)..fillRange(0, n * n, -1);
    final depth = Float64List(n * n)..fillRange(0, n * n, -1e9);
    final col = Int8List(n * n)..fillRange(0, n * n, -1);
    for (final p in st.pieces) {
      final pm = mesh.pieces[p.id];
      final s = pm.surface;
      final pos = s.positions;
      final vc = s.vertexCount;
      final sx = Float64List(vc), sy = Float64List(vc), sz = Float64List(vc);
      final hx = Float64List(vc), hy = Float64List(vc), hz = Float64List(vc);
      final m = p.rot.m;
      for (var v = 0; v < vc; v++) {
        final x = pos[v * 3], y = pos[v * 3 + 1], z = pos[v * 3 + 2];
        final v0 = _view(
            side,
            m[0] * x + m[1] * y + m[2] * z,
            m[3] * x + m[4] * y + m[5] * z,
            m[6] * x + m[7] * y + m[8] * z);
        final vv = _tilt(cam, v0);
        final q = h.applyP(_project(vv));
        sx[v] = q.x * n;
        sy[v] = q.y * n;
        sz[v] = vv[2];
        final q0 = h0.applyP(_project(v0));
        hx[v] = q0.x * n;
        hy[v] = q0.y * n;
        hz[v] = v0[2];
      }
      for (final patch in s.patches) {
        final c = patch.isColored ? patch.color : -1;
        for (var t = patch.triStart; t < patch.triEnd; t++) {
          _raster(sx, sy, sz, s.triangles[t * 3], s.triangles[t * 3 + 1],
              s.triangles[t * 3 + 2], depth, col, c, hx, hy, hz, home,
              depthOut);
        }
      }
    }
    if (homeOut != null) homeOut.setAll(0, home);
    return col;
  }

  static void _raster(Float64List sx, Float64List sy, Float64List sz, int a,
      int b,
      int c,
      Float64List depth,
      Int8List col,
      int colour,
      Float64List hx,
      Float64List hy,
      Float64List hz,
      Int32List home,
      Float64List? depthOut) {
    const n = kViewGrid;
    final ax = sx[a], ay = sy[a], bx = sx[b], by = sy[b], cx = sx[c], cy = sy[c];
    final area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
    if (area.abs() < 1e-12) return;
    final x0 = math.max(0, math.min(ax, math.min(bx, cx)).floor());
    final x1 = math.min(n - 1, math.max(ax, math.max(bx, cx)).ceil());
    final y0 = math.max(0, math.min(ay, math.min(by, cy)).floor());
    final y1 = math.min(n - 1, math.max(ay, math.max(by, cy)).ceil());
    for (var y = y0; y <= y1; y++) {
      final py = y + 0.5;
      for (var x = x0; x <= x1; x++) {
        final qx = x + 0.5;
        final w0 = ((bx - qx) * (cy - py) - (by - py) * (cx - qx)) / area;
        final w1 = ((cx - qx) * (ay - py) - (cy - py) * (ax - qx)) / area;
        final w2 = 1 - w0 - w1;
        if (w0 < 0 || w1 < 0 || w2 < 0) continue;
        final i = y * n + x;
        final z = w0 * sz[a] + w1 * sz[b] + w2 * sz[c];
        if (z <= depth[i]) continue;
        depth[i] = z;
        col[i] = colour;
        final ux = (w0 * hx[a] + w1 * hx[b] + w2 * hx[c]).floor();
        final uy = (w0 * hy[a] + w1 * hy[b] + w2 * hy[c]).floor();
        home[i] = ux < 0 || uy < 0 || ux >= n || uy >= n ? -1 : uy * n + ux;
        if (depthOut != null) {
          depthOut[i] = w0 * hz[a] + w1 * hz[b] + w2 * hz[c];
        }
      }
    }
  }
}
