import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/colour_scheme.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/engine/scramble.dart';
import 'package:megamorphic_cube_solver/ui/puzzle_palette.dart';
import 'package:megamorphic_cube_solver/visualizer/morphix_painter.dart';

const _size = Size(400, 400);

MorphixPicker _paintRegions(MorphixState state, MorphixCamera cam) {
  final picker = MorphixPicker();
  final rec = ui.PictureRecorder();
  MorphixPainter(state: state, camera: cam, picker: picker)
      .paint(ui.Canvas(rec), _size);
  rec.endRecording().dispose();
  return picker;
}

Widget _host(Widget child) => Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: SizedBox(width: _size.width, height: _size.height, child: child),
      ),
    );

/// Nearest physical display colour to [c].
int _nearestPhysical(Color c) {
  var best = 0;
  var bestD = double.infinity;
  for (var i = 0; i < physicalColours.length; i++) {
    final p = physicalColours[i];
    // Compare chromaticity so shading does not matter much.
    double n(Color x) => x.r + x.g + x.b;
    final d = [
      c.r / n(c) - p.r / n(p),
      c.g / n(c) - p.g / n(p),
      c.b / n(c) - p.b / n(p),
    ].fold(0.0, (s, v) => s + v * v);
    if (d < bestD) {
      bestD = d;
      best = i;
    }
  }
  return best;
}

