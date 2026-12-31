import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/colour_scheme.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/scanner/scan_onboarding.dart';
import 'package:megamorphic_cube_solver/scanner/scan_overlays.dart';
import 'package:megamorphic_cube_solver/scanner/scan_review.dart';
import 'package:megamorphic_cube_solver/scanner/scan_screen.dart';
import 'package:megamorphic_cube_solver/ui/puzzle_palette.dart';

import 'synthetic_photos.dart';

Future<void> _screenshot(WidgetTester tester, String name) async {
  await tester.runAsync(() async {
    final b = tester.renderObject<RenderRepaintBoundary>(find.byKey(_shotKey));
    final img = await b.toImage(pixelRatio: 2.75);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    File('build/review/$name.png')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

const _shotKey = Key('scan-test-shot');
const _saveShots = bool.fromEnvironment('SAVE_REVIEW');

Future<void> _open(WidgetTester tester, void Function(List<int>) onReady,
    {bool skipIntro = true}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(RepaintBoundary(
      key: _shotKey,
      child: MaterialApp(
          theme: ThemeData.dark(),
          home: ScanScreen(onStickersReady: onReady))));
  await tester.pump(const Duration(milliseconds: 200));
  if (skipIntro && find.byKey(ScanOnboarding.skipKey).evaluate().isNotEmpty) {
    await tester.tap(find.byKey(ScanOnboarding.skipKey));
    await tester.pump(const Duration(milliseconds: 200));
  }
}

void main() {
  setUp(() => ScanOnboarding.seen = false);

  testWidgets('first run shows the 3-panel explainer with the piece names',
      (tester) async {
    await _open(tester, (_) {}, skipIntro: false);
    expect(find.text('Meet the pieces'), findsOneWidget);
    for (final l in ['Tips', 'Diamonds', 'Face centres', 'Wedges']) {
      expect(find.text(l), findsOneWidget);
    }
    await tester.tap(find.text('Wedges'));
    await tester.pump();
    expect(find.textContaining('12 one-colour pieces'), findsOneWidget);
    await tester.tap(find.byKey(ScanOnboarding.nextKey));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('It turns around the diamonds'), findsOneWidget);
    await tester.tap(find.byKey(ScanOnboarding.nextKey));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.textContaining('The photo takes itself'),
        findsOneWidget);
    await tester.tap(find.text('Start scanning'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(ScanOnboarding.seen, isTrue);
    expect(find.text('Photo 1/6'), findsOneWidget);
  });

  testWidgets('shows one short instruction + pose guide; manual editing is '
      'in the menu and hands over unknown stickers', (tester) async {
    List<int>? got;
    await _open(tester, (s) => got = s);
    expect(find.text('Find the Red/Blue diamond'),
        findsOneWidget);
    expect(find.textContaining('Red on the left, Blue on the right'), findsOneWidget);
    expect(find.byType(HoldPicture), findsOneWidget);
    expect(find.text('Photo 1/6'), findsOneWidget);
    if (_saveShots) await _screenshot(tester, 'live');

    await tester.tap(find.byKey(ScanScreen.menuKey));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.byKey(ScanScreen.skipToManualKey));
    await tester.pump();
    expect(got, isNotNull);
    expect(got!.length, StickerIndex.total);
    expect(got, everyElement(-1));
  });

  testWidgets('skipping walks the guided turns and finishes with unknowns',
      (tester) async {
    List<int>? got;
    await _open(tester, (s) => got = s);
    final expected = [
      // Nothing was photographed, so never "the opposite side".
      'Find the Yellow/Green diamond',
      'Find the Blue/Green diamond',
      'Find the Yellow/Red diamond',
      'Find the Red/Green diamond',
      'Find the Yellow/Blue diamond',
    ];
    for (var i = 0; i < 6; i++) {
      expect(got, isNull);
      await tester.tap(find.byKey(ScanScreen.skipKey));
      await tester.pump(const Duration(milliseconds: 50));
      if (i < 5) {
        expect(find.text(expected[i]), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 1500));
      }
    }
    expect(
      find.text('You will have to set those pieces by hand.'),
      findsOneWidget,
    );
    expect(find.text('6 diamonds not scanned'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Keep scanning'), findsOneWidget);
    await tester.tap(find.byKey(ScanScreen.finishAnywayKey));
    await tester.pump();
    expect(got, isNotNull);
    expect(got, everyElement(-1));
  });

  testWidgets('an imported photo is recognised and saved where it belongs',
      (tester) async {
    List<int>? got;
    final truth = MorphixState.solved()
        .applyAll(Move.parseSequence("R U' F2 L D'"));
    final photo = await tester.runAsync(() =>
        renderPhoto(truth, Side.B, const PhotoSpec(), wantPng: true));
    ScanScreen.debugPickImage = () async => photo!.png;
    addTearDown(() => ScanScreen.debugPickImage = null);
    await _open(tester, (s) => got = s);
    // The guide asks for Red/Blue first; the user imports the Yellow/Green
    // photo instead.
    await tester.runAsync(() async {
      await tester.tap(find.byKey(ScanScreen.importKey));
      for (var i = 0;
          i < 600 && find.byKey(ScanScreen.seamsKey).evaluate().isEmpty;
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await tester.pump();
      }
    });
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('This is the Yellow/Green diamond'),
        findsOneWidget);
    // One question over two real-looking pictures, no triangle grid.
    expect(find.text('Do these look the same?'), findsOneWidget);
    // The seams were lined up with the photo.
    expect(find.byKey(ScanScreen.seamsKey), findsOneWidget);
    expect(find.byType(ReadComparison), findsOneWidget);
    expect(find.byType(QuadEditor), findsNothing);
    expect(find.textContaining('small in this photo'), findsNothing);
    if (_saveShots) await _screenshot(tester, 'review');
    // "No" tells a new user what to do, until a piece is tapped and changed.
    const tapIt = 'Tap it in the picture on the right, then pick the right one.';
    expect(find.text(tapIt), findsNothing);
    await tester.tap(find.byKey(ScanScreen.differentKey));
    await tester.pump();
    expect(find.text(tapIt), findsOneWidget);
    await tester.tap(find.byKey(ReadComparison.renderKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Which piece is this?'), findsOneWidget);
    final options = find.byWidgetPredicate((w) =>
        w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('scan-fix-option-'));
    await tester.tap(options.first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(tapIt), findsNothing);
    await tester.runAsync(() async {
      for (var i = 0;
          i < 600 &&
              find.textContaining('Changed. Is everything').evaluate().isEmpty;
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await tester.pump();
      }
    });
    expect(find.textContaining('Changed. Is everything'), findsOneWidget);
    await tester.tap(find.byKey(ScanScreen.adjustKey));
    await tester.pump();
    expect(find.byType(QuadEditor), findsOneWidget);
    await tester.tap(find.byKey(ScanScreen.adjustKey));
    await tester.pump();
    await tester.tap(find.byKey(ScanScreen.useKey));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Saved as the Yellow/Green diamond.'), findsOneWidget);
    // Still asking for Red/Blue, which is opposite the one just saved.
    expect(find.text('Now the opposite side:\nRed/Blue'),
        findsOneWidget);
    await tester.tap(find.byKey(ScanScreen.finishKey));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text('You will have to set those pieces by hand.'),
      findsOneWidget,
    );
    expect(find.text('5 diamonds not scanned'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Keep scanning'), findsOneWidget);
    await tester.tap(find.byKey(ScanScreen.finishAnywayKey));
    await tester.pump();
    expect(got, isNotNull);
    final want = ColourScheme.standard.listToModel(truth.stickers);
    // The Yellow/Green diamond's own triangles were read from the photo.
    var right = 0, known = 0;
    for (var k = 0; k < 36; k++) {
      final i = Side.B.index * 36 + k;
      if (got![i] >= 0) {
        known++;
        if (got![i] == want[i]) right++;
      }
    }
    expect(known, greaterThan(20));
    // A few triangles of this diamond are only visible from other diamonds
    // (filled in by a piece-level guess), so allow a little slack.
    expect(right / known, greaterThan(0.85));
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('overflow menu changes colour layout and confirms before mixing photos',
      (tester) async {
    currentScheme.value = ColourScheme.standard;
    addTearDown(() => currentScheme.value = ColourScheme.standard);

    final truth = MorphixState.solved()
        .applyAll(Move.parseSequence("R U' F2 L D'"));
    final photo = await tester.runAsync(() =>
        renderPhoto(truth, Side.F, const PhotoSpec(), wantPng: true));
    ScanScreen.debugPickImage = () async => photo!.png;
    addTearDown(() => ScanScreen.debugPickImage = null);

    await _open(tester, (_) {});
    // Menu shows Colour layout: A (change). With no photos, switching is immediate.
    await tester.tap(find.byKey(ScanScreen.menuKey));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Colour layout: A (change)'), findsOneWidget);
    await tester.tap(find.byKey(ScanScreen.layoutMenuKey));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.byKey(const ValueKey('layout-B')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(currentScheme.value, ColourScheme.mirrored);
    expect(find.byKey(const ValueKey('layout-restart-dialog')), findsNothing);

    // Import & save one photo under Layout B.
    await tester.runAsync(() async {
      await tester.tap(find.byKey(ScanScreen.importKey));
      for (var i = 0;
          i < 600 &&
              find.byKey(ScanScreen.seamsKey).evaluate().isEmpty &&
              find.byKey(ScanScreen.notDiamondKey).evaluate().isEmpty;
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await tester.pump();
      }
    });
    await tester.pump(const Duration(milliseconds: 200));
    // Pick a diamond if unsure so we can save the photo.
    if (find.byKey(const Key('scan-which-F')).evaluate().isNotEmpty) {
      await tester.tap(find.byKey(const Key('scan-which-F')));
      await tester.runAsync(() async {
        for (var i = 0;
            i < 600 && find.byKey(ScanScreen.seamsKey).evaluate().isEmpty;
            i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await tester.pump();
        }
      });
    }
    // Switching layout now must ask to start over.
    await tester.tap(find.byKey(ScanScreen.menuKey));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Colour layout: B (change)'), findsOneWidget);
    await tester.tap(find.byKey(ScanScreen.layoutMenuKey));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.byKey(const ValueKey('layout-A')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byKey(const ValueKey('layout-restart-dialog')), findsOneWidget);
    // Keep Layout B cancels and keeps current photo.
    await tester.tap(find.byKey(const ValueKey('layout-restart-keep')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(currentScheme.value, ColourScheme.mirrored);
    expect(find.text('Check photo'), findsOneWidget);

    // Confirm Start over clears photos and switches to Layout A.
    await tester.tap(find.byKey(ScanScreen.menuKey));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.byKey(ScanScreen.layoutMenuKey));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.byKey(const ValueKey('layout-A')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.byKey(const ValueKey('layout-restart-confirm')));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(currentScheme.value, ColourScheme.standard);
    expect(find.text('Photo 1/6'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });
}
