import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/assignment.dart';
import 'package:megamorphic_cube_solver/engine/colour_scheme.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/scanner/homography.dart';
import 'package:megamorphic_cube_solver/scanner/photo_fit.dart';
import 'package:megamorphic_cube_solver/scanner/puzzle_detector.dart';
import 'package:megamorphic_cube_solver/scanner/recognition.dart';
import 'package:megamorphic_cube_solver/scanner/scan_image.dart';
import 'package:megamorphic_cube_solver/scanner/scan_onboarding.dart';
import 'package:megamorphic_cube_solver/scanner/scan_review.dart';
import 'package:megamorphic_cube_solver/scanner/scan_screen.dart';

import 'synthetic_photos.dart';

Future<ScanImage> _renderToScanImage(
  int w,
  int h,
  void Function(Canvas c, Size size) draw,
) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  draw(c, Size(w.toDouble(), h.toDouble()));
  final img = await rec.endRecording().toImage(w, h);
  final data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  img.dispose();
  return ScanImage.fromRgba(data.buffer.asUint8List(), w, h);
}

ScanImage _cropTopHalf(ScanImage src) {
  final y0 = (src.height * 0.45).round();
  final nh = src.height - y0;
  final out = Uint8List(src.width * nh * 3);
  out.setRange(0, out.length, src.rgb, y0 * src.width * 3);
  return ScanImage(src.width, nh, out);
}

PhotoQuality _runPipeline(ScanImage img, {ColourScheme scheme = ColourScheme.standard}) {
  final det = detectPuzzle(img, workSize: 240);
  final quad = (det != null && det.areaFraction > 0.03)
      ? det.quad
      : Quad.square(img.width / 2, img.height / 2, 0.3 * math.min(img.width, img.height));
  final reading = ViewReading.read(img, quad, scheme: scheme);
  final g = reading.identify(scheme);
  final side0 = g.isSure ? g.side! : Side.F;
  final sides = <Side>[
    side0,
    if (!g.isSure)
      for (final s in reading.rankedSides().take(3))
        if (s != side0) s,
  ];
  final cands = [
    for (final s in sides)
      (
        s,
        0,
        PuzzleAssignment.guessFromStickers(
          scheme.listToModel(assembleStickers([PlacedView(reading, s, 0)], scheme: scheme)),
        ).toMorphixState(),
      ),
  ];
  final fit = fitBestSide(reading, cands, scheme: scheme);
  return assessPhotoQuality(
    img,
    quad,
    reading,
    fit.state,
    fit.side,
    0,
    fit.pose,
    fit.score,
    identifySure: g.isSure,
    scheme: scheme,
  );
}

