import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/colour_scheme.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/scanner/scan_onboarding.dart';
import 'package:megamorphic_cube_solver/scanner/scan_overlays.dart';
import 'package:megamorphic_cube_solver/scanner/scan_screen.dart';
import 'package:megamorphic_cube_solver/ui/puzzle_palette.dart';
import 'package:megamorphic_cube_solver/visualizer/morphix_painter.dart';

/// A plain picture of [side], as PNG bytes.
Future<Uint8List> _picture(Side side, {double w = 480, double h = 640}) async {
  final state =
      MorphixState.solved().applyAll(Move.parseSequence("R U' F2 L D'"));
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec)
    ..drawRect(
        Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xFF131313));
  final r = side.netRight, u = side.netUp, n = side.normal;
  final g = Mat3([r.x, r.y, r.z, u.x, u.y, u.z, n.x, n.y, n.z]);
  final cam = MorphixCamera(defaultYaw: 0, defaultPitch: 0);
  MorphixPainter(
    state: MorphixState.fromPieces(
        [for (final p in state.pieces) Piece(p.id, p.home, g * p.rot)]),
    camera: cam,
    showArrow: false,
  ).paint(canvas, Size(w, h));
  cam.dispose();
  final img = await rec.endRecording().toImage(w.toInt(), h.toInt());
  final png = (await img.toByteData(format: ui.ImageByteFormat.png))!;
  img.dispose();
  return png.buffer.asUint8List();
}

Future<void> _import(WidgetTester tester, Side side,
    {double w = 480, double h = 640}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  ScanOnboarding.seen = true;
  final png = await tester.runAsync(() => _picture(side, w: w, h: h));
  ScanScreen.debugPickImage = () async => png;
  await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(), home: ScanScreen(onStickersReady: (_) {})));
  await tester.pump(const Duration(milliseconds: 200));
  await tester.runAsync(() async {
    await tester.tap(find.byKey(ScanScreen.importKey));
    for (var i = 0;
        i < 600 && find.byKey(ScanScreen.seamsKey).evaluate().isEmpty;
        i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      await tester.pump();
    }
  });
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {
  tearDown(() {
    currentScheme.value = ColourScheme.standard;
    ScanScreen.debugPickImage = null;
  });

  Future<void> tap(WidgetTester tester, Key key) async {
    await tester.tap(find.byKey(key));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));
  }

  testWidgets('changing the layout forgets the last side', (tester) async {
    await _import(tester, Side.B);
    await tap(tester, ScanScreen.useKey);
    await tap(tester, ScanScreen.menuKey);
    await tap(tester, ScanScreen.layoutMenuKey);
    await tap(tester, const ValueKey('layout-B'));
    await tap(tester, const ValueKey('layout-restart-confirm'));
    expect(find.text('Photo 1/6'), findsOneWidget);
    expect(find.textContaining('Now the opposite side'), findsNothing);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a corner dragged too far goes back', (tester) async {
    await _import(tester, Side.F);
    await tap(tester, ScanScreen.adjustKey);
    final a = tester.getCenter(find.byKey(QuadEditor.handleKey(0)));
    final c = tester.getCenter(find.byKey(QuadEditor.handleKey(2)));
    await tester.dragFrom(a, (c - a) * 1.15);
    await tester.pump(const Duration(milliseconds: 300));
    final now = tester.getCenter(find.byKey(QuadEditor.handleKey(0)));
    expect((now - a).distance, lessThan(1));
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a very large photo keeps its shape', (tester) async {
    await _import(tester, Side.F, w: 2400, h: 3200);
    expect(find.byKey(ScanScreen.seamsKey), findsOneWidget);
    await tap(tester, ScanScreen.adjustKey);
    final photo = tester.widget<QuadEditor>(find.byType(QuadEditor)).image;
    expect(photo.width, 540);
    expect(photo.height, 720);
    await tester.pump(const Duration(seconds: 4));
  });
}
