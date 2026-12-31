import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/assignment.dart';
import 'package:megamorphic_cube_solver/engine/colour_scheme.dart';
import 'package:megamorphic_cube_solver/engine/cubie.dart' show allRotations;
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/scanner/photo_fit.dart';
import 'package:megamorphic_cube_solver/scanner/puzzle_detector.dart';
import 'package:megamorphic_cube_solver/scanner/recognition.dart';
import 'package:megamorphic_cube_solver/scanner/scan_onboarding.dart';
import 'package:megamorphic_cube_solver/scanner/scan_overlays.dart';
import 'package:megamorphic_cube_solver/scanner/scan_review.dart';
import 'package:megamorphic_cube_solver/scanner/scan_screen.dart';
import 'package:megamorphic_cube_solver/scanner/view_map.dart';

import 'synthetic_photos.dart';

Future<void> _openScan(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  ScanOnboarding.seen = true;
  await tester.pumpWidget(
    MaterialApp(theme: ThemeData.dark(), home: ScanScreen(onStickersReady: (_) {})),
  );
  await tester.pump(const Duration(milliseconds: 200));
}

Future<void> _waitForSeams(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (
      var i = 0;
      i < 600 && find.byKey(ScanScreen.seamsKey).evaluate().isEmpty;
      i++
    ) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      await tester.pump();
    }
  });
  await tester.pump(const Duration(milliseconds: 300));
}

/// Swaps two pieces by id in [state].
MorphixState _swapById(MorphixState state, int idA, int idB) {
  final ps = [...state.pieces];
  final i = ps.indexWhere((p) => p.id == idA);
  final j = ps.indexWhere((p) => p.id == idB);
  final a = ps[i], b = ps[j];
  final posA = a.position, posB = b.position;
  final rA = allRotations.firstWhere((r) => r.apply(b.home) == posA);
  final rB = allRotations.firstWhere((r) => r.apply(a.home) == posB);
  ps[i] = Piece(b.id, b.home, rA);
  ps[j] = Piece(a.id, a.home, rB);
  return MorphixState.fromPieces(ps);
}

class _FakeReading implements ViewReading {
  _FakeReading(this.classId, this.physicalColour, this.count);
  final int classId;
  final int physicalColour;
  final int count;

