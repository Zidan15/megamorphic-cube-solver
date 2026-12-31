import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/cubie.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/engine/scramble.dart';

void main() {
  test('24 rotations', () {
    expect(allRotations.length, 24);
  });

  test('cubie conversion round-trips and moves compose', () {
    final rng = Random(7);
    for (var k = 0; k < 100; k++) {
      final s = MorphixState.solved().applyAll(randomScramble(rng));
      final c = CubieCube.fromState(s);
      final back = c.toState();
      for (var i = 0; i < s.pieces.length; i++) {
        expect(back.pieces[i].rot, s.pieces[i].rot);
      }
      for (final m in Move.all) {
        expect(CubieCube.fromState(s.apply(m)),
            c * CubieCube.moveCubes[CubieCube.moveIndex(m)]);
      }
    }
  });

  test('invariants hold on random scrambles (incl. supercube centre parity)',
      () {
    final rng = Random(11);
    for (var k = 0; k < 300; k++) {
      final c = CubieCube.fromState(MorphixState.solved()
          .applyAll(randomScramble(rng, length: 1 + rng.nextInt(40))));
      expect(c.twistSum, 0);
      expect(c.flipSum, 0);
      expect(c.cornerParity, c.edgeParity);
      // Sum of centre quarter turns has the parity of the corner permutation.
      expect(c.centreSum % 2, c.cornerParity);
    }
  });

  test('G1 moves keep U/D edges in U/D and preserve twist/flip', () {
    for (final m in Move.all) {
      final mc = CubieCube.moveCubes[CubieCube.moveIndex(m)];
      final g1 = m.turns == 2 || m.side == Side.U || m.side == Side.D;
      if (!g1) continue;
      expect(mc.co.every((x) => x == 0), true);
      expect(mc.eo.every((x) => x == 0), true);
      for (var i = 0; i < 8; i++) {
        expect(mc.ep[i] < 8, true);
      }
    }
  });

  test('edge/face-corner colours match the rendered stickers', () {
    final s = MorphixState.solved();
    for (var i = 0; i < 12; i++) {
      final p = edgeSlots[i];
      for (final side in Side.values) {
        if (p.dot(side.normal) != 1) continue;
        final cell =
            List.generate(9, (c) => c).firstWhere((c) => side.cellPosition(c) == p);
        for (var t = 0; t < 4; t++) {
          expect(s.stickerColor(side, cell, t), edgeColor(i));
        }
      }
    }
  });

  test('physical edge flip = eo ^ b[slot] ^ b[home] and has even parity', () {
    final rng = Random(3);
    for (var k = 0; k < 200; k++) {
      final s = MorphixState.solved().applyAll(randomScramble(rng));
      final c = CubieCube.fromState(s);
      var sum = 0;
      for (var i = 0; i < 12; i++) {
        final f = s.edgeFlipAt(edgeSlots[i]);
        expect(c.physicalFlip(i), f);
        sum += f;
      }
      expect(sum.isEven, true);
    }
    // Every half turn keeps physical flips; quarter turns flip all 4 edges.
    final s0 = MorphixState.solved();
    for (final m in Move.all) {
      final s = s0.apply(m);
      final flipped = [
        for (final e in edgeSlots) if (s.edgeFlipAt(e) == 1) e
      ];
      expect(flipped.length, m.turns == 2 ? 0 : 4);
    }
  });

  test('isPhysicallySolved detects a flipped pair of edges', () {
    final s = MorphixState.solved();
    expect(s.isPhysicallySolved, true);
    final c = CubieCube.solved();
    c.eo[0] = 1;
    c.eo[1] = 1;
    final t = c.toState();
    expect(t.isVisuallySolved, true);
    expect(t.isPhysicallySolved, false);
  });
}
