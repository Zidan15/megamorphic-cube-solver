import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/cubie.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/scramble.dart';
import 'package:megamorphic_cube_solver/engine/solver.dart';
import 'package:megamorphic_cube_solver/engine/validation.dart';

int idx(Side s, int cell, int tri) => StickerIndex.of(s, cell, tri);

/// The world-space rotation by 120° about the body diagonal through [p].
Mat3 diagonalTwist(Vec3 p) => allRotations.firstWhere((r) =>
    r != Mat3.identity &&
    r.apply(p) == p &&
    r.apply(const Vec3(1, 0, 0)) != const Vec3(1, 0, 0) &&
    (r * r * r) == Mat3.identity);

void expectIssueAt(ValidationResult r, Side side, int? cell) {
  expect(r.isValid, false);
  expect(r.state, isNull);
  expect(
      r.issues.any((i) => i.side == side && (cell == null || i.cell == cell)),
      true,
      reason: 'issues: ${r.issues}');
  for (final i in r.issues) {
    expect(i.message.length, greaterThan(20));
  }
}

void main() {
  setUpAll(MorphixSolver.warmUp);

  test('solved stickers reconstruct to an exactly solved state', () {
    final r = reconstructState(MorphixState.solvedStickers);
    expect(r.isValid, true, reason: '${r.issues}');
    expect(r.state!.isExactlySolved, true);
  });

  test('200 random scrambles: reconstruct, invariants, and solve the original',
      () {
    final rng = Random(2024);
    for (var k = 0; k < 200; k++) {
      final original = MorphixState.solved()
          .applyAll(randomScramble(rng, length: 15 + rng.nextInt(20)));
      final stickers = original.stickers;
      final r = reconstructState(stickers);
      expect(r.isValid, true, reason: 'scramble $k: ${r.issues}');
      expect(r.state!.stickers, stickers);
      final c = CubieCube.fromState(r.state!);
      expect(c.twistSum, 0);
      expect(c.flipSum, 0);
      expect(c.edgeParity, c.cornerParity);
      expect(c.centreSum % 2, c.cornerParity);

      final sol = MorphixSolver.solve(r.state!);
      expect(original.applyAll(sol.moves).isVisuallySolved, true,
          reason: 'scramble $k');
      expect(r.state!.applyAll(sol.moves).isVisuallySolved, true);
    }
  });

  test('a single tip twisted in place is a legal (solvable) position', () {
    // Face-corner twist is invisible, so it can absorb any tip twist.
    final rng = Random(5);
    final s = MorphixState.solved().applyAll(randomScramble(rng));
    final tipSlot = cornerSlots.firstWhere((p) => p.x * p.y * p.z > 0);
    final tw = diagonalTwist(tipSlot);
    final edited = MorphixState.fromPieces([
      for (final p in s.pieces) p.position == tipSlot ? p.withRot(tw * p.rot) : p
    ]);
    final r = reconstructState(edited.stickers);
    expect(r.isValid, true, reason: '${r.issues}');
    final sol = MorphixSolver.solve(r.state!);
    expect(edited.applyAll(sol.moves).isVisuallySolved, true);
  });

  group('invalid input', () {
    test('wrong length', () {
      final r = reconstructState(List.filled(200, 0));
      expect(r.isValid, false);
      expect(r.issues.single.message, contains('216'));
    });

    test('colour value out of range', () {
      final s = List.of(MorphixState.solvedStickers);
      s[idx(Side.L, 7, 2)] = 9;
      expectIssueAt(reconstructState(s), Side.L, 7);
    });

    test('two triangles of a centre swapped (scrambled state)', () {
      final rng = Random(9);
      for (final side in Side.values) {
        final st = MorphixState.solved().applyAll(randomScramble(rng)).stickers;
        // Swap two adjacent triangles of different colour.
        final k = List.generate(4, (k) => k).firstWhere(
            (k) => st[idx(side, 4, k)] != st[idx(side, 4, (k + 1) % 4)]);
        final a = idx(side, 4, k), b = idx(side, 4, (k + 1) % 4);
        final t = st[a];
        st[a] = st[b];
        st[b] = t;
        final r = reconstructState(st);
        expectIssueAt(r, side, 4);
        expect(r.issues.first.message, contains('diamond'));
      }
    });

    test('centre turned a quarter by sticker edit -> parity issue', () {
      final st = List.of(MorphixState.solvedStickers);
      final orig = [for (var t = 0; t < 4; t++) st[idx(Side.F, 4, t)]];
      for (var t = 0; t < 4; t++) {
        st[idx(Side.F, 4, t)] = orig[(t + 1) % 4];
      }
      final r = reconstructState(st);
      expectIssueAt(r, Side.F, 4);
      expect(r.issues.single.message, contains('twisted'));
    });

    test('one tip square mirrored by sticker edit', () {
      final st = List.of(MorphixState.solvedStickers);
      // U cell 8 is the (1,1,1) tip; swap its two colours on that square only.
      final cols = {for (var t = 0; t < 4; t++) st[idx(Side.U, 8, t)]}.toList();
      expect(cols.length, 2);
      for (var t = 0; t < 4; t++) {
        final i = idx(Side.U, 8, t);
        st[i] = st[i] == cols[0] ? cols[1] : cols[0];
      }
      final r = reconstructState(st);
      expectIssueAt(r, Side.U, 8);
      expect(r.issues.first.message, contains('tip'));
    });

    test('one triangle of an edge has the wrong colour', () {
      final st = List.of(MorphixState.solvedStickers);
      final i = idx(Side.R, 1, 3);
      st[i] = (st[i] + 1) % 4;
      final r = reconstructState(st);
      expectIssueAt(r, Side.R, 1);
      expect(r.issues.any((x) => x.message.contains('wedge')), true);
      expect(r.issues.any((x) => x.message.contains('54')), true);
    });

    test('duplicated face-corner colour -> duplicate + colour count issues', () {
      final st = List.of(MorphixState.solvedStickers);
      // Repaint the whole Green face-corner at (1,1,-1) Red.
      const p = Vec3(1, 1, -1);
      for (final s in Side.values) {
        for (var c = 0; c < 9; c++) {
          if (s.cellPosition(c) != p || p.dot(s.normal) != 1) continue;
          for (var t = 0; t < 4; t++) {
            st[idx(s, c, t)] = 1;
          }
        }
      }
      final r = reconstructState(st);
      expectIssueAt(r, Side.U, 2);
      expect(r.issues.any((x) => x.message.contains('Red face centre')), true);
      expect(r.issues.any((x) => x.message.contains('66 Red triangles')), true);
      expect(r.issues.any((x) => x.message.contains('42 Green triangles')), true);
    });

    test('too many edges of one colour', () {
      final st = List.of(MorphixState.solvedStickers);
      // Repaint the Green U/R edge (1,1,0) Blue on both of its squares.
      for (final (s, c) in [(Side.U, 5), (Side.R, 1)]) {
        for (var t = 0; t < 4; t++) {
          st[idx(s, c, t)] = 2;
        }
      }
      final r = reconstructState(st);
      expect(r.isValid, false);
      expect(r.issues.any((x) => x.message.contains('4 Blue wedges')), true,
          reason: '${r.issues}');
    });
  });

  group('validateState (piece editor)', () {
    /// Swaps the identities of two same-colour edges keeping the geometry.
    MorphixState swapIdentical(MorphixState s, Random rng) {
      final pieces = List.of(s.pieces);
      final c = rng.nextInt(4);
      final ids = [
        for (final p in pieces)
          if (p.kind == PieceKind.edge && edgeColor(edgeSlots.indexOf(p.home)) == c) p.id
      ]..shuffle(rng);
      final a = pieces[ids[0]], b = pieces[ids[1]];
      final n = MorphixState.edgeColourNormal(a.home);
      Mat3 relabel(Piece from, Piece to) => from.rot *
          allRotations.firstWhere((t) => t.apply(to.home) == from.home && t.apply(n) == n);
      pieces[b.id] = Piece(b.id, b.home, relabel(a, b));
      pieces[a.id] = Piece(a.id, a.home, relabel(b, a));
      return MorphixState.fromPieces(pieces);
    }

    MorphixState twistFaceCorners(MorphixState s, Random rng) => MorphixState.fromPieces([
          for (final p in s.pieces)
            if (p.kind == PieceKind.faceCorner && rng.nextBool())
              p.withRot(p.rot * diagonalTwist(p.home))
            else
              p
        ]);

    MorphixState flipEdgeAt(MorphixState s, Vec3 slot) {
      final f = allRotations.firstWhere((r) => r != Mat3.identity && r.apply(slot) == slot);
      return MorphixState.fromPieces([
        for (final p in s.pieces) p.position == slot ? p.withRot(f * p.rot) : p
      ]);
    }

    test('random scrambles with relabelled edges + face-corner twists', () {
      final rng = Random(77);
      for (var k = 0; k < 200; k++) {
        var s = MorphixState.solved().applyAll(randomScramble(rng));
        for (var j = 0; j < 3; j++) {
          s = swapIdentical(s, rng);
        }
        s = twistFaceCorners(s, rng);
        final r = validateState(s);
        expect(r.isValid, true, reason: 'case $k: ${r.issues}');
        final v = r.state!;
        expect(v.stickers, s.stickers);
        for (final e in edgeSlots) {
          expect(v.edgeFlipAt(e), s.edgeFlipAt(e));
        }
        final c = CubieCube.fromState(v);
        expect(c.twistSum, 0);
        expect(c.flipSum, 0);
        expect(c.edgeParity, c.cornerParity);
        if (k < 50) {
          final sol = MorphixSolver.solve(v);
          expect(s.applyAll(sol.moves).isPhysicallySolved, true, reason: 'case $k');
        }
      }
    });

    test('an odd number of flipped edges is rejected at that edge', () {
      const slot = Vec3(0, 1, 1); // U cell 7 / F cell 1
      final r = validateState(flipEdgeAt(MorphixState.solved(), slot));
      expectIssueAt(r, Side.U, 7);
      expect(r.issues.single.message, contains('flipped'));
      final rng = Random(8);
      final s = MorphixState.solved().applyAll(randomScramble(rng));
      final r2 = validateState(flipEdgeAt(s, edgeSlots[4]));
      expect(r2.isValid, false);
      expect(r2.issues.single.message, contains('wedge'));
    });

    test('two flipped edges are fine and get solved physically', () {
      final s = flipEdgeAt(flipEdgeAt(MorphixState.solved(), edgeSlots[0]), edgeSlots[9]);
      final r = validateState(s);
      expect(r.isValid, true, reason: '${r.issues}');
      final sol = MorphixSolver.solve(r.state!);
      expect(s.applyAll(sol.moves).isPhysicallySolved, true);
    });

    test('duplicate corner / misplaced centre are reported', () {
      final pieces = List.of(MorphixState.solved().pieces);
      // Put a second copy of the (1,1,1) tip where the (1,1,-1) face-corner is.
      final tip = pieces.firstWhere((p) => p.home == const Vec3(1, 1, 1));
      final fc = pieces.firstWhere((p) => p.home == const Vec3(1, 1, -1));
      final r = allRotations.firstWhere((m) => m.apply(tip.home) == fc.home);
      pieces[fc.id] = Piece(fc.id, tip.home, r);
      final res = validateState(MorphixState.fromPieces(pieces));
      expect(res.isValid, false);
      expect(res.issues.any((i) => i.message.contains('exists only once')), true);
    });
  });
}