void main() {
  _cameraTests();

  test('picker: every piece has a region; front piece centre picks it', () {
    final cam = MorphixCamera();
    for (final state in [MorphixState.solved(), sampleScrambleState()]) {
      final picker = _paintRegions(state, cam);
      expect(picker.regions.length, 26);
      final front = picker.regions.last;
      expect(picker.slotAt(front.centroid), front.slot);
      expect(picker.slotAt(const Offset(1, 1)), isNull);
    }
    cam.dispose();
  });

  test('lookAt turns the requested direction toward the viewer', () {
    final cam = MorphixCamera();
    for (final d in [
      const Vec3(1, 0, 0),
      const Vec3(0, 0, -1),
      const Vec3(1, 1, 1),
      ...faceNormals,
    ]) {
      cam.lookAt(d, animate: false);
      final want = _unit(d);
      final got = cam.viewDirection;
      expect(got.x, closeTo(want.$1, 1e-9));
      expect(got.y, closeTo(want.$2, 1e-9));
      expect(got.z, closeTo(want.$3, 1e-9));
    }
    // The front-most piece when looking along a slot direction is that slot.
    cam.lookAt(const Vec3(1, 0, 1), animate: false);
    final picker = _paintRegions(MorphixState.solved(), cam);
    expect(picker.slotAt(const Offset(200, 200)), const Vec3(1, 0, 1));
    cam.dispose();
  });

  testWidgets('lookAt animates and settles', (tester) async {
    final cam = MorphixCamera();
    await tester.pumpWidget(
        _host(MorphixView(state: MorphixState.solved(), camera: cam)));
    cam.lookAt(const Vec3(0, -1, 0));
    await tester.pumpAndSettle();
    expect(cam.viewDirection.y, closeTo(-1, 1e-9)); // straight from below
    cam.dispose();
  });

  testWidgets('tap reports the slot of the front-most piece; drag does not',
      (tester) async {
    final cam = MorphixCamera();
    final state = sampleScrambleState();
    final taps = <Vec3>[];
    await tester.pumpWidget(_host(
        MorphixView(state: state, camera: cam, onTapSlot: taps.add)));

    final expected = _paintRegions(state, cam).regions.last;
    final origin = tester.getTopLeft(find.byType(MorphixView));
    await tester.tapAt(origin + expected.centroid);
    await tester.pump();
    expect(taps, [expected.slot]);

    // Tapping each of several front pieces returns its slot.
    final regions = _paintRegions(state, cam).regions;
    for (final r in regions.reversed.take(4)) {
      final p = r.centroid;
      final hit = _paintRegions(state, cam).slotAt(p);
      taps.clear();
      // (Wait out the double-tap window: a quick second tap resets the view.)
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tapAt(origin + p);
      await tester.pump();
      expect(taps, [hit]);
    }

    taps.clear();
    final yaw = cam.yaw;
    await tester.dragFrom(origin + const Offset(200, 200), const Offset(90, 0));
    await tester.pumpAndSettle();
    expect(taps, isEmpty);
    expect(cam.yaw, isNot(yaw));
    cam.dispose();
  });

  testWidgets('highlight and selected slots paint without error',
      (tester) async {
    final state = MorphixState.solved().applyAll(Move.parseSequence("R U'"));
    await tester.pumpWidget(_host(MorphixView(
      state: state,
      highlightSlots: {const Vec3(0, 1, 1), const Vec3(1, 1, 1)},
      selectedSlot: const Vec3(0, 0, 1),
      activeMove: Move.parse('F'),
      progress: 0.4,
    )));
    await tester.pump(const Duration(milliseconds: 300));
    // Change the sets: pulse restarts, then settles.
    await tester.pumpWidget(_host(MorphixView(
      state: state,
      highlightSlots: {const Vec3(-1, 0, 0)},
      selectedSlot: const Vec3(1, 1, 1),
    )));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('faces render in modelColour() of their model index',
      (tester) async {
    Future<Color> centrePixel(int face) async {
      final cam = MorphixCamera()..lookAt(faceNormals[face], animate: false);
      final rec = ui.PictureRecorder();
      MorphixPainter(state: MorphixState.solved(), camera: cam)
          .paint(ui.Canvas(rec), _size);
      final img = await rec.endRecording().toImage(400, 400);
      final data = (await img.toByteData())!;
      final o = (200 * 400 + 200) * 4;
      cam.dispose();
      return Color.fromARGB(data.getUint8(o + 3), data.getUint8(o),
          data.getUint8(o + 1), data.getUint8(o + 2));
    }

    await tester.runAsync(() async {
      for (final scheme in ColourScheme.all) {
        currentScheme.value = scheme;
        for (var i = 0; i < 4; i++) {
          final c = await centrePixel(i);
          expect(physicalColours[_nearestPhysical(c)], modelColour(i),
              reason: 'scheme ${scheme.id} face $i got $c');
        }
      }
      currentScheme.value = ColourScheme.standard;
    });
  });
}


void _cameraTests() {
  test('lookAt with up puts the up vector on top of the screen', () {
    final cam = MorphixCamera();
    for (final side in Side.values) {
      cam.lookAt(side.normal, up: side.netUp, animate: false);
      final d = cam.viewDirection, u = cam.upDirection;
      final n = side.normal, up = side.netUp;
      expect(d.x, closeTo(n.x, 1e-9));
      expect(d.y, closeTo(n.y, 1e-9));
      expect(d.z, closeTo(n.z, 1e-9));
      expect(u.x, closeTo(up.x, 1e-9));
      expect(u.y, closeTo(up.y, 1e-9));
      expect(u.z, closeTo(up.z, 1e-9));
    }
    cam.dispose();
  });

  test('yaw/pitch API stays compatible (roll-free views)', () {
    final cam = MorphixCamera(defaultYaw: 0.4, defaultPitch: -0.35);
    expect(cam.yaw, closeTo(0.4, 1e-9));
    expect(cam.pitch, closeTo(-0.35, 1e-9));
    cam.rotateBy(0.2, 0.1);
    expect(cam.yaw, closeTo(0.6, 1e-9));
    expect(cam.pitch, closeTo(-0.25, 1e-9));
    expect(cam.distanceTo(0.6, -0.25), closeTo(0, 1e-6));
    expect(cam.distanceTo(0.6 + math.pi / 2, -0.25), closeTo(math.pi / 2, 1e-6));
    cam.dispose();
  });

  testWidgets('trackball drags reach the bottom view and beyond (no clamp)',
      (tester) async {
    final cam = MorphixCamera(defaultYaw: 0, defaultPitch: 0);
    await tester.pumpWidget(
        _host(MorphixView(state: MorphixState.solved(), camera: cam)));
    final origin = tester.getTopLeft(find.byType(MorphixView));
    // Dragging up turns the bottom toward the viewer.
    final g = await tester.startGesture(origin + const Offset(200, 380));
    var lowest = 1.0;
    for (var i = 0; i < 60; i++) {
      await g.moveBy(const Offset(0, -5));
      await tester.pump(const Duration(milliseconds: 16));
      lowest = math.min(lowest, cam.viewDirection.y);
    }
    expect(lowest, closeTo(-1, 0.005)); // straight from below
    // ... and past the pole: the view flips over, no pitch clamp.
    expect(cam.viewDirection.y, greaterThan(-0.95));
    expect(cam.viewDirection.z, lessThan(0)); // now seen from the back
    await tester.pump(const Duration(milliseconds: 500));
    await g.up();
    await tester.pumpAndSettle();
    cam.dispose();
  });

  testWidgets('double-tap resets the view', (tester) async {
    final cam = MorphixCamera();
    await tester.pumpWidget(
        _host(MorphixView(state: MorphixState.solved(), camera: cam)));
    cam.lookAt(const Vec3(0, -1, 0), animate: false);
    final origin = tester.getTopLeft(find.byType(MorphixView));
    await tester.tapAt(origin + const Offset(200, 200));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(origin + const Offset(202, 201));
    await tester.pump();
    expect(cam.yaw, closeTo(cam.defaultYaw, 1e-9));
    expect(cam.pitch, closeTo(cam.defaultPitch, 1e-9));
    cam.dispose();
  });

  testWidgets('view buttons snap to diamonds and faces', (tester) async {
    final cam = MorphixCamera();
    await tester.pumpWidget(MaterialApp(home: _host(MorphixView(
        state: MorphixState.solved(), camera: cam, showViewButtons: true))));
    expect(find.byKey(const ValueKey('view-diamond-D')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('view-toggle')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('view-diamond-D')));
    await tester.pumpAndSettle();
    expect(cam.viewDirection.y, closeTo(-1, 1e-6));
    expect(cam.upDirection.z, closeTo(1, 1e-6)); // D's net-up: front edge
    await tester.tap(find.byKey(const ValueKey('view-face-2')));
    await tester.pumpAndSettle();
    final n = _unit(faceNormals[2]);
    expect(cam.viewDirection.x, closeTo(n.$1, 1e-6));
    expect(cam.viewDirection.y, closeTo(n.$2, 1e-6));
    expect(cam.viewDirection.z, closeTo(n.$3, 1e-6));
    await tester.tap(find.byKey(const ValueKey('view-reset')));
    await tester.pump();
    expect(cam.yaw, closeTo(cam.defaultYaw, 1e-9));
    // Each diamond shows its two colours.
    expect(MorphixViewButtons.diamondColours(Side.U), [1, 3]);
    for (final s in Side.values) {
      expect(MorphixViewButtons.diamondColours(s).length, 2);
    }
    cam.dispose();
  });
}

/// Unit vector of [v] for expectations.
(double, double, double) _unit(Vec3 v) {
  final l = math.sqrt((v.x * v.x + v.y * v.y + v.z * v.z).toDouble());
  return (v.x / l, v.y / l, v.z / l);
}
