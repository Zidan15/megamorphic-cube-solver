import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/assignment.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/scramble.dart';


bool sameList(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// World normal of each edge's coloured face, by slot (= its wedge shape).
Map<Vec3, Vec3> edgeTilts(MorphixState s) => {
      for (final p in s.pieces)
        if (p.kind == PieceKind.edge)
          p.position: p.rot.apply(faceNormals[pieceColoursOf(p.id).single])
    };

SlotOption flippedOf(PuzzleAssignment a, Vec3 slot) {
  final cur = a.optionAt(slot);
  return PuzzleAssignment.candidatesFor(slot).firstWhere((o) =>
      o.pieceColours.single == cur.pieceColours.single && o.edgeFlip != cur.edgeFlip);
}

void main() {
  test('option counts are distinct in appearance', () {
    for (var s = 0; s < AssignmentSlots.count; s++) {
      final opts = PuzzleAssignment.optionsForIndex(s);
      final expected = switch (AssignmentSlots.kindOf(s)) {
        SlotKind.corner => 16, // 4 tips x 3 + 4 face-corners
        SlotKind.edge => 8, // 4 colours x 2 wedge tilts
        SlotKind.centre => 4,
      };
      expect(opts.length, expected, reason: 'slot ${MorphixState.homes[s]}');
      final keys = opts.map((o) => '${o.pattern.join()}/${o.edgeFlip}').toSet();
      expect(keys.length, opts.length);
      for (final o in opts) {
        expect(o.rot.apply(o.home), MorphixState.homes[s]);
      }
    }
  });

  test('solved assignment is solved and valid', () {
    final a = PuzzleAssignment.solved();
    expect(a.toMorphixState().isExactlySolved, true);
    final r = a.validate();
    expect(r.isValid, true, reason: '${r.issues}');
    expect(r.state!.isVisuallySolved, true);
  });

  test('round trip from random scrambled states', () {
    final rng = Random(7);
    for (var k = 0; k < 30; k++) {
      final s = MorphixState.solved().applyAll(randomScramble(rng));
      final a = PuzzleAssignment.fromState(s);
      expect(sameList(a.stickers, s.stickers), true);
      expect(sameList(a.toMorphixState().stickers, s.stickers), true);
      final r = a.validate();
      expect(r.isValid, true, reason: '${r.issues}');
      expect(sameList(r.state!.stickers, s.stickers), true);
      expect(edgeTilts(r.state!), edgeTilts(s)); // real wedge shapes kept
      expect(a.uncertainSlots, isEmpty);
    }
  });

  test('guessFromStickers with exact stickers reproduces the visual state', () {
    final rng = Random(11);
    for (var k = 0; k < 20; k++) {
      final s = MorphixState.solved().applyAll(randomScramble(rng));
      final a = PuzzleAssignment.guessFromStickers(s.stickers);
      expect(sameList(a.stickers, s.stickers), true);
      expect(a.uncertainSlots, isEmpty);
      expect(a.validate().isValid, true);
    }
  });

  test('guessFromStickers with 30% unknown triangles is mostly right', () {
    final rng = Random(3);
    var slotsRight = 0, slotsTotal = 0, statesExact = 0, flaggedWrong = 0, wrong = 0;
    var flagged = 0;
    const trials = 100;
    for (var k = 0; k < trials; k++) {
      final s = MorphixState.solved().applyAll(randomScramble(rng));
      final truth = PuzzleAssignment.fromState(s);
      final st = [for (final c in s.stickers) rng.nextDouble() < 0.3 ? -1 : c];
      final a = PuzzleAssignment.guessFromStickers(st);
      var exact = true;
      for (final p in MorphixState.homes) {
        slotsTotal++;
        // Stickers can't show edge flips: compare what the scanner sees.
        final ok = sameList(a.optionAt(p).pattern, truth.optionAt(p).pattern);
        if (ok) {
          slotsRight++;
        } else {
          exact = false;
          wrong++;
          if (a.confidenceAt(p) < PuzzleAssignment.checkThreshold) flaggedWrong++;
        }
        if (a.confidenceAt(p) < PuzzleAssignment.checkThreshold) flagged++;
      }
      if (exact) statesExact++;
    }
    final acc = slotsRight / slotsTotal;
    // ignore: avoid_print
    print('30% unknown: slot accuracy ${(acc * 100).toStringAsFixed(2)}%, '
        'exact states $statesExact/$trials, wrong slots $wrong '
        '(flagged $flaggedWrong), flagged total $flagged of $slotsTotal');
    expect(acc, greaterThan(0.97));
    expect(flaggedWrong, greaterThanOrEqualTo((wrong * 0.7).floor()));
  });

  test('all unknown gives a valid plausible puzzle with zero confidence', () {
    final a = PuzzleAssignment.guessFromStickers(List.filled(216, -1));
    expect(a.uncertainSlots.length, 26);
    expect(a.validate().isValid, true);
  });

  test('validation catches duplicate tips and too many edges', () {
    final a = PuzzleAssignment.solved();
    // Put the tip from (1,1,1) also into (1,-1,-1).
    const tipSlot = Vec3(1, -1, -1);
    final dup = PuzzleAssignment.candidatesFor(tipSlot)
        .firstWhere((o) => o.pieceId == MorphixState.homes.indexOf(const Vec3(1, 1, 1)));
    final b = a.withSlot(tipSlot, dup);
    final r = b.validate();
    expect(r.isValid, false);
    expect(r.slots, containsAll([const Vec3(1, 1, 1), tipSlot]));
    expect(b.toMorphixState().pieces.length, 26); // still renderable

    const edgeSlot = Vec3(1, 1, 0); // Green edge when solved
    final yellow = PuzzleAssignment.candidatesFor(edgeSlot)
        .firstWhere((o) => o.pieceColours.single == 0);
    final c = a.withSlot(edgeSlot, yellow);
    final r2 = c.validate();
    expect(r2.isValid, false);
    expect(r2.issues.single.message, contains('4 Yellow wedges'));
    expect(c.toMorphixState().stickers.length, 216);
  });

  test('validation catches a single quarter-turned centre (parity)', () {
    final a = PuzzleAssignment.solved();
    const up = Vec3(0, 1, 0);
    final turned = PuzzleAssignment.candidatesFor(up).firstWhere((o) => o.centreTurns == 1);
    final r = a.withSlot(up, turned).validate();
    expect(r.isValid, false);
    expect(r.slots, {up});
    expect(r.issues.single.message, contains('diamond'));
  });

  test('sample scramble yields a solvable state', () {
    final s = sampleScrambleState();
    final a = PuzzleAssignment.fromState(s);
    expect(a.toSolvableState(), isNotNull);
  });

  test('edge flip parity is even on every reachable puzzle', () {
    final rng = Random(5);
    for (var k = 0; k < 50; k++) {
      final s = MorphixState.solved().applyAll(randomScramble(rng));
      expect(edgeFlipCount(s).isEven, true);
    }
  });

  test('two flipped edges stay valid and the solvable state keeps the flips', () {
    for (final start in [MorphixState.solved(), sampleScrambleState()]) {
      var a = PuzzleAssignment.fromState(start);
      const e1 = Vec3(1, 1, 0), e2 = Vec3(0, -1, -1);
      a = a.withSlot(e1, flippedOf(a, e1));
      a = a.withSlot(e2, flippedOf(a, e2));
      final r = a.validate();
      expect(r.isValid, true, reason: '${r.issues}');
      expect(edgeTilts(r.state!), edgeTilts(a.toMorphixState()));
      expect(edgeTilts(r.state!)[e1], isNot(edgeTilts(start)[e1]));
      expect(sameList(r.state!.stickers, a.stickers), true);
    }
  });

  test('one flipped edge is reported on the edge slots', () {
    final a = PuzzleAssignment.solved();
    const e = Vec3(1, 0, 1);
    final r = a.withSlot(e, flippedOf(a, e)).validate();
    expect(r.isValid, false);
    expect(r.slots, {e});
    expect(r.issues.single.message, contains('wedge'));
  });

  test('guess keeps flips unflipped (even) and does not flag edges', () {
    final s = sampleScrambleState();
    final a = PuzzleAssignment.guessFromStickers(s.stickers);
    for (final p in MorphixState.homes) {
      if (p.nonZero == 2) expect(a.optionAt(p).edgeFlip, 0);
    }
    expect(a.uncertainSlots, isEmpty);
    expect(a.validate().isValid, true);
  });
}
