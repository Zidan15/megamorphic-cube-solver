import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/visualizer/morphix_mesh.dart';
import 'package:megamorphic_cube_solver/visualizer/morphix_painter.dart';

int argmaxFace(Vec3d n) {
  var best = 0;
  var bestV = double.negativeInfinity;
  for (var i = 0; i < 4; i++) {
    final v = n.dot(Vec3d.fromInt(faceNormals[i]));
    if (v > bestV) {
      bestV = v;
      best = i;
    }
  }
  return best;
}

void main() {
  final mesh = MorphixMesh.standard;

  test('mesh has 26 pieces matching MorphixState.homes', () {
    expect(mesh.pieces.length, 26);
    for (var i = 0; i < 26; i++) {
      expect(mesh.pieces[i].home, MorphixState.homes[i]);
    }
  });

  test('every piece has at least one coloured polygon and sane counts', () {
    for (final p in mesh.pieces) {
      expect(p.colored, isNotEmpty, reason: 'piece ${p.home}');
      expect(p.polygons.length, inInclusiveRange(4, 20),
          reason: 'piece ${p.home}');
      for (final poly in p.polygons) {
        expect(poly.vertices.length, greaterThanOrEqualTo(3));
        expect(poly.area, greaterThan(1e-4));
      }
    }
  });

  test('coloured polygons lie on their tetra plane with matching colour', () {
    for (final p in mesh.pieces) {
      for (final poly in p.colored) {
        expect(poly.color, argmaxFace(poly.normal));
        final c = poly.centroid;
        expect(colorAtHomePoint(c.x, c.y, c.z), poly.color);
        final n = Vec3d.fromInt(faceNormals[poly.color]);
        for (final v in poly.vertices) {
          expect(n.dot(v), closeTo(mesh.k, 1e-6));
        }
      }
    }
  });

  test('polygons are counter-clockwise around their outward normal', () {
    for (final p in mesh.pieces) {
      for (final poly in p.polygons) {
        final vs = poly.vertices;
        var s = Vec3d.zero;
        for (var i = 0; i < vs.length; i++) {
          s = s + vs[i].cross(vs[(i + 1) % vs.length]);
        }
        expect(s.dot(poly.normal), greaterThan(0));
      }
    }
  });

  test('solved shape: 4 single-coloured faces, 10 pieces each, equal area',
      () {
    final counts = List.filled(4, 0);
    final areas = List.filled(4, 0.0);
    for (final p in mesh.pieces) {
      for (final poly in p.colored) {
        counts[poly.color]++;
        areas[poly.color] += poly.area;
      }
    }
    expect(counts, [10, 10, 10, 10]);
    for (final a in areas) {
      expect(a, closeTo(areas[0], 1e-6));
    }
  });

  test('piece colour sets agree with the model sticker colouring', () {
    final solved = MorphixState.solved();
    for (final p in mesh.pieces) {
      final fromModel = <int>{};
      for (final side in Side.values) {
        for (var cell = 0; cell < 9; cell++) {
          if (side.cellPosition(cell) != p.home) continue;
          for (var t = 0; t < 4; t++) {
            fromModel.add(solved.stickerColor(side, cell, t));
          }
        }
      }
      final fromMesh = p.colored.map((c) => c.color).toSet();
      expect(fromMesh, fromModel, reason: 'piece ${p.home}');
    }
  });

  test('every piece has a pillowed, coloured render surface', () {
    for (final p in mesh.pieces) {
      final surf = p.surface;
      expect(surf.patches.length, p.polygons.length);
      final coloured = surf.patches.where((x) => x.isColored).toList();
      expect(coloured, isNotEmpty, reason: 'piece ${p.home}');
      // Coloured patches keep their polygon's model colour.
      expect(coloured.map((x) => x.color).toSet(),
          p.colored.map((x) => x.color).toSet());
      // Internal patches are coloured plastic too (one of the piece's own
      // colours, darkened), never black.
      for (final x in surf.patches.where((x) => !x.isColored)) {
        expect(p.colored.map((c) => c.color), contains(x.color));
      }
      for (var v = 0; v < surf.vertexCount; v++) {
        final s = surf.shades[v];
        expect(s, inInclusiveRange(0, 7));
        final n = Vec3d(surf.normals[v * 3], surf.normals[v * 3 + 1],
            surf.normals[v * 3 + 2]);
        expect(n.length, closeTo(1, 1e-6));
      }
      expect(surf.triangles.every((i) => i < surf.vertexCount), isTrue);
      for (final x in surf.patches) {
        expect(x.triEnd, greaterThan(x.triStart));
        expect(x.boundary.length, greaterThanOrEqualTo(3));
      }
    }
  });

  test('pillow bulges face centres outward, leaves tips near the tetra', () {
    // Outermost coloured vertex along face 0's normal is beyond the flat
    // plane by roughly the bulge.
    final n = Vec3d.fromInt(faceNormals[0]).normalized;
    var maxOut = double.negativeInfinity;
    for (final p in mesh.pieces) {
      final ps = p.surface.positions;
      for (var i = 0; i < ps.length; i += 3) {
        maxOut = math.max(maxOut, n.dot(Vec3d(ps[i], ps[i + 1], ps[i + 2])));
      }
    }
    final plane = mesh.k / math.sqrt(3);
    expect(maxOut - plane, closeTo(mesh.bulge, 0.05));
  });

  test('triangle budget stays mobile friendly', () {
    // ignore: avoid_print
    print('mesh: ${mesh.triangleCount} triangles, ${mesh.vertexCount} vertices');
    expect(mesh.triangleCount, lessThan(6000));
    expect(mesh.vertexCount, lessThan(65536));
  });

  test('painter renders all moves at several progress values', () {
    final camera = MorphixCamera();
    final state = MorphixState.solved()
        .applyAll(Move.parseSequence("R U2 F' L D B2"));
    for (final m in Move.all) {
      for (final t in [0.0, 0.3, 1.0]) {
        final rec = ui.PictureRecorder();
        final canvas = ui.Canvas(rec);
        MorphixPainter(
          state: state,
          camera: camera,
          activeMove: m,
          progress: t,
        ).paint(canvas, const ui.Size(400, 400));
        rec.endRecording().dispose();
      }
    }
    camera.dispose();
  });
}
