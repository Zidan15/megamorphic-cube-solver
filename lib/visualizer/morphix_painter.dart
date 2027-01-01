/// CustomPainter-based 3D renderer for the Mastermorphix, plus the
/// interactive [MorphixView] widget (trackball drag, pinch to zoom, tap to
/// pick a piece).
///
/// Look: stickerless, pillowed plastic. Each piece's tessellated surface
/// (see [PieceSurface]) is drawn with one Gouraud-shaded `drawVertices` call
/// (Lambert + glossy Blinn-Phong highlight, per vertex), then its polygon
/// outlines are stroked as thin dark seams.
///
/// Depth order: pieces live in a 3x3x3 grid of plane-separated cells, so
/// the grid distance from the camera's cell gives a back-to-front order, except
/// near edge-on views of a cell plane, where the pillowed pieces bulge across
/// it: there the pair is ordered by an on-screen depth probe (see
/// [MorphixPainter._pieceOrder]). Within a piece triangles are back-face
/// culled and depth sorted; seams are stroked only along front-facing
/// outline segments, cut faces before the coloured shell.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/scheduler.dart';
import 'package:flutter/material.dart';

import '../engine/geometry.dart';
import '../engine/morphix_state.dart';
import '../engine/move.dart';
import '../engine/move_language.dart';
import '../ui/puzzle_palette.dart';
import '../ui/settings.dart';
import 'morphix_camera.dart';
import 'morphix_mesh.dart';

export 'morphix_camera.dart';

/// Default display colours for the 4 model colours (layout A). The renderer
/// itself uses [modelColour], which follows the user's [currentScheme].
const List<Color> morphixFaceColors = physicalColours;

/// Seam colour between pieces.
const Color morphixSeamColor = Color(0xFF15161B);

/// Glow colour of [MorphixView.highlightSlots].
const Color morphixHighlightColor = Color(0xFFFFB300);

/// Screen region of one piece from the last paint (for hit testing).
class MorphixPieceRegion {
  /// Current slot (cubie position) of the piece.
  final Vec3 slot;

  /// Convex screen-space outline of the piece.
  final List<Offset> outline;
  const MorphixPieceRegion(this.slot, this.outline);

  bool contains(Offset p) {
    final n = outline.length;
    if (n < 3) return false;
    // Convex, counter-clockwise (screen, y down) hull.
    for (var i = 0; i < n; i++) {
      final a = outline[i], b = outline[(i + 1) % n];
      final cross =
          (b.dx - a.dx) * (p.dy - a.dy) - (b.dy - a.dy) * (p.dx - a.dx);
      if (cross < 0) return false;
    }
    return true;
  }

  Offset get centroid {
    var x = 0.0, y = 0.0;
    for (final o in outline) {
      x += o.dx;
      y += o.dy;
    }
    return Offset(x / outline.length, y / outline.length);
  }
}

/// Collects the piece outlines of the last paint, back to front.
class MorphixPicker {
  List<MorphixPieceRegion> _regions = const [];

  /// Regions in paint order (last = front-most).
  List<MorphixPieceRegion> get regions => _regions;

  /// Slot of the front-most piece drawn under [p], or null.
  Vec3? slotAt(Offset p) {
    for (var i = _regions.length - 1; i >= 0; i--) {
      if (_regions[i].contains(p)) return _regions[i].slot;
    }
    return null;
  }
}

/// Rotation angle (radians, about the side's outward normal) of [m].
/// Clockwise (looking at the side) is negative.
double moveAngle(Turn m) => switch (m.turns) {
  1 => -math.pi / 2,
  2 => -math.pi,
  _ => math.pi / 2,
};

/// Row-major 3x3 double matrix helpers.
typedef _M = List<double>;

_M _mul(_M a, _M b) => [
  for (var i = 0; i < 3; i++)
    for (var j = 0; j < 3; j++)
      a[i * 3] * b[j] + a[i * 3 + 1] * b[3 + j] + a[i * 3 + 2] * b[6 + j],
];

Vec3d _ap(_M m, Vec3d v) => Vec3d(
  m[0] * v.x + m[1] * v.y + m[2] * v.z,
  m[3] * v.x + m[4] * v.y + m[5] * v.z,
  m[6] * v.x + m[7] * v.y + m[8] * v.z,
);

/// Transposed application (inverse for rotations).
Vec3d _apT(_M m, Vec3d v) => Vec3d(
  m[0] * v.x + m[3] * v.y + m[6] * v.z,
  m[1] * v.x + m[4] * v.y + m[7] * v.z,
  m[2] * v.x + m[5] * v.y + m[8] * v.z,
);

_M _axisAngle(Vec3d a, double t) {
  final c = math.cos(t), s = math.sin(t), k = 1 - c;
  return [
    c + a.x * a.x * k, a.x * a.y * k - a.z * s, a.x * a.z * k + a.y * s, //
    a.y * a.x * k + a.z * s, c + a.y * a.y * k, a.y * a.z * k - a.x * s, //
    a.z * a.x * k - a.y * s, a.z * a.y * k + a.x * s, c + a.z * a.z * k, //
  ];
}

const _M _identity = [1, 0, 0, 0, 1, 0, 0, 0, 1];

