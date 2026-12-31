import 'dart:isolate';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/cubie.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/engine/scramble.dart';
import 'package:megamorphic_cube_solver/engine/solver.dart';
import 'package:megamorphic_cube_solver/engine/validation.dart';

void main() {
  test('warmUp is fast and solves are fast and short', () {
    final sw = Stopwatch()..start();
    MorphixSolver.warmUp();
    final warm = sw.elapsedMilliseconds;
    expect(warm, lessThan(5000));

    final rng = Random(42);
    var total = 0, maxT = 0, totalLen = 0, maxLen = 0;
    const n = 200;
    for (var i = 0; i < n; i++) {
      final s = MorphixState.solved().applyAll(randomScramble(rng));
      final r = MorphixSolver.solve(s);
      expect(s.applyAll(r.moves).isPhysicallySolved, true, reason: 'scramble $i');
      // Generous per-solve cap: the full suite runs tests in parallel, which
      // can slow a single solve; the average below is the real check.
      expect(r.elapsed.inMilliseconds, lessThan(2500));
      total += r.elapsed.inMicroseconds;
      maxT = max(maxT, r.elapsed.inMicroseconds);
      totalLen += r.moves.length;
      maxLen = max(maxLen, r.moves.length);
    }
    expect(total / n / 1000, lessThan(300), reason: 'average solve time (ms)');
    expect(totalLen / n, lessThan(32));
    expect(maxLen, lessThanOrEqualTo(40));
    // ignore: avoid_print
    print('warmUp $warm ms; solve avg ${(total / n / 1000).toStringAsFixed(1)} ms, '
        'max ${(maxT / 1000).toStringAsFixed(1)} ms; '
        'moves avg ${(totalLen / n).toStringAsFixed(2)}, max $maxLen');
  });

  test('sample scramble solves (via stickers -> reconstruct)', () {
    final s = sampleScrambleState();
    final r = reconstructState(s.stickers);
    expect(r.isValid, true);
    final sol = MorphixSolver.solve(r.state!);
    expect(s.applyAll(sol.moves).isVisuallySolved, true);
    final direct = MorphixSolver.solve(s);
    expect(s.applyAll(direct.moves).isPhysicallySolved, true);
    // ignore: avoid_print
    print('sample: ${Move.format(sol.moves)} (${sol.moves.length} moves)');
  });

  test('already (physically) solved states need no moves', () {
    expect(MorphixSolver.solve(MorphixState.solved()).moves, isEmpty);
    // Invisible differences only: a face-corner twist and two swapped
    // identical edges (keeping their physical orientation).
    final c = CubieCube.solved();
    final fc = List.generate(8, (i) => i).firstWhere((i) => !isTipCorner(i));
    c.co[fc] = 1;
    final same = List.generate(12, (i) => i)
        .where((i) => edgeColor(i) == 0)
        .toList();
    c.ep[same[0]] = same[1];
    c.ep[same[1]] = same[0];
    for (final i in same) {
      c.eo[i] = edgeFlipOffset[i] ^ edgeFlipOffset[c.ep[i]];
    }
    final s = c.toState();
    expect(s.isPhysicallySolved, true);
    expect(MorphixSolver.solve(s).moves, isEmpty);
  });

  test('single centre fixes (supercube-style) are solved', () {
    // U centre turned 180 degrees and U/R centres turned a quarter each.
    for (final ce in [
      [2, 0, 0, 0, 0, 0],
      [1, 3, 0, 0, 0, 0],
      [0, 0, 1, 0, 0, 1],
    ]) {
      final c = CubieCube.solved();
      c.ce.setAll(0, ce);
      final s = c.toState();
      final sol = MorphixSolver.solve(s);
      expect(s.applyAll(sol.moves).isPhysicallySolved, true);
      expect(sol.moves.length, lessThanOrEqualTo(24));
    }
  });

  test('impossible centre parity / single edge flip throw', () {
    final c = CubieCube.solved();
    c.ce[Side.F.index] = 1;
    expect(() => MorphixSolver.solve(c.toState()), throwsArgumentError);
    final d = CubieCube.solved();
    d.eo[3] = 1;
    expect(() => MorphixSolver.solve(d.toState()), throwsArgumentError);
  });

  test('two flipped edges (visually solved, physically not) get solved', () {
    final c = CubieCube.solved();
    c.eo[0] = 1;
    c.eo[5] = 1;
    final s = c.toState();
    expect(s.isVisuallySolved, true);
    final sol = MorphixSolver.solve(s);
    expect(sol.moves, isNotEmpty);
    expect(s.applyAll(sol.moves).isPhysicallySolved, true);
  });

  test('simplifyMoves merges and cancels', () {
    String simp(String s) => Move.format(simplifyMoves(Move.parseSequence(s)));
    expect(simp("R R"), 'R2');
    expect(simp("R R'"), '');
    expect(simp("U D U'"), 'D');
    expect(simp("F B F2 L L'"), "F' B");
    expect(simp("R U U' R'"), '');
  });

  test('solve runs inside Isolate.run', () async {
    final notation = await Isolate.run(() {
      final s = sampleScrambleState();
      return Move.format(MorphixSolver.solve(s).moves);
    });
    expect(sampleScrambleState().applyAll(Move.parseSequence(notation)).isPhysicallySolved,
        true);
  });
}
