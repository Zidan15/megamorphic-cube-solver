// A whole scan through the real screen: six photos of a scrambled layout B
// puzzle, held as the app guides, must come out as exactly that puzzle,
// including which way every wedge leans (the colours cannot show that).
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/assignment.dart';
import 'package:megamorphic_cube_solver/engine/colour_scheme.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/scramble.dart';
import 'package:megamorphic_cube_solver/scanner/scan_geometry.dart';
import 'package:megamorphic_cube_solver/scanner/scan_onboarding.dart';
import 'package:megamorphic_cube_solver/scanner/scan_screen.dart';
import 'package:megamorphic_cube_solver/ui/puzzle_palette.dart';

import 'synthetic_photos.dart';

const _seed = int.fromEnvironment('SEED', defaultValue: 4);

void main() {
  testWidgets('six guided photos give back the scrambled puzzle',
      (tester) async {
    const scheme = ColourScheme.mirrored;
    currentScheme.value = scheme;
    ScanOnboarding.seen = true;
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(() {
      tester.view.reset();
      currentScheme.value = ColourScheme.standard;
      ScanScreen.debugPickImage = null;
    });
    final rng = Random(_seed);
    final truth = MorphixState.solved().applyAll(randomScramble(rng));
    List<int>? stickers;
    var leans = const <Vec3, (int, double)>{};
    await tester.pumpWidget(MaterialApp(
      home: ScanScreen(
        onStickersReady: (s) => stickers = s,
        onWedgeLeans: (l) => leans = l,
      ),
    ));
    await tester.pump(const Duration(milliseconds: 200));
    for (final side in kScanOrder) {
      double u(double a) => (rng.nextDouble() * 2 - 1) * a;
      final photo = await tester.runAsync(() => renderPhoto(
            truth,
            side,
            PhotoSpec(
              roll: guidedRoll(truth, side, scheme) + u(0.12),
              yaw: u(0.1),
              pitch: u(0.1),
              zoom: 1 + u(0.1),
              seed: rng.nextInt(1 << 30),
            ),
            wantPng: true,
          ));
      ScanScreen.debugPickImage = () async => photo!.png;
      await tester.runAsync(() async {
        await tester.tap(find.byKey(ScanScreen.importKey));
        for (var i = 0;
            i < 800 && find.byKey(ScanScreen.seamsKey).evaluate().isEmpty;
            i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await tester.pump();
        }
      });
      expect(find.textContaining('diamond.'), findsWidgets, reason: side.name);
      await tester.tap(find.byKey(ScanScreen.useKey));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(stickers, isNotNull);
    final got =
        PuzzleAssignment.guessFromStickers(stickers!).withWedgeLeans(leans);
    final want = PuzzleAssignment.fromState(truth);
    final wrong = <String>[];
    var silent = 0;
    for (final p in MorphixState.homes) {
      final a = got.optionAt(p), b = want.optionAt(p);
      if (a.index == b.index) continue;
      final flagged = got.unsureSlots.contains(p);
      if (!flagged) silent++;
      wrong.add('${a.describe()}/${a.edgeFlip} for '
          '${b.describe()}/${b.edgeFlip} flagged $flagged');
    }
    // ignore: avoid_print
    print('FULL SCAN seed $_seed: ${26 - wrong.length}/26 right, '
        '$silent silent, valid ${got.validate((m) => '$m').isValid} $wrong');
    expect(wrong, isEmpty);
    expect(got.validate((m) => '$m').isValid, isTrue);
  }, timeout: const Timeout(Duration(minutes: 4)));
}