/// Convex hull (monotone chain), counter-clockwise in y-down screen space.
List<Offset> _hull(List<Offset> pts) {
  if (pts.length < 3) return pts;
  final p = [
    ...pts,
  ]..sort((a, b) => a.dx != b.dx ? a.dx.compareTo(b.dx) : a.dy.compareTo(b.dy));
  double cross(Offset o, Offset a, Offset b) =>
      (a.dx - o.dx) * (b.dy - o.dy) - (a.dy - o.dy) * (b.dx - o.dx);
  final lower = <Offset>[], upper = <Offset>[];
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

class MorphixPainter extends CustomPainter {
  MorphixPainter({
    required this.state,
    required this.camera,
    this.activeMove,
    this.progress = 0,
    this.showArrow = true,
    this.arrowColor = const Color(0xFFFFFFFF),
    this.highlightSlots,
    this.fadedSlots,
    this.pullOut = 0,
    this.selectedSlot,
    this.pulse,
    this.picker,
    MorphixMesh? mesh,
  }) : mesh = mesh ?? MorphixMesh.standard,
       super(repaint: Listenable.merge([camera, currentScheme, colourLetters, ?pulse]));

  final MorphixState state;
  final MorphixCamera camera;

  /// Move being animated / indicated. Pieces in its layer are rotated by
  /// `ease(progress) * angle`; an arrow shows its direction.
  final Turn? activeMove;
  final double progress;
  final bool showArrow;
  final Color arrowColor;

  /// Slots drawn with a glowing amber outline.
  final Set<Vec3>? highlightSlots;

  /// Slots drawn dark, for pieces that don't matter right now.
  final Set<Vec3>? fadedSlots;

  /// How far the highlighted pieces are pulled out of the puzzle.
  final double pullOut;

  /// Slot drawn lifted, brightened and with a white outline.
  final Vec3? selectedSlot;

  /// 0..1 glow intensity of the highlight outline (animated by the view).
  final Animation<double>? pulse;

  /// Receives the piece outlines of every paint (for hit testing).
  final MorphixPicker? picker;
  final MorphixMesh mesh;

  static const double _lift = 0.22;

  /// Pieces each outline segment is split into when checking what hides it,
  /// and how far (object units) the surface must be in front to count.
  static const int _seamParts = 4;
  static const double _seamHidden = 0.02;

  // Lighting (view space): key light from upper left/front, soft fill.
  static final Vec3d _light = const Vec3d(-0.45, 0.75, 0.85).normalized;
  static final Vec3d _fill = const Vec3d(0.7, -0.35, 0.6).normalized;
  // The specular terms stay small: a strong white highlight washes the
  // sticker colours out to nearly white. Capped below 0.25, every colour
  // keeps its hue.
  static const double _ambient = 0.52,
      _diffuse = 0.55,
      _fillK = 0.2,
      _specK = 0.2,
      _sheenK = 0.02;

  // Scratch buffers reused across frames.
  static Float64List _vs = Float64List(0); // view-space xyz
  static Float32List _xy = Float32List(0); // projected xy
  static Int32List _col = Int32List(0);
  static Float64List _depth = Float64List(0);
  static Uint8List _vVis = Uint8List(0); // vertex on a front triangle
  static Uint8List _tVis = Uint8List(0); // triangle faces the camera

  @override
  void paint(Canvas canvas, Size size) {
    final _M view = camera.viewMatrix;
    // Camera position in object coordinates: V^T (0,0,D).
    final camObj = Vec3d(view[6], view[7], view[8]) * camera.distance;

    final extent = mesh.k * 1.95 + 0.6;
    final scale = math.min(size.width, size.height) / 2 / extent * camera.zoom;
    final center = Offset(size.width / 2, size.height / 2);

    Offset project(Vec3d q) {
      final f = camera.distance / (camera.distance - q.z);
      return center + Offset(q.x * f * scale, -q.y * f * scale);
    }

    // --- Active layer animation.
    final move = activeMove;
    _M anim = _identity;
    if (move != null) {
      final axis = Vec3d.fromInt(move.side.normal);
      final t = Curves.easeInOut.transform(progress.clamp(0.0, 1.0));
      anim = _axisAngle(axis, moveAngle(move) * t);
    }
    bool inLayer(Piece p) => move != null && move.takes(p.position);

    // Camera position in each piece group's frame (the turning slab rotates
    // rigidly, so its grid cells are fixed in the rotated frame).
    final camInAnim = _apT(anim, camObj);

    // Base colours (linear 0..1 rgb) per shade index: 0..3 face, 4..7 cut.
    final base = List<double>.filled(24, 0);
    for (var i = 0; i < 4; i++) {
      final c = modelColour(i);
      for (var j = 0; j < 2; j++) {
        final k = j == 0 ? 1.0 : 0.75;
        base[(i + 4 * j) * 3] = c.r * k;
        base[(i + 4 * j) * 3 + 1] = c.g * k;
        base[(i + 4 * j) * 3 + 2] = c.b * k;
      }
    }

    // Counted over the pieces shown, not the mesh: while a scan is being
    // corrected the same (bigger) piece can sit in two places.
    var nvAll = 0, ntAll = 0;
    for (final p in state.pieces) {
      final surface = mesh.pieces[p.id].surface;
      nvAll += surface.vertexCount;
      ntAll += surface.triangleCount;
    }
    if (_vs.length < nvAll * 3) {
      _vs = Float64List(nvAll * 3);
      _xy = Float32List(nvAll * 2);
      _col = Int32List(nvAll);
      _vVis = Uint8List(nvAll);
    }
    if (_depth.length < ntAll) {
      _depth = Float64List(ntAll);
      _tVis = Uint8List(ntAll);
    }
    _vVis.fillRange(0, nvAll, 0);

    // --- Pass 1: transform, light and cull every piece.
    final pieces = state.pieces.toList();
    final n = pieces.length;
    final vStart = List<int>.filled(n + 1, 0);
    final tStart = List<int>.filled(n + 1, 0);
    final visTris = List<List<int>>.filled(n, const []);
    final outlines = List<List<Offset>>.filled(n, const []);
    final bbox = Float64List(n * 4);
    final depth = List<double>.filled(n, 0);
    for (var pi = 0, vBase = 0, tBase = 0; pi < n; pi++) {
      final piece = pieces[pi];
      final rot = piece.rot.m.map((e) => e.toDouble()).toList();
      final world = inLayer(piece) ? _mul(anim, rot) : rot;
      final m = _mul(view, world);
      final slot = piece.position;
      final selected = slot == selectedSlot;
      // Lift the selected piece outward (view space offset).
      var tx = 0.0, ty = 0.0, tz = 0.0;
      final lift = selected
          ? _lift
          : pullOut > 0 && (highlightSlots?.contains(slot) ?? false)
              ? pullOut
              : 0.0;
      if (lift > 0) {
        final dir = Vec3d.fromInt(slot).normalized;
        final w = _ap(view, dir) * lift;
        tx = w.x;
        ty = w.y;
        tz = w.z;
      }

      final surf = mesh.pieces[piece.id].surface;
      final nv = surf.vertexCount;
      vStart[pi] = vBase;
      tStart[pi] = tBase;
      final ps = surf.positions, ns = surf.normals, shades = surf.shades;
      final bright = selected ? 1.12 : 1.0;
      final faded = fadedSlots?.contains(slot) ?? false;
      for (var v = 0, i = 0; v < nv; v++, i += 3) {
        final x = ps[i], y = ps[i + 1], z = ps[i + 2];
        final qx = m[0] * x + m[1] * y + m[2] * z + tx;
        final qy = m[3] * x + m[4] * y + m[5] * z + ty;
        final qz = m[6] * x + m[7] * y + m[8] * z + tz;
        final g = vBase + v;
        _vs[g * 3] = qx;
        _vs[g * 3 + 1] = qy;
        _vs[g * 3 + 2] = qz;
        final f = camera.distance / (camera.distance - qz);
        _xy[g * 2] = center.dx + qx * f * scale;
        _xy[g * 2 + 1] = center.dy - qy * f * scale;

        // Lighting.
        final a = ns[i], b = ns[i + 1], c = ns[i + 2];
        final nx = m[0] * a + m[1] * b + m[2] * c;
        final ny = m[3] * a + m[4] * b + m[5] * c;
        final nz = m[6] * a + m[7] * b + m[8] * c;
        final ndl = nx * _light.x + ny * _light.y + nz * _light.z;
        final ndf = nx * _fill.x + ny * _fill.y + nz * _fill.z;
        final lum =
            (_ambient +
                _diffuse * math.max(0.0, ndl) +
                _fillK * math.max(0.0, ndf)) *
            bright;
        // Blinn-Phong with the true per-vertex view vector.
        var vx = -qx, vy = -qy, vz = camera.distance - qz;
        final vl = math.sqrt(vx * vx + vy * vy + vz * vz);
        vx /= vl;
        vy /= vl;
        vz /= vl;
        var hx = _light.x + vx, hy = _light.y + vy, hz = _light.z + vz;
        final hl = math.sqrt(hx * hx + hy * hy + hz * hz);
        hx /= hl;
        hy /= hl;
        hz /= hl;
        final ndh = math.max(0.0, nx * hx + ny * hy + nz * hz);
        final n2 = ndh * ndh, n4 = n2 * n2, n8 = n4 * n4; // gloss: ndh^42
        final cut = shades[v] >= 4;
        final spec =
            (cut ? 0.35 : 1.0) *
            (_specK * n8 * n8 * n8 * n8 * n8 * n2 + _sheenK * n4 * n2);
        final s = shades[v] * 3;
        int ch(double c, double dark) {
          final lit = c * lum + spec;
          return ((faded ? lit * 0.33 + dark : lit) * 255).round().clamp(0, 255);
        }

        _col[g] =
            (0xFF000000 |
                    (ch(base[s], 0.07) << 16) |
                    (ch(base[s + 1], 0.08) << 8) |
                    ch(base[s + 2], 0.115))
                .toSigned(32);
      }

      // Back-face cull + depth sort triangles (within the piece).
      final tri = surf.triangles;
      final nt = surf.triangleCount;
      final visible = <int>[];
      var patchIdx = 0;
      for (var t = 0; t < nt; t++) {
        while (t >= surf.patches[patchIdx].triEnd) {
          patchIdx++;
        }
        final a = (vBase + tri[t * 3]) * 3,
            b = (vBase + tri[t * 3 + 1]) * 3,
            c = (vBase + tri[t * 3 + 2]) * 3;
        final ux = _vs[b] - _vs[a], uy = _vs[b + 1] - _vs[a + 1];
        final uz = _vs[b + 2] - _vs[a + 2];
        final wx = _vs[c] - _vs[a], wy = _vs[c + 1] - _vs[a + 1];
        final wz = _vs[c + 2] - _vs[a + 2];
        final nx = uy * wz - uz * wy, ny = uz * wx - ux * wz;
        final nz = ux * wy - uy * wx;
        final facing = nx * -_vs[a] +
            ny * -_vs[a + 1] +
            nz * (camera.distance - _vs[a + 2]);
        final g = tBase + t;
        if (facing <= 0) {
          _tVis[g] = 0;
          continue;
        }
        _tVis[g] = surf.patches[patchIdx].isColored ? 2 : 1;
        _depth[g] = _vs[a + 2] + _vs[b + 2] + _vs[c + 2];
        visible.add(g);
        _vVis[a ~/ 3] = _vVis[b ~/ 3] = _vVis[c ~/ 3] = 1;
      }
      visible.sort((p, q) => _depth[p].compareTo(_depth[q]));
      visTris[pi] = visible;

      // Outline (silhouette hull) for picking, highlighting and ordering.
      final outline = _hull([
        for (var v = vBase; v < vBase + nv; v++)
          Offset(_xy[v * 2], _xy[v * 2 + 1]),
      ]);
      outlines[pi] = outline;
      var x0 = double.infinity, y0 = double.infinity;
      var x1 = -double.infinity, y1 = -double.infinity;
      for (final o in outline) {
        x0 = math.min(x0, o.dx);
        y0 = math.min(y0, o.dy);
        x1 = math.max(x1, o.dx);
        y1 = math.max(y1, o.dy);
      }
      bbox[pi * 4] = x0;
      bbox[pi * 4 + 1] = y0;
      bbox[pi * 4 + 2] = x1;
      bbox[pi * 4 + 3] = y1;
      var zs = 0.0;
      for (var v = vBase; v < vBase + nv; v++) {
        zs += _vs[v * 3 + 2];
      }
      depth[pi] = zs / nv;
      vBase += nv;
      tBase += nt;
      vStart[pi + 1] = vBase;
      tStart[pi + 1] = tBase;
    }

    // --- Pass 2: piece order.
    final surfTris = [
      for (final p in pieces) mesh.pieces[p.id].surface.triangles,
    ];
    final order = _pieceOrder(
      pieces: pieces,
      layer: [
        for (final p in pieces)
          move == null ? 0 : p.position.dot(move.side.normal),
      ],
      slab: [for (final p in pieces) inLayer(p)],
      layerCam: move == null ? 0 : Vec3d.fromInt(move.side.normal).dot(camObj),
      cam: [for (final p in pieces) inLayer(p) ? camInAnim : camObj],
      outlines: outlines,
      bbox: bbox,
      vStart: vStart,
      visTris: visTris,
      surfTris: surfTris,
      tStart: tStart,
      depth: depth,
    );

    // --- Pass 3: paint back to front.
    final seam = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round
      ..strokeWidth = math.max(1.0, scale * 0.022)
      ..color = morphixSeamColor.withValues(alpha: 0.85)
      ..isAntiAlias = true;
    final vertexPaint = Paint();
    final regions = <MorphixPieceRegion>[];
    final glow = (pulse?.value ?? 1.0).clamp(0.0, 1.0);
    List<Offset>? selectedOutline;

    for (final pi in order) {
      final piece = pieces[pi];
      final slot = piece.position;
      final surf = mesh.pieces[piece.id].surface;
      final vBase = vStart[pi], tBase = tStart[pi];
      final tri = surf.triangles;
      final visible = visTris[pi];
      // Most a corner of a visible triangle lies in front of its middle.
      var reach = 0.0;
      for (final g in visible) {
        final t = (g - tBase) * 3;
        final z = math.max(_vs[(vBase + tri[t]) * 3 + 2],
            math.max(_vs[(vBase + tri[t + 1]) * 3 + 2],
                _vs[(vBase + tri[t + 2]) * 3 + 2]));
        reach = math.max(reach, z * 3 - _depth[g]);
      }
      // Whether the piece itself covers a point at depth [z]. Goes from its
      // nearest triangle back and stops where none can be in front any more.
      bool hides(double x, double y, double z) {
        for (var i = visible.length - 1; i >= 0; i--) {
          final g = visible[i];
          if (_depth[g] + reach <= z * 3) return false;
          final at = _depthIn(x, y, g, tri, vBase, tBase);
          if (at != null && at > z) return true;
        }
        return false;
      }

      // Cut faces (slightly concave once pillowed) first, then the convex
      // coloured shell over them, each followed by its own seams: so no
      // seam of a cut face can show through the piece's coloured faces.
      for (final colored in const [false, true]) {
        final want = colored ? 2 : 1;
        var count = 0;
        for (final g in visible) {
          if (_tVis[g] == want) count++;
        }
        if (count == 0) continue;
        final idx = Uint16List(count * 3);
        var i = 0;
        for (final g in visible) {
          if (_tVis[g] != want) continue;
          final t = (g - tBase) * 3;
          idx[i++] = tri[t];
          idx[i++] = tri[t + 1];
          idx[i++] = tri[t + 2];
        }
        final vertices = ui.Vertices.raw(
          VertexMode.triangles,
          Float32List.sublistView(_xy, vBase * 2, vStart[pi + 1] * 2),
          colors: Int32List.sublistView(_col, vBase, vStart[pi + 1]),
          indices: idx,
        );
        canvas.drawVertices(vertices, BlendMode.dst, vertexPaint);
        vertices.dispose();

        // Seams: only outline segments whose own (outermost ring) triangle
        // faces the camera, so hidden edges of partly visible patches are
        // never stroked over the front.
        final seams = Path();
        for (final patch in surf.patches) {
          if (patch.isColored != colored) continue;
          final bnd = patch.boundary;
          final nb = bnd.length;
          // Triangles come in groups of `per` per outline segment k (fan,
          // then two per ring); the one on segment k is the group's
          // second-to-last (or the fan triangle for single-ring patches).
          final per = (patch.triEnd - patch.triStart) ~/ nb;
          final off = per == 1 ? 0 : per - 2;
          var open = false;
          for (var k = 0; k < nb; k++) {
            if (_tVis[tBase + patch.triStart + k * per + off] == 0) {
              open = false;
              continue;
            }
            final a = vBase + bnd[k], b = vBase + bnd[(k + 1) % nb];
            final ax = _xy[a * 2], ay = _xy[a * 2 + 1];
            final bx = _xy[b * 2], by = _xy[b * 2 + 1];
            final az = _vs[a * 3 + 2], bz = _vs[b * 3 + 2];
            // The cushioned faces bulge, so near the rim a piece can hide its
            // own edge. Stroke only the parts that are really in sight.
            bool covered(double t) => hides(ax + (bx - ax) * t,
                ay + (by - ay) * t, az + (bz - az) * t + _seamHidden);
            final first = covered(0.5 / _seamParts);
            final last = covered(1 - 0.5 / _seamParts);
            for (var part = 0; part < _seamParts; part++) {
              final t0 = part / _seamParts, t1 = (part + 1) / _seamParts;
              // Between two ends in sight (or two hidden) the rest is too.
              final gone = part == _seamParts - 1
                  ? last
                  : part == 0 || first == last
                      ? first
                      : covered((t0 + t1) / 2);
              if (gone) {
                open = false;
                continue;
              }
              if (!open) seams.moveTo(ax + (bx - ax) * t0, ay + (by - ay) * t0);
              seams.lineTo(ax + (bx - ax) * t1, ay + (by - ay) * t1);
              open = true;
            }
          }
        }
        canvas.drawPath(seams, seam);
        if (colored &&
            colourLetters.value &&
            !(fadedSlots?.contains(slot) ?? false)) {
          _drawLetters(canvas, surf, vBase, tBase);
        }
      }

      // Rounded faces end in the middle of a face when they curve out of
      // sight. Where the piece itself ends there, the dark outline goes on.
      final ends = Path();
      for (final (a, b) in _rim(surf, vBase, tBase, 1, inFace: true)) {
        final ax = _xy[a * 2], ay = _xy[a * 2 + 1];
        final bx = _xy[b * 2], by = _xy[b * 2 + 1];
        final mx = (ax + bx) / 2, my = (ay + by) / 2;
        if (hides(mx, my,
            (_vs[a * 3 + 2] + _vs[b * 3 + 2]) / 2 + _seamHidden)) {
          continue;
        }
        final long = math.max(1e-6, Offset(bx - ax, by - ay).distance);
        final nx = (by - ay) / long * seam.strokeWidth * 0.5;
        final ny = (ax - bx) / long * seam.strokeWidth * 0.5;
        const behind = -double.maxFinite;
        if (hides(mx + nx, my + ny, behind) &&
            hides(mx - nx, my - ny, behind)) {
          continue;
        }
        ends
          ..moveTo(ax, ay)
          ..lineTo(bx, by);
      }
      canvas.drawPath(ends, seam);

      final outline = outlines[pi];
      regions.add(MorphixPieceRegion(slot, outline));
      if (highlightSlots?.contains(slot) ?? false) {
        _drawLit(canvas, surf, visible, vBase, tBase, scale, glow);
      }
      if (slot == selectedSlot) selectedOutline = outline;
    }
    picker?._regions = regions;

    // The selected piece's outline goes on top so it is never lost.
    if (selectedOutline != null) {
      final path = Path()..addPolygon(selectedOutline, true);
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = math.max(4.5, scale * 0.12)
          ..color = const Color(0xCC000000),
      );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = math.max(2.5, scale * 0.07)
          ..color = const Color(0xFFFFFFFF),
      );
    }

    if (move != null && showArrow) {
      _drawArrow(canvas, move, view, camObj, project, scale);
    }
  }

  /// The edges of each surface with the triangles on them: a, b, then the two
  /// triangles (-1 for none). Faces have their own copies of shared corners, so
  /// edges are matched by place.
  static final Expando<Int32List> _edges = Expando();

  static Int32List _edgesOf(PieceSurface surf) {
    final known = _edges[surf];
    if (known != null) return known;
    final ps = surf.positions, tri = surf.triangles;
    final spots = <(int, int, int), int>{};
    int spot(int v) => spots.putIfAbsent((
          (ps[v * 3] * 1e4).round(),
          (ps[v * 3 + 1] * 1e4).round(),
          (ps[v * 3 + 2] * 1e4).round(),
        ), () => spots.length);
    final found = <(int, int), List<int>>{};
    for (var t = 0; t < surf.triangleCount; t++) {
      for (var k = 0; k < 3; k++) {
        final a = tri[t * 3 + k], b = tri[t * 3 + (k + 1) % 3];
        final sa = spot(a), sb = spot(b);
        if (sa == sb) continue;
        final e = found.putIfAbsent(
            (math.min(sa, sb), math.max(sa, sb)), () => [a, b, -1, -1]);
        e[e[2] < 0 ? 2 : 3] = t;
      }
    }
    return _edges[surf] =
        Int32List.fromList([for (final e in found.values) ...e]);
  }

  /// The rim of the visible triangles of kind [least] and up: edges with such
  /// a triangle on one side only, as pairs of vertices.
  /// With [inFace] only where a single face curves out of sight.
  static Iterable<(int, int)> _rim(
      PieceSurface surf, int vBase, int tBase, int least,
      {bool inFace = false}) sync* {
    final e = _edgesOf(surf), tri = surf.triangles;
    // Both triangles use the same two vertices: no face border in between.
    bool shared(int i) {
      final t = e[i + 3] * 3;
      if (t < 0) return false;
      bool has(int v) => tri[t] == v || tri[t + 1] == v || tri[t + 2] == v;
      return has(e[i]) && has(e[i + 1]);
    }

    bool lit(int t) => t >= 0 && _tVis[tBase + t] >= least;
    for (var i = 0; i < e.length; i += 4) {
      if (lit(e[i + 2]) != lit(e[i + 3]) && (!inFace || shared(i))) {
        yield (vBase + e[i], vBase + e[i + 1]);
      }
    }
  }

  /// Outlines the coloured faces of a pointed-out piece. The line lies just
  /// inside their edge and is drawn right after the piece itself, so pieces in
  /// front cover exactly what they hide and neighbours never cut into it.
  void _drawLit(Canvas canvas, PieceSurface surf, List<int> visible,
      int vBase, int tBase, double scale, double glow) {
    final tri = surf.triangles;
    final area = Path();
    for (final g in visible) {
      if (_tVis[g] != 2) continue;
      final t = (g - tBase) * 3;
      area.addPolygon([
        for (var k = 0; k < 3; k++)
          Offset(_xy[(vBase + tri[t + k]) * 2], _xy[(vBase + tri[t + k]) * 2 + 1]),
      ], true);
    }
    final edge = Path();
    for (final (a, b) in _rim(surf, vBase, tBase, 2)) {
      edge.moveTo(_xy[a * 2], _xy[a * 2 + 1]);
      edge.lineTo(_xy[b * 2], _xy[b * 2 + 1]);
    }
    Paint line(double width, Color colour) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = width
      ..color = colour;

    canvas.drawPath(
      edge,
      line(math.max(5.5, scale * 0.18),
          morphixHighlightColor.withValues(alpha: 0.35 + 0.55 * glow))
        ..maskFilter =
            MaskFilter.blur(BlurStyle.normal, math.max(2.0, scale * 0.06)),
    );
    // Half of each line falls outside the clip, so the widths are doubled. The
    // dark line keeps the amber one easy to see on yellow.
    final width = math.max(3.0, scale * 0.075);
    canvas.save();
    canvas.clipPath(area);
    canvas.drawPath(
        edge, line(2 * width + math.max(2.4, scale * 0.05), const Color(0xD9000000)));
    canvas.drawPath(
        edge,
        line(2 * width,
            morphixHighlightColor.withValues(alpha: 0.75 + 0.25 * glow)));
    canvas.restore();
  }

  /// The first letter of its colour on every coloured face in sight, for people
  /// who can't tell the colours apart.
  void _drawLetters(Canvas canvas, PieceSurface surf, int vBase, int tBase) {
    for (final patch in surf.patches) {
      if (!patch.isColored || _tVis[tBase + patch.triStart] == 0) continue;
      // Size it by the visible area, so it stays inside narrow faces.
      final bnd = patch.boundary;
      var area = 0.0, round = 0.0;
      for (var k = 0; k < bnd.length; k++) {
        final a = (vBase + bnd[k]) * 2;
        final b = (vBase + bnd[(k + 1) % bnd.length]) * 2;
        area += _xy[a] * _xy[b + 1] - _xy[b] * _xy[a + 1];
        final dx = _xy[b] - _xy[a], dy = _xy[b + 1] - _xy[a + 1];
        round += math.sqrt(dx * dx + dy * dy);
      }
      if (round == 0) continue;
      final size = math.min(area.abs() / round * 1.15, 26.0);
      if (size < 9) continue;
      final c = (vBase + surf.triangles[patch.triStart * 3]) * 2;
      drawColourLetter(canvas, Offset(_xy[c], _xy[c + 1]), size, modelColour(patch.color));
    }
  }

  /// Margin (object units at the camera) around a cell plane within which the
  /// grid order of two pieces is not trusted: the pillow bends the planes
  /// between cells, so near edge-on views the real occlusion is probed.
  static const double _planeMargin = 2.0;

  /// Back-to-front piece order. Pieces live in plane-separated grid cells,
  /// so a pair's order follows from the camera's side of a separating cell
  /// plane, unless the camera is close to that plane: the pillowed surfaces
  /// bulge across it, and the order is then measured on screen (depth of
  /// one piece's vertices against the other's surface where they overlap).
  /// The pairwise relations are topologically sorted.
  List<int> _pieceOrder({
    required List<Piece> pieces,
    required List<int> layer,
    required List<bool> slab,
    required double layerCam,
    required List<Vec3d> cam,
    required List<List<Offset>> outlines,
    required Float64List bbox,
    required List<int> vStart,
    required List<int> tStart,
    required List<List<int>> visTris,
    required List<Uint16List> surfTris,
    required List<double> depth,
  }) {
    final n = pieces.length;
    int camIdx(double c) => c > 0.5 ? 1 : (c < -0.5 ? -1 : 0);
    final dist = [
      for (var i = 0; i < n; i++)
        (pieces[i].position.x - camIdx(cam[i].x)).abs() +
            (pieces[i].position.y - camIdx(cam[i].y)).abs() +
            (pieces[i].position.z - camIdx(cam[i].z)).abs(),
    ];
    // before[i] = pieces that must be painted before i.
    final indeg = List<int>.filled(n, 0);
    final after = List.generate(n, (_) => <int>[]);
    void edge(int back, int front) {
      after[back].add(front);
      indeg[front]++;
    }

    // During a turn the layers along its axis stay separated by planes in
    // both frames, so they order first (farthest layer first).
    final layerDist = [
      for (var i = 0; i < n; i++) (layer[i] - camIdx(layerCam)).abs(),
    ];

    // Tie-break / cycle-break order: layer, then grid distance from the
    // camera's cell, then depth.
    int base(int i, int j) {
      if (layerDist[i] != layerDist[j]) return layerDist[j] - layerDist[i];
      if (dist[i] != dist[j]) return dist[j] - dist[i];
      return depth[i].compareTo(depth[j]);
    }

    for (var a = 0; a < n; a++) {
      for (var b = a + 1; b < n; b++) {
        if (bbox[a * 4] >= bbox[b * 4 + 2] ||
            bbox[b * 4] >= bbox[a * 4 + 2] ||
            bbox[a * 4 + 1] >= bbox[b * 4 + 3] ||
            bbox[b * 4 + 1] >= bbox[a * 4 + 3]) {
          continue; // no screen overlap: order irrelevant
        }
        var front = 0;
        if (slab[a] != slab[b]) {
          // Turning slab vs the rest: the layer planes along the turn axis
          // separate them (probed when the adjacent one is seen edge-on).
          if ((layer[a] - layer[b]).abs() == 1 &&
              (layerCam - (layer[a] + layer[b]) / 2).abs() < _planeMargin) {
            front = _probe(a, b, outlines, vStart, tStart, visTris, surfTris);
          }
          if (front == 0) front = (layerDist[b] - layerDist[a]).sign;
        } else {
          front = _gridFront(pieces[a].position, pieces[b].position, cam[a]);
          if (front == 0) {
            front = _probe(a, b, outlines, vStart, tStart, visTris, surfTris);
          }
          if (front == 0) front = (dist[b] - dist[a]).sign;
        }
        if (front > 0) edge(b, a);
        if (front < 0) edge(a, b);
      }
    }

    // Kahn's algorithm in base order (cycles are broken the same way).
    final done = List<bool>.filled(n, false);
    final out = <int>[];
    while (out.length < n) {
      var best = -1;
      var free = false;
      for (var i = 0; i < n; i++) {
        if (done[i]) continue;
        final fi = indeg[i] == 0;
        if (best < 0 || (fi && !free) || (fi == free && base(i, best) < 0)) {
          best = i;
          free = fi;
        }
      }
      done[best] = true;
      out.add(best);
      for (final f in after[best]) {
        indeg[f]--;
      }
    }
    return out;
  }

  /// +1 if the piece in cell [a] is in front of the one in [b], -1 if
  /// behind, 0 if the camera is too close to every separating plane.
  static int _gridFront(Vec3 a, Vec3 b, Vec3d c) {
    int axis(int ai, int bi, double ci) {
      if (ai == bi) return 0;
      final lo = math.min(ai, bi), hi = math.max(ai, bi);
      if (ci > hi - 0.5 + _planeMargin) return ai == hi ? 1 : -1;
      if (ci < lo + 0.5 - _planeMargin) return ai == lo ? 1 : -1;
      return 0;
    }

    final x = axis(a.x, b.x, c.x);
    if (x != 0) return x;
    final y = axis(a.y, b.y, c.y);
    if (y != 0) return y;
    return axis(a.z, b.z, c.z);
  }

  /// Screen-space occlusion test between pieces [a] and [b]: +1 if [a] is in
  /// front where they overlap, -1 if behind, 0 if they do not overlap.
  static int _probe(
    int a,
    int b,
    List<List<Offset>> outlines,
    List<int> vStart,
    List<int> tStart,
    List<List<int>> visTris,
    List<Uint16List> surfTris,
  ) {
    var votes = 0;
    // Points on p's front surface (its visible triangles' corners and
    // centroids) inside q's outline, against q's depth there.
    int sample(int p, int q) {
      final region = MorphixPieceRegion(const Vec3(0, 0, 0), outlines[q]);
      final tri = surfTris[p];
      final vb = vStart[p], tb = tStart[p];
      var v = 0, tested = 0;
      int test(double x, double y, double z) {
        final pt = Offset(x, y);
        if (!region.contains(pt)) return 0;
        final zq = _depthAt(pt, q, vStart, tStart, visTris, surfTris);
        if (zq == null) return 0;
        tested++;
        final dz = z - zq;
        if (dz.abs() < 0.03) return 0; // touching along a shared seam
        return dz > 0 ? 1 : -1;
      }

      for (final g in visTris[p]) {
        if (tested >= 64) break;
        final t = (g - tb) * 3;
        final ia = vb + tri[t], ib = vb + tri[t + 1], ic = vb + tri[t + 2];
        v += test(
          (_xy[ia * 2] + _xy[ib * 2] + _xy[ic * 2]) / 3,
          (_xy[ia * 2 + 1] + _xy[ib * 2 + 1] + _xy[ic * 2 + 1]) / 3,
          (_vs[ia * 3 + 2] + _vs[ib * 3 + 2] + _vs[ic * 3 + 2]) / 3,
        );
        v += test(_xy[ia * 2], _xy[ia * 2 + 1], _vs[ia * 3 + 2]);
      }
      return v;
    }

    votes += sample(a, b);
    votes -= sample(b, a);
    return votes.sign;
  }

  /// View-space z of piece [q]'s front surface under screen point [p].
  static double? _depthAt(
    Offset p,
    int q,
    List<int> vStart,
    List<int> tStart,
    List<List<int>> visTris,
    List<Uint16List> surfTris,
  ) {
    double? best;
    for (final g in visTris[q]) {
      final z = _depthIn(p.dx, p.dy, g, surfTris[q], vStart[q], tStart[q]);
      if (z != null && (best == null || z > best)) best = z;
    }
    return best;
  }

  /// View-space z of triangle [g] under a screen point, null beside it.
  static double? _depthIn(
      double px, double py, int g, Uint16List tri, int vb, int tb) {
    final t = (g - tb) * 3;
    final ia = vb + tri[t], ib = vb + tri[t + 1], ic = vb + tri[t + 2];
    final ax = _xy[ia * 2], ay = _xy[ia * 2 + 1];
    final bx = _xy[ib * 2], by = _xy[ib * 2 + 1];
    final cx = _xy[ic * 2], cy = _xy[ic * 2 + 1];
    if ((px < ax && px < bx && px < cx) ||
        (px > ax && px > bx && px > cx) ||
        (py < ay && py < by && py < cy) ||
        (py > ay && py > by && py > cy)) {
      return null;
    }
    final d = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
    if (d.abs() < 1e-9) return null;
    final u = ((px - ax) * (cy - ay) - (py - ay) * (cx - ax)) / d;
    final w = ((bx - ax) * (py - ay) - (by - ay) * (px - ax)) / d;
    if (u < -1e-6 || w < -1e-6 || u + w > 1 + 1e-6) return null;
    return _vs[ia * 3 + 2] * (1 - u - w) +
        _vs[ib * 3 + 2] * u +
        _vs[ic * 3 + 2] * w;
  }

  static Path _path(List<Offset> pts) {
    final p = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 1; i < pts.length; i++) {
      p.lineTo(pts[i].dx, pts[i].dy);
    }
    return p..close();
  }

  void _drawArrow(
    Canvas canvas,
    Turn move,
    _M view,
    Vec3d camObj,
    Offset Function(Vec3d) project,
    double scale,
  ) {
    final n = Vec3d.fromInt(move.side.normal);
    // A slice has no face to draw on: its arrow runs around the puzzle, on the
    // part you can see.
    final slice = move.layer == 0;
    final c = slice ? Vec3d.zero : n * (mesh.k + 0.75);
    final r = slice ? mesh.k + 0.85 : 1.45;
    final helper = slice
        ? n.cross(camObj)
        : n.y.abs() < 0.9
            ? const Vec3d(0, 1, 0)
            : const Vec3d(0, 0, 1);
    final u = helper.cross(n).normalized;
    final v = n.cross(u); // u x v = n
    final dir = moveAngle(move) < 0 ? -1.0 : 1.0; // -1 = clockwise
    final half = move.turns == 2;
    // Start at the spot the words talk about (the part facing the user, or the
    // top of the front and back) and end where the turn takes it, so the arrow
    // and "Turn it UP" always say the same and show how far to turn.
    final from =
        Vec3d.fromInt(describeMove(Move(move.side, move.turns)).probe) - n;
    final sweep = slice
        ? (half ? 2.5 : 1.7)
        : (half ? 1.15 : 0.65) * math.pi;
    final start = slice
        ? -dir * sweep / 2
        : math.atan2(from.dot(v), from.dot(u)) - dir * 0.12 * math.pi;
    Vec3d at(double phi) => c + (u * math.cos(phi) + v * math.sin(phi)) * r;

    final facing = slice || n.dot(camObj - c) > 0;
    final alpha = facing ? 1.0 : 0.6;
    const headLen = 0.55;
    final endPhi = start + dir * sweep;
    final arcEnd = endPhi - dir * (headLen / r) * 0.6;

    final pts = <Offset>[];
    const segs = 48;
    for (var i = 0; i <= segs; i++) {
      final phi = start + (arcEnd - start) * i / segs;
      pts.add(project(_ap(view, at(phi))));
    }
    final arc = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (final p in pts.skip(1)) {
      arc.lineTo(p.dx, p.dy);
    }

    final width = math.max(3.0, scale * 0.16);
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = width + math.max(3.0, scale * 0.08)
      ..color = const Color(0xFF000000).withValues(alpha: 0.75 * alpha);
    final core = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = width
      ..color = arrowColor.withValues(alpha: alpha);

    Path head(double phi) {
      // Both the tip and the middle of the back sit on the curved line, so
      // the line runs through the centre of the head.
      final back = at(phi);
      final tip = at(phi + dir * headLen / r);
      final along = (tip - back).normalized;
      final across = (slice ? n : n.cross(along)) * 0.34;
      final b0 = back + across;
      final b1 = back - across;
      return _path([
        project(_ap(view, tip)),
        project(_ap(view, b0)),
        project(_ap(view, b1)),
      ]);
    }

    final heads = [
      head(endPhi - dir * headLen / r),
      if (half) head(start + dir * sweep * 0.5 - dir * headLen / (2 * r)),
    ];
    canvas.drawPath(arc, outline);
    for (final h in heads) {
      canvas.drawPath(
        h,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = math.max(3.0, scale * 0.08)
          ..color = outline.color,
      );
    }
    canvas.drawPath(arc, core);
    final headFill = Paint()..color = core.color;
    for (final h in heads) {
      canvas.drawPath(h, headFill);
    }

    // Notation badge at the tail of the arrow: in the middle it would hide the
    // diamond that the instruction names.
    final label = TextPainter(
      text: TextSpan(
        text: move.notation,
        style: TextStyle(
          color: const Color(0xFF000000).withValues(alpha: alpha),
          fontSize: math.max(11.0, scale * 0.34),
          fontWeight: FontWeight.w800,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final pc = project(_ap(view, at(start)));
    final rad = math.max(label.width, label.height) / 2 + 5;
    canvas.drawCircle(
      pc,
      rad + 2,
      Paint()..color = const Color(0xFF000000).withValues(alpha: 0.6 * alpha),
    );
    canvas.drawCircle(pc, rad, Paint()..color = core.color);
    label.paint(canvas, pc - Offset(label.width / 2, label.height / 2));
    label.dispose();
  }

  @override
  bool shouldRepaint(MorphixPainter old) =>
      old.state != state ||
      old.activeMove != activeMove ||
      old.progress != progress ||
      old.showArrow != showArrow ||
      old.arrowColor != arrowColor ||
      old.camera != camera ||
      old.selectedSlot != selectedSlot ||
      !_sameSet(old.highlightSlots, highlightSlots) ||
      !_sameSet(old.fadedSlots, fadedSlots) ||
      old.pullOut != pullOut ||
      old.pulse != pulse ||
      old.picker != picker ||
      old.mesh != mesh;

  static bool _sameSet(Set<Vec3>? a, Set<Vec3>? b) {
    if (identical(a, b)) return true;
    if ((a?.isEmpty ?? true) && (b?.isEmpty ?? true)) return true;
    return a != null && b != null && a.length == b.length && a.containsAll(b);
  }
}

/// Interactive 3D view of a [MorphixState]. Drag to turn it freely
/// (trackball), pinch to zoom, twist with two fingers to roll, double-tap to
/// reset the view, tap to pick a piece (see [onTapSlot]).
class MorphixView extends StatefulWidget {
  const MorphixView({
    super.key,
    required this.state,
    this.activeMove,
    this.progress = 0,
    this.showArrow = true,
    this.camera,
    this.mesh,
    this.onTapSlot,
    this.highlightSlots,
    this.steadyGlow = false,
    this.fadedSlots,
    this.pullOut = 0,
    this.selectedSlot,
    this.showViewButtons = false,
    this.showViewReset = true,
    this.onViewButtonsOpen,
  });

  final MorphixState state;
  final Turn? activeMove;

  /// Animation progress of [activeMove] in 0..1 (eased internally).
  final double progress;
  final bool showArrow;

  /// Optional externally owned camera (lets the host reset the view).
  final MorphixCamera? camera;
  final MorphixMesh? mesh;

  /// Called with the SLOT (current cubie position) of the front-most piece
  /// under a tap. Drags still orbit the camera.
  final ValueChanged<Vec3>? onTapSlot;

  /// Pieces (by slot) drawn with a glowing amber outline. The glow pulses
  /// for a few seconds whenever the set changes, then stays lit.
  final Set<Vec3>? highlightSlots;

  /// The glow does not pulse when the set changes.
  final bool steadyGlow;

  /// Pieces (by slot) drawn dark, for the ones that don't matter right now.
  final Set<Vec3>? fadedSlots;

  /// How far the highlighted pieces are pulled out of the puzzle.
  final double pullOut;

  /// Piece (by slot) drawn lifted, brightened and with a white outline.
  final Vec3? selectedSlot;

  /// Shows a strip of snap buttons: look at each of the 6 diamonds (labelled
  /// with their two colours) or 4 coloured faces, plus reset.
  final bool showViewButtons;

  /// Off when the host has its own reset button.
  final bool showViewReset;

  /// Told when the strip opens or closes, so the host can make room for it.
  final ValueChanged<bool>? onViewButtonsOpen;

  @override
  State<MorphixView> createState() => _MorphixViewState();
}

class _MorphixViewState extends State<MorphixView>
    with TickerProviderStateMixin {
  MorphixCamera? _ownCamera;
  MorphixCamera get _camera =>
      widget.camera ?? (_ownCamera ??= MorphixCamera());

  final MorphixPicker _picker = MorphixPicker();
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
    value: 1,
  );
  late final Animation<double> _pulseCurve = CurvedAnimation(
    parent: _pulse,
    curve: Curves.easeInOut,
  );

  Ticker? _ticker;
  Offset _velocity = Offset.zero; // logical pixels / second
  Duration? _lastTick;
  double _startZoom = 1, _lastRotation = 0;
  Timer? _tapTimer;
  Offset? _lastTapPos;

  static const double _radPerPx = 0.01;
  static const int _pulseHalfCycles = 6;
  static const Duration _doubleTapTime = Duration(milliseconds: 300);

  @override
  void initState() {
    super.initState();
    _startPulse();
  }

  @override
  void didUpdateWidget(MorphixView old) {
    super.didUpdateWidget(old);
    if (!MorphixPainter._sameSet(old.highlightSlots, widget.highlightSlots)) {
      _startPulse();
    }
  }

  /// Pulses a few times then rests fully lit (so tests can settle).
  Future<void> _startPulse() async {
    if (widget.steadyGlow || (widget.highlightSlots?.isEmpty ?? true)) return;
    _pulse.stop();
    try {
      for (var i = 0; i < _pulseHalfCycles && mounted; i++) {
        await (i.isEven ? _pulse.reverse(from: 1) : _pulse.forward()).orCancel;
      }
    } on TickerCanceled {
      return;
    }
    if (mounted) _pulse.value = 1;
  }

  void _onTick(Duration elapsed) {
    final dt = _lastTick == null
        ? 1 / 60
        : (elapsed - _lastTick!).inMicroseconds / 1e6;
    _lastTick = elapsed;
    _camera.rotateScreen(
      _velocity.dx * dt,
      _velocity.dy * dt,
      radPerPx: _radPerPx,
    );
    _velocity *= math.exp(-4.0 * dt);
    if (_velocity.distance < 5) _stopInertia();
  }

  void _stopInertia() {
    if (_ticker?.isActive ?? false) _ticker!.stop();
    _lastTick = null;
    _velocity = Offset.zero;
  }

  void _onTapUp(TapUpDetails d) {
    // Double-tap resets the view. Detected by hand so single taps (piece
    // picking) are not delayed by a double-tap recogniser.
    final lastPos = _lastTapPos;
    final quick = _tapTimer?.isActive ?? false;
    _tapTimer?.cancel();
    if (quick &&
        lastPos != null &&
        (d.localPosition - lastPos).distance < 40) {
      _tapTimer = null;
      _lastTapPos = null;
      _stopInertia();
      _camera.reset();
      return;
    }
    _lastTapPos = d.localPosition;
    _tapTimer = Timer(_doubleTapTime, () {});
    final onTap = widget.onTapSlot;
    if (onTap == null) return;
    final slot = _picker.slotAt(d.localPosition);
    if (slot != null) onTap(slot);
  }

  @override
  void dispose() {
    _tapTimer?.cancel();
    _ticker?.dispose();
    _pulse.dispose();
    _ownCamera?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final onTap = widget.onTapSlot;
    final view = Semantics(
      label: onTap == null
          ? '3D puzzle. Drag to rotate, double-tap to reset.'
          : '3D puzzle. Drag to rotate, tap a piece to select '
                'it, double-tap to reset.',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // A screen reader would tap the middle of the picture every time;
        // without this the browser passes on where the finger really is.
        excludeFromSemantics: true,
        onTapUp: _onTapUp,
        onScaleStart: (d) {
          _stopInertia();
          _startZoom = _camera.zoom;
          _lastRotation = 0;
        },
        onScaleUpdate: (d) {
          final delta = d.focalPointDelta;
          _camera.rotateScreen(delta.dx, delta.dy, radPerPx: _radPerPx);
          if (d.pointerCount > 1) {
            _camera.zoom = _startZoom * d.scale;
            // Two-finger twist rolls (rotation is clockwise-positive).
            _camera.roll(-(d.rotation - _lastRotation));
            _lastRotation = d.rotation;
          }
        },
        onScaleEnd: (d) {
          final v = d.velocity.pixelsPerSecond;
          if (d.pointerCount == 0 && v.distance > 30) {
            _velocity = v;
            _lastTick = null;
            (_ticker ??= createTicker(_onTick)).start();
          }
        },
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size.infinite,
            painter: MorphixPainter(
              state: widget.state,
              camera: _camera,
              activeMove: widget.activeMove,
              progress: widget.progress,
              showArrow: widget.showArrow,
              mesh: widget.mesh,
              highlightSlots: widget.highlightSlots,
              fadedSlots: widget.fadedSlots,
              pullOut: widget.pullOut,
              selectedSlot: widget.selectedSlot,
              pulse: _pulseCurve,
              picker: _picker,
            ),
          ),
        ),
      ),
    );
    if (!widget.showViewButtons) return view;
    return Stack(
      children: [
        Positioned.fill(child: view),
        Positioned(
          left: 4,
          right: 4,
          bottom: 4,
          child: Align(
            alignment: Alignment.bottomRight,
            child: MorphixViewButtons(
              camera: _camera,
              showReset: widget.showViewReset,
              onOpen: widget.onViewButtonsOpen,
            ),
          ),
        ),
      ],
    );
  }
}