Future<void> _waitForReview(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (var i = 0;
        i < 600 &&
            find.byKey(ScanScreen.seamsKey).evaluate().isEmpty &&
            find.byKey(ScanScreen.notDiamondKey).evaluate().isEmpty;
        i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      await tester.pump();
    }
  });
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUp(() => ScanOnboarding.seen = true);

  group('confidence gating (synthetic only)', () {
    testWidgets('clean synthetic diamond photo is sure', (tester) async {
      final truth = MorphixState.solved().applyAll(Move.parseSequence("R U' F2 L D'"));
      final photo = (await tester.runAsync(
        () => renderPhoto(truth, Side.F, const PhotoSpec()),
      ))!;
      final q = _runPipeline(photo.image);
      expect(q.verdict, ReadVerdict.sure);
    });

    testWidgets('single-colour solved face does not line up', (tester) async {
      final img = (await tester.runAsync(() => _renderToScanImage(360, 360, (c, s) {
            c.drawRect(Offset.zero & s, Paint()..color = Colors.white);
            final tri = Path()
              ..moveTo(s.width * 0.5, s.height * 0.1)
              ..lineTo(s.width * 0.12, s.height * 0.85)
              ..lineTo(s.width * 0.88, s.height * 0.85)
              ..close();
            c.drawPath(tri, Paint()..color = const Color(0xFFFFE21F));
          })))!;
      final q = _runPipeline(img);
      expect(q.verdict, ReadVerdict.doesNotLineUp);
    });

    testWidgets('cropped synthetic puzzle touching edge does not line up', (tester) async {
      final truth = MorphixState.solved().applyAll(Move.parseSequence("R U' F2 L"));
      final photo = (await tester.runAsync(
        () => renderPhoto(truth, Side.B, const PhotoSpec(zoom: 1.15)),
      ))!;
      final cropped = _cropTopHalf(photo.image);
      final q = _runPipeline(cropped);
      expect(q.verdict, ReadVerdict.doesNotLineUp);
    });

    testWidgets('Pyraminx-like orange/green triangle does not line up', (tester) async {
      final img = (await tester.runAsync(() => _renderToScanImage(360, 360, (c, s) {
            c.drawRect(Offset.zero & s, Paint()..color = const Color(0xFF9C8D6E));
            final top = Offset(s.width * 0.52, s.height * 0.08);
            final bl = Offset(s.width * 0.08, s.height * 0.72);
            final bm = Offset(s.width * 0.62, s.height * 0.88);
            final br = Offset(s.width * 0.86, s.height * 0.68);
            // Black Pyraminx body behind 3x3 triangular stickers per face.
            c.drawPath(
              Path()
                ..moveTo(top.dx, top.dy)
                ..lineTo(bl.dx, bl.dy)
                ..lineTo(bm.dx, bm.dy)
                ..lineTo(br.dx, br.dy)
                ..close(),
              Paint()..color = const Color(0xFF141414),
            );
            Offset bilerp(Offset a, Offset b, Offset d, double u, double v) =>
                a + (b - a) * u + (d - a) * v;
            void drawFace(Offset a, Offset b, Offset d, Color col) {
              const rows = 3;
              for (var r = 0; r < rows; r++) {
                for (var k = 0; k <= r; k++) {
                  final p0 = bilerp(a, b, d, (r + 0.14) / rows, (k + 0.14) / rows);
                  final p1 = bilerp(a, b, d, (r + 0.86) / rows, (k + 0.14) / rows);
                  final p2 = bilerp(a, b, d, (r + 0.86) / rows, (k + 0.86) / rows);
                  c.drawPath(
                    Path()
                      ..moveTo(p0.dx, p0.dy)
                      ..lineTo(p1.dx, p1.dy)
                      ..lineTo(p2.dx, p2.dy)
                      ..close(),
                    Paint()..color = col,
                  );
                }
              }
            }
            drawFace(top, bl, bm, const Color(0xFFFF6E1A));
            drawFace(top, bm, br, const Color(0xFF1ED62B));
          })))!;
      final q = _runPipeline(img);
      expect(q.verdict, ReadVerdict.doesNotLineUp);
    });

    testWidgets('flat hand-like skin image does not line up', (tester) async {
      final img = (await tester.runAsync(() => _renderToScanImage(320, 420, (c, s) {
            c.drawRect(Offset.zero & s, Paint()..color = const Color(0xFF161616));
            c.drawRRect(
              RRect.fromRectAndRadius(
                Rect.fromLTWH(40, 40, 180, 340),
                const Radius.circular(60),
              ),
              Paint()..color = const Color(0xFFC89B7B),
            );
          })))!;
      final q = _runPipeline(img);
      expect(q.verdict, ReadVerdict.doesNotLineUp);
    });
  });

  group('camera permission and onboarding order', () {
    testWidgets('camera permission waits until onboarding closes and asks once on deny',
        (tester) async {
      const channel = MethodChannel('flutter.baseflow.com/permissions/methods');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var statusCalls = 0;
      var requestCalls = 0;

      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'checkPermissionStatus') {
          statusCalls++;
          return 0; // denied
        }
        if (call.method == 'requestPermissions') {
          requestCalls++;
          return <int, int>{1: 0}; // Permission.camera.value == 1, denied
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      ScanOnboarding.seen = false;
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(theme: ThemeData.dark(), home: ScanScreen(onStickersReady: (_) {})),
      );
      await tester.pump(const Duration(milliseconds: 200));

      // Camera must NOT be requested while onboarding is visible.
      expect(requestCalls, 0);
      expect(statusCalls, 0);

      // Dismiss onboarding -> asks ONCE, gets denied -> shows Open settings, Import, manual.
      await tester.tap(find.byKey(ScanOnboarding.skipKey));
      await tester.pump(const Duration(milliseconds: 300));
      expect(requestCalls, 1);

      // Simulate app pause & resume while denied: must NOT re-prompt.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 300));
      expect(requestCalls, 1);

      expect(find.text('The app needs your camera'), findsOneWidget);
      expect(find.text('Open settings'), findsOneWidget);
      expect(find.text('Import photo'), findsOneWidget);
      expect(find.text('Set up pieces in 3D'), findsOneWidget);
      // Must not say "Looking for the puzzle…" and Import must appear once only.
      expect(find.text('Looking for the puzzle…'), findsNothing);
      expect(find.byKey(ScanScreen.importKey), findsOneWidget);
      expect(find.bySemanticsLabel('Take photo'), findsOneWidget);
      // No indeterminate loading spinner (shutter progress ring has value != null).
      final indeterminate = find.byWidgetPredicate(
        (w) => w is CircularProgressIndicator && w.value == null,
      );
      expect(indeterminate, findsNothing);
    });

    testWidgets('onboarding page 3 is visually distinct from page 2', (tester) async {
      ScanOnboarding.seen = false;
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(theme: ThemeData.dark(), home: ScanOnboarding(onDone: () {})),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(find.byKey(ScanOnboarding.nextKey));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('It turns around the diamonds'), findsOneWidget);
      expect(find.text('Red/Blue diamond'), findsOneWidget);

      await tester.tap(find.byKey(ScanOnboarding.nextKey));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('One photo per diamond'), findsOneWidget);
      expect(find.text('Red on the left, Blue on the right'), findsOneWidget);
    });
  });

  group('navigation and dialogs', () {
    testWidgets('Back on Check photo returns to camera; Back with saved photo asks first',
        (tester) async {
      final truth = MorphixState.solved().applyAll(Move.parseSequence("R U' F2 L D'"));
      final photo = (await tester.runAsync(
        () => renderPhoto(truth, Side.F, const PhotoSpec(), wantPng: true),
      ))!;
      ScanScreen.debugPickImage = () async => photo.png;
      addTearDown(() => ScanScreen.debugPickImage = null);

      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () => Navigator.push(
                  ctx,
                  MaterialPageRoute(
                    builder: (_) => ScanScreen(onStickersReady: (_) {}),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Import photo -> opens Check photo.
      await tester.tap(find.byKey(ScanScreen.importKey));
      await _waitForReview(tester);
      expect(find.text('Check photo'), findsOneWidget);

      // Back on Check photo returns to camera.
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Photo 1/6'), findsOneWidget);
      expect(find.text('Open'), findsNothing);

      // Import & save 1 photo, then press Back -> must ask before discarding.
      await tester.tap(find.byKey(ScanScreen.importKey));
      await _waitForReview(tester);
      await tester.tap(find.byKey(ScanScreen.useKey));
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Photo 2/6'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Discard 1 saved photo?'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Keep scanning'), findsOneWidget);

      // Keep scanning keeps user in ScanScreen.
      await tester.tap(find.text('Keep scanning'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Photo 2/6'), findsOneWidget);

      // Discard pops back to caller.
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Discard'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Open'), findsOneWidget);
    });

    testWidgets('skipping last photo shows missing-sides dialog and Keep scanning stays',
        (tester) async {
      List<int>? got;
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(theme: ThemeData.dark(), home: ScanScreen(onStickersReady: (s) => got = s)),
      );
      await tester.pump(const Duration(milliseconds: 200));
      for (var i = 0; i < 6; i++) {
        await tester.tap(find.byKey(ScanScreen.skipKey));
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(
        find.text('You will have to set those pieces by hand.'),
        findsOneWidget,
      );
      expect(find.text('6 diamonds not scanned'), findsOneWidget);
      expect(got, isNull);
      await tester.tap(find.widgetWithText(FilledButton, 'Keep scanning'));
      await tester.pump();
      expect(got, isNull);
      expect(find.text('Photo 1/6'), findsOneWidget);
    });

    testWidgets('Check photo shows only Checking message until verdict is known', (tester) async {
      final truth = MorphixState.solved().applyAll(Move.parseSequence("R U' F2 L D'"));
      final photo = (await tester.runAsync(
        () => renderPhoto(truth, Side.F, const PhotoSpec(), wantPng: true),
      ))!;
      ScanScreen.debugPickImage = () async => photo.png;
      addTearDown(() => ScanScreen.debugPickImage = null);

      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(theme: ThemeData.dark(), home: ScanScreen(onStickersReady: (_) {})),
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.byKey(ScanScreen.importKey));
      await tester.runAsync(() async {
        for (var i = 0;
            i < 200 && find.text('Check photo').evaluate().isEmpty;
            i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
      });
      await tester.pump();
      // While checking, no diamond question and no preview thumbnail.
      expect(find.byKey(ScanScreen.checkingKey), findsOneWidget);
      expect(find.text('Checking the photo…'), findsOneWidget);
      expect(find.text('Which diamond points at you?'), findsNothing);
      expect(find.byType(ReadComparison), findsNothing);
      expect(find.byKey(const Key('scan-which-F')), findsNothing);
      // Spinner stays centered on the photo.
      final spinner = find.byType(CircularProgressIndicator);
      if (spinner.evaluate().isNotEmpty) {
        final center = tester.getCenter(spinner.first);
        final screenW = 1080 / 2.75;
        expect((center.dx - screenW / 2).abs(), lessThan(40));
      }
      await _waitForReview(tester);
      expect(find.byKey(ScanScreen.checkingKey), findsNothing);
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