  @override
  void addVotes(Side side, int quarter, List<Int32List> votes) {
    votes[classId][physicalColour] += count;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test(
    'assembleStickers fills in an unread wedge class when duplicate flip '
    'patterns are deduplicated',
    () {
      final scheme = ColourScheme.standard;
      final edgeSlot = List.generate(AssignmentSlots.count, (s) => s)
          .firstWhere((s) => AssignmentSlots.kindOf(s) == SlotKind.edge);
      final targetSticker = AssignmentSlots.stickerIndices[edgeSlot].first;
      final edgeClass = ViewMap.classOfSticker[targetSticker];
      const physColour = 2;

      // Only 2 unanimous votes: raw classColours returns -1 (< minVotes 3),
      // while share[model(2)] == 1.0. With duplicate wedge flip patterns in
      // _slotTables, best == second == 0.0 and the sticker stays -1; with
      // deduplication, second - best == 1.0 >= 0.5 and it is filled in.
      final fake = _FakeReading(edgeClass, physColour, 2);
      final votes = [
        for (var i = 0; i < ViewMap.classes.length; i++) Int32List(4),
      ];
      fake.addVotes(Side.F, 0, votes);
      expect(classColours(votes)[edgeClass], -1);

      final assembled = assembleStickers([
        PlacedView(fake, Side.F, 0),
      ], scheme: scheme);
      expect(assembled[targetSticker], physColour);
    },
  );

  testWidgets('PhotoFitter never moves a piece out of a locked position', (
    tester,
  ) async {
    final truth = MorphixState.solved();
    final photo = await tester.runAsync(
      () => renderPhoto(truth, Side.F, const PhotoSpec()),
    );
    final det = detectPuzzle(photo!.image, workSize: 240)!;
    final reading = ViewReading.read(
      photo.image,
      det.quad,
      scheme: ColourScheme.standard,
    );

    // Pick two visible tip/face-corner positions on Side.F so swapping them
    // is strongly discouraged by the photo colours.
    final visibleTips = [
      for (final p in truth.pieces)
        if (p.kind == PieceKind.tip && p.position.dot(Side.F.normal) > 0) p,
    ];
    expect(visibleTips.length, greaterThanOrEqualTo(2));
    final a = visibleTips[0], b = visibleTips[1];
    final swapped = _swapById(truth, a.id, b.id);
    final lockedPos = a.position;
    final lockedPieceBefore = swapped.pieceAt(lockedPos)!;

    final fitter = PhotoFitter(reading, Side.F, 0);
    final (fitted, _) = fitter.fit(
      swapped,
      anyPiece: true,
      locked: {lockedPos},
    );
    final lockedPieceAfter = fitted.pieceAt(lockedPos)!;
    expect(lockedPieceAfter.id, lockedPieceBefore.id);
    expect(lockedPieceAfter.rot, lockedPieceBefore.rot);
    // Sanity: the swapped piece moved nowhere near the locked slot.
    expect({for (final p in fitted.pieces) p.id}.length, fitted.pieces.length);
  });

  testWidgets(
    'PhotoFitter never swaps non-middle diamonds, while keeping the middle '
    'diamond swappable for diamondMatches',
    (tester) async {
      final truth = MorphixState.solved();
      final photo = await tester.runAsync(
        () => renderPhoto(truth, Side.F, const PhotoSpec()),
      );
      final det = detectPuzzle(photo!.image, workSize: 240)!;
      final reading = ViewReading.read(
        photo.image,
        det.quad,
        scheme: ColourScheme.standard,
      );

      // Swap two side (non-middle) diamonds visible on Side.F.
      final sideDiamonds = [
        for (final p in truth.pieces)
          if (p.kind == PieceKind.center && p.position.dot(Side.F.normal) == 0)
            p,
      ];
      expect(sideDiamonds.length, 4);
      final dA = sideDiamonds[0], dB = sideDiamonds[1];
      final swapped = _swapById(truth, dA.id, dB.id);

      final fitter = PhotoFitter(reading, Side.F, 0);
      final (fitted, _) = fitter.fit(swapped, anyPiece: true);
      for (final d in sideDiamonds) {
        expect(
          fitted.pieceAt(d.position)!.id,
          swapped.pieceAt(d.position)!.id,
          reason: 'side diamond at ${d.position} must not be swapped',
        );
      }

      // On the same Side.F photo, fitting Side.U must still be able to swap
      // Side.U's middle diamond so diamondMatches reports false.
      final wrongFitter = PhotoFitter(reading, Side.U, 0);
      final (wrongState, _) = wrongFitter.fit(truth, anyPiece: true);
      expect(wrongFitter.diamondMatches(wrongState), isFalse);
    },
  );

  testWidgets('Retake while quad re-read is in flight clears Reading state', (
    tester,
  ) async {
    final truth = MorphixState.solved().applyAll(
      Move.parseSequence("R U' F2 L D'"),
    );
    final photo = await tester.runAsync(
      () => renderPhoto(truth, Side.B, const PhotoSpec(), wantPng: true),
    );
    ScanScreen.debugPickImage = () async => photo!.png;
    addTearDown(() => ScanScreen.debugPickImage = null);
    await _openScan(tester);
    await tester.tap(find.byKey(ScanScreen.importKey));
    await _waitForSeams(tester);

    // Open the quad editor, start a re-read via onChangeEnd, and immediately
    // tap Retake before the isolate finishes.
    await tester.tap(find.byKey(ScanScreen.adjustKey));
    await tester.pump();
    final editor = tester.widget<QuadEditor>(find.byType(QuadEditor));
    editor.onChangeEnd!(editor.quad);
    await tester.pump();
    await tester.tap(find.text('Retake'));
    await tester.pump();
    // Wait for any in-flight isolate read to complete.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Reading…'), findsNothing);
    expect(find.byKey(ScanScreen.shutterKey), findsOneWidget);
    expect(find.byType(ReadComparison), findsNothing);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets(
    'non-puzzle photo does not switch shot.side to a wrong diamond',
    (tester) async {
      // Encode a striped multi-colour PNG (not a puzzle diamond).
      final png = await tester.runAsync(() async {
        final rec = ui.PictureRecorder();
        final c = Canvas(rec);
        final colours = [
          const Color(0xFFD62828),
          const Color(0xFFF7B801),
          const Color(0xFF2A9D8F),
          const Color(0xFF1D4ED8),
        ];
        for (var i = 0; i < 16; i++) {
          c.drawRect(
            Rect.fromLTWH(0, i * 26.25, 320, 26.25),
            Paint()..color = colours[i % colours.length],
          );
        }
        final img = await rec.endRecording().toImage(320, 420);
        final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
        img.dispose();
        return bytes!.buffer.asUint8List();
      });
      ScanScreen.debugPickImage = () async => png;
      addTearDown(() => ScanScreen.debugPickImage = null);
      await _openScan(tester);
      await tester.tap(find.byKey(ScanScreen.importKey));
      await tester.runAsync(() async {
        for (
          var i = 0;
          i < 600 && find.byKey(ScanScreen.notDiamondKey).evaluate().isEmpty;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await tester.pump();
        }
      });
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(ScanScreen.notDiamondKey), findsOneWidget);
      // Must not claim a diamond or preselect any chip when it does not line up.
      expect(find.textContaining("That's the "), findsNothing);
      expect(find.byKey(const Key('scan-which-F')), findsNothing);
      expect(find.byKey(ScanScreen.useKey), findsNothing);

      // The user has the last word: use it anyway, after saying which
      // diamond it shows.
      await tester.tap(find.byKey(ScanScreen.useAnywayKey));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(ScanScreen.notDiamondKey), findsNothing);
      expect(find.byKey(const Key('scan-which-F')), findsOneWidget);
      expect(find.byKey(ScanScreen.useKey), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    },
  );

  testWidgets('_fixPiece keeps the chosen wedge flip in the model', (
    tester,
  ) async {
    final truth = MorphixState.solved().applyAll(
      Move.parseSequence("R U' F2 L D'"),
    );
    final photoB = await tester.runAsync(
      () => renderPhoto(truth, Side.B, const PhotoSpec(), wantPng: true),
    );
    ScanScreen.debugPickImage = () async => photoB!.png;
    addTearDown(() => ScanScreen.debugPickImage = null);

    await _openScan(tester);
    await tester.tap(find.byKey(ScanScreen.importKey));
    await _waitForSeams(tester);

    final rc = tester.widget<ReadComparison>(find.byType(ReadComparison));
    // Pick a visible edge whose current option is unflipped (0) so choosing
    // the flipped option (1) proves _fixPiece preserves the flip instead of
    // reverting to guessFromStickers' default edgeFlip == 0.
    final beforeAssign = PuzzleAssignment.fromState(rc.state);
    final slot = truth.pieces
        .firstWhere(
          (p) =>
              p.kind == PieceKind.edge &&
              p.position.dot(Side.B.normal) > 0 &&
              beforeAssign.optionAt(p.position).edgeFlip == 0,
        )
        .position;
    final slotIdx = AssignmentSlots.indexOf(slot);
    final beforeFlip = beforeAssign.optionAt(slot);
    final flippedOpt = AssignmentSlots.options[slotIdx].firstWhere(
      (o) =>
          o.pieceColours.single == beforeFlip.pieceColours.single &&
          o.edgeFlip == 1,
    );

    rc.onTapSlot!(slot);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final optFinder = find.byKey(Key('scan-fix-option-${flippedOpt.index}'));
    await tester.ensureVisible(optFinder);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(optFinder);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await _waitForSeams(tester);

    final afterRc = tester.widget<ReadComparison>(find.byType(ReadComparison));
    final afterOpt = PuzzleAssignment.fromState(afterRc.state).optionAt(slot);
    expect(afterOpt.edgeFlip, 1);

    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('"What was read" stays on screen after fixing pieces',
      (tester) async {
    final truth = MorphixState.solved().applyAll(
      Move.parseSequence("R U' F2 L D'"),
    );
    final photoB = await tester.runAsync(
      () => renderPhoto(truth, Side.B, const PhotoSpec(), wantPng: true),
    );
    ScanScreen.debugPickImage = () async => photoB!.png;
    addTearDown(() => ScanScreen.debugPickImage = null);
    await _openScan(tester);
    await tester.tap(find.byKey(ScanScreen.importKey));
    await _waitForSeams(tester);

    // Put a tip in every front corner: more surface than a real puzzle has.
    for (final slot in MorphixState.homes) {
      if (slot.nonZero != 3 || slot.dot(Side.B.normal) != 1) continue;
      final tip = PuzzleAssignment.candidatesFor(slot)
          .firstWhere((o) => o.pieceColours.length == 3);
      tester
          .widget<ReadComparison>(find.byType(ReadComparison))
          .onTapSlot!(slot);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final option = find.byKey(Key('scan-fix-option-${tip.index}'));
      await tester.ensureVisible(option);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tap(option);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await _waitForSeams(tester);
      expect(tester.takeException(), isNull);
    }
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('corrections land on the right stickers of a turned photo',
      (tester) async {
    final truth = MorphixState.solved().applyAll(
      Move.parseSequence("R U' F2 L D' B"),
    );
    for (var k = 0; k < 4; k++) {
      final photo = await tester.runAsync(
        () => renderPhoto(truth, Side.F, PhotoSpec(roll: k * math.pi / 2)),
      );
      final reading = ViewReading.read(
        photo!.image,
        detectPuzzle(photo.image, workSize: 240)!.quad,
        scheme: ColourScheme.standard,
      );
      final asSeen = assembleStickers([PlacedView(reading, Side.F, 0)]);
      var matching = 0;
      for (var q = 0; q < 4; q++) {
        var right = 0, total = 0;
        for (var i = 0; i < 36; i++) {
          final s = Side.F.index * 36 + i;
          if (asSeen[s] < 0) continue;
          total++;
          if (truth.stickers[turnedSticker(s, Side.F, q)] == asSeen[s]) right++;
        }
        final votes = assembleStickers([PlacedView(reading, Side.F, q)]);
        var direct = 0, known = 0;
        for (var s = Side.F.index * 36; s < (Side.F.index + 1) * 36; s++) {
          if (votes[s] < 0) continue;
          known++;
          if (votes[s] == truth.stickers[s]) direct++;
        }
        // The quarter turn that reads the photo right is also the one that
        // moves the corrections to the right place.
        if (direct / known > 0.9) {
          matching++;
          expect(right / total, greaterThan(0.9), reason: 'roll $k quarter $q');
        }
      }
      expect(matching, 1, reason: 'roll $k');
    }
  });
}