/// Snap-to-view buttons for a [MorphixCamera]: the 6 diamonds (one per side,
/// at the side's normal, shown in its two colours), the 4 coloured faces and
/// a reset. Collapsed behind a single "views" button until opened.
class MorphixViewButtons extends StatefulWidget {
  const MorphixViewButtons({
    super.key,
    required this.camera,
    this.showReset = true,
    this.onOpen,
  });

  final MorphixCamera camera;
  final bool showReset;
  final ValueChanged<bool>? onOpen;

  /// Model colours meeting at the diamond of [side] (the two tetrahedron
  /// faces whose normals lean toward the side's normal).
  static List<int> diamondColours(Side side) => [
        for (var i = 0; i < 4; i++)
          if (faceNormals[i].dot(side.normal) > 0) i
      ];

  @override
  State<MorphixViewButtons> createState() => _MorphixViewButtonsState();
}

class _MorphixViewButtonsState extends State<MorphixViewButtons> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final camera = widget.camera;
    return ValueListenableBuilder(
      valueListenable: currentScheme,
      builder: (context, _, _) {
        final buttons = <Widget>[
          if (_open) ...[
            for (final side in Side.values)
              _ViewButton(
                key: ValueKey('view-diamond-${side.name}'),
                tooltip: 'Look at the '
                    '${_names(MorphixViewButtons.diamondColours(side))} diamond',
                painter: _SwatchPainter([
                  for (final c in diamondPhysicalColours(
                      side, currentScheme.value))
                    physicalColour(c)
                ], diamond: true),
                onTap: () => camera.lookAt(side.normal, up: side.netUp),
              ),
            for (var i = 0; i < 4; i++)
              _ViewButton(
                key: ValueKey('view-face-$i'),
                tooltip: 'Look at the ${_names([i])} face',
                painter: _SwatchPainter([modelColour(i)], diamond: false),
                onTap: () =>
                    camera.lookAt(faceNormals[i], up: tipCorners[(i + 1) % 4]),
              ),
            if (widget.showReset)
              _ViewButton(
              key: const ValueKey('view-reset'),
              tooltip: 'Centre puzzle',
              painter: const _ResetPainter(),
              onTap: camera.reset,
            ),
          ],
          _ViewButton(
            key: const ValueKey('view-toggle'),
            tooltip: _open ? 'Hide the sides' : 'Look at another side',
            caption: _open ? 'Close' : 'Pick a\nside',
            painter: _open
                ? const _ClosePainter()
                : _SwatchPainter([
                    for (final c in diamondPhysicalColours(
                        Side.F, currentScheme.value))
                      physicalColour(c)
                  ], diamond: true),
            onTap: () {
              setState(() => _open = !_open);
              widget.onOpen?.call(_open);
            },
          ),
        ];
        return Container(
          // The 6 diamonds on one row, the faces below.
          constraints: const BoxConstraints(maxWidth: 6 * 44 + 6),
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
          decoration: BoxDecoration(
            color: const Color(0xB3101116),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Wrap(
            alignment: WrapAlignment.end,
            children: buttons,
          ),
        );
      },
    );
  }

  /// Colour names in the same order as everywhere else in the app.
  static String _names(List<int> models) =>
      ([for (final m in models) currentScheme.value.toPhysical(m)]..sort())
          .map((c) => const ['yellow', 'red', 'blue', 'green'][c])
          .join('/');
}

