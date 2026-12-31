/// Small 3D rendering of a single Mastermorphix piece (as it would sit in a
/// slot), used for the option chips of the piece editor.
library;

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../engine/geometry.dart';
import '../ui/puzzle_palette.dart';
import '../ui/settings.dart';
import '../visualizer/morphix_mesh.dart';
import '../visualizer/morphix_painter.dart';

class PieceIcon extends StatelessWidget {
  const PieceIcon({
    super.key,
    required this.pieceId,
    required this.rot,
    this.camera,
    this.size = 56,
  });

  final int pieceId;
  final Mat3 rot;

  /// When given, the piece is drawn from the same viewing angle as the main
  /// view (and follows it).
  final MorphixCamera? camera;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: PieceIconPainter(pieceId, rot, camera)),
      );
}

class PieceIconPainter extends CustomPainter {
  PieceIconPainter(this.pieceId, this.rot, this.camera)
      : super(
            repaint:
                Listenable.merge([camera, colourLetters, currentScheme]));

  final int pieceId;
  final Mat3 rot;
  final MorphixCamera? camera;

  static final Vec3d _light = const Vec3d(-0.45, 0.75, 0.85).normalized;

  /// The default [MorphixCamera] view.
  static final List<double> _defaultView = () {
    final c = MorphixCamera();
    final m = c.viewMatrix;
    c.dispose();
    return m;
  }();

  @override
  void paint(Canvas canvas, Size size) {
    final r = [for (final e in rot.m) e.toDouble()];
    List<double> mul(List<double> a, List<double> b) => [
          for (var i = 0; i < 3; i++)
            for (var j = 0; j < 3; j++)
              a[i * 3] * b[j] + a[i * 3 + 1] * b[3 + j] + a[i * 3 + 2] * b[6 + j]
        ];
    final m = mul(camera?.viewMatrix ?? _defaultView, r);
    Vec3d ap(Vec3d v) => Vec3d(
          m[0] * v.x + m[1] * v.y + m[2] * v.z,
          m[3] * v.x + m[4] * v.y + m[5] * v.z,
          m[6] * v.x + m[7] * v.y + m[8] * v.z,
        );

    final surf = MorphixMesh.standard.pieces[pieceId].surface;
    final ps = surf.positions, ns = surf.normals, shades = surf.shades;
    final nv = surf.vertexCount;
    final q = Float64List(nv * 3);
    var minX = double.infinity, maxX = -double.infinity;
    var minY = double.infinity, maxY = -double.infinity;
    for (var v = 0, i = 0; v < nv; v++, i += 3) {
      final p = ap(Vec3d(ps[i], ps[i + 1], ps[i + 2]));
      q[i] = p.x;
      q[i + 1] = p.y;
      q[i + 2] = p.z;
      minX = math.min(minX, p.x);
      maxX = math.max(maxX, p.x);
      minY = math.min(minY, p.y);
      maxY = math.max(maxY, p.y);
    }
    final scale = 0.92 *
        math.min(size.width / (maxX - minX), size.height / (maxY - minY));
    final cx = (minX + maxX) / 2, cyy = (minY + maxY) / 2;
    final centre = size.center(Offset.zero);
    final xy = Float32List(nv * 2);
    final col = Int32List(nv);
    for (var v = 0, i = 0; v < nv; v++, i += 3) {
      xy[v * 2] = centre.dx + (q[i] - cx) * scale;
      xy[v * 2 + 1] = centre.dy - (q[i + 1] - cyy) * scale;
      final n = ap(Vec3d(ns[i], ns[i + 1], ns[i + 2]));
      final lum = 0.5 + 0.6 * math.max(0.0, n.dot(_light));
      final shade = shades[v];
      final base = modelColour(shade % 4);
      final k = (shade >= 4 ? 0.75 : 1.0) * lum;
      int ch(double c) => (c * k * 255).round().clamp(0, 255);
      col[v] = (0xFF000000 | (ch(base.r) << 16) | (ch(base.g) << 8) | ch(base.b))
          .toSigned(32);
    }
    // Orthographic: cull triangles facing away, paint back to front.
    final tri = surf.triangles;
    final visible = <int>[];
    final depth = Float64List(surf.triangleCount);
    for (var t = 0; t < surf.triangleCount; t++) {
      final a = tri[t * 3] * 3, b = tri[t * 3 + 1] * 3, c = tri[t * 3 + 2] * 3;
      final nz = (q[b] - q[a]) * (q[c + 1] - q[a + 1]) -
          (q[b + 1] - q[a + 1]) * (q[c] - q[a]);
      if (nz <= 0) continue;
      depth[t] = q[a + 2] + q[b + 2] + q[c + 2];
      visible.add(t);
    }
    visible.sort((a, b) => depth[a].compareTo(depth[b]));
    final idx = Uint16List(visible.length * 3);
    for (var i = 0; i < visible.length; i++) {
      for (var j = 0; j < 3; j++) {
        idx[i * 3 + j] = tri[visible[i] * 3 + j];
      }
    }
    final vertices = ui.Vertices.raw(VertexMode.triangles, xy,
        colors: col, indices: idx);
    canvas.drawVertices(vertices, BlendMode.dst, Paint());
    vertices.dispose();
    if (!colourLetters.value) return;
    final shown = visible.toSet();
    for (final patch in surf.patches) {
      if (!patch.isColored || !shown.contains(patch.triStart)) continue;
      final c = tri[patch.triStart * 3] * 2;
      drawColourLetter(
          canvas, Offset(xy[c], xy[c + 1]), size.shortestSide * 0.24, modelColour(patch.color));
    }
  }

  @override
  bool shouldRepaint(PieceIconPainter old) =>
      old.pieceId != pieceId || old.rot != rot || old.camera != camera;
}