class _ClosePainter extends CustomPainter {
  const _ClosePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide * 0.24;
    final p = Paint()
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFFE6E8EE);
    canvas.drawLine(c + Offset(-r, -r), c + Offset(r, r), p);
    canvas.drawLine(c + Offset(-r, r), c + Offset(r, -r), p);
  }

  @override
  bool shouldRepaint(_ClosePainter old) => false;
}

class _ViewButton extends StatelessWidget {
  const _ViewButton({
    super.key,
    required this.tooltip,
    required this.painter,
    required this.onTap,
    this.caption,
  });

  final String tooltip;

  /// Short word under the picture, for a button that needs one.
  final String? caption;
  final CustomPainter painter;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: tooltip,
      excludeSemantics: true,
      onTap: onTap,
      child: Tooltip(
        message: tooltip,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: Padding(
              padding: caption == null
                  ? const EdgeInsets.all(7)
                  : const EdgeInsets.fromLTRB(2, 2, 2, 4),
              child: caption == null
                  ? CustomPaint(size: const Size(30, 30), painter: painter)
                  : SizedBox(
                      width: 40,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CustomPaint(
                              size: const Size(28, 28), painter: painter),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              caption!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 12,
                                height: 1.2,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFFE6E8EE),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A diamond split into two colours, or a triangle in one colour.
class _SwatchPainter extends CustomPainter {
  const _SwatchPainter(this.colours, {required this.diamond});

  final List<Color> colours;
  final bool diamond;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeJoin = StrokeJoin.round
      ..color = morphixSeamColor;
    if (diamond) {
      final top = Offset(w / 2, 2), bottom = Offset(w / 2, h - 2);
      final left = Offset(2, h / 2), right = Offset(w - 2, h / 2);
      final halves = [
        MorphixPainter._path([top, left, bottom]),
        MorphixPainter._path([top, right, bottom]),
      ];
      for (var i = 0; i < 2; i++) {
        canvas.drawPath(
          halves[i],
          Paint()..color = colours[i % colours.length],
        );
        canvas.drawPath(halves[i], edge);
      }
    } else {
      final tri = MorphixPainter._path([
        Offset(w / 2, 3),
        Offset(w - 2, h - 5),
        Offset(2, h - 5),
      ]);
      canvas.drawPath(tri, Paint()..color = colours.first);
      canvas.drawPath(tri, edge);
    }
  }

  @override
  bool shouldRepaint(_SwatchPainter old) =>
      old.diamond != diamond || !listEquals(old.colours, colours);
}

class _ResetPainter extends CustomPainter {
  const _ResetPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide * 0.32;
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFFE6E8EE);
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      -math.pi * 0.35,
      math.pi * 1.6,
      false,
      p,
    );
    final tip =
        c + Offset(math.cos(-math.pi * 0.35), math.sin(-math.pi * 0.35)) * r;
    canvas.drawPath(
      MorphixPainter._path([
        tip + const Offset(-1, -5),
        tip + const Offset(4, 1),
        tip + const Offset(-5, 2),
      ]),
      Paint()..color = p.color,
    );
  }

  @override
  bool shouldRepaint(_ResetPainter old) => false;
}
