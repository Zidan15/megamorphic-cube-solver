import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/solve/solver_service.dart';

void main() {
  test('solves in the background', () async {
    final start = MorphixState.solved().applyAll(Move.parseSequence("R U' F2"));
    final result = await SolverService.instance.solve(start);
    expect(start.applyAll(result.moves).isVisuallySolved, isTrue);
  });

  test('a crash in the solver does not look like a message for the user',
      () async {
    // Not a real rotation, so the solver itself fails.
    final broken = MorphixState.fromPieces([
      for (final p in MorphixState.solved().pieces)
        p.home == const Vec3(1, 1, 0)
            ? Piece(p.id, p.home, const Mat3([2, 0, 0, 0, 1, 0, 0, 0, 1]))
            : p,
    ]);
    await expectLater(
        SolverService.instance.solve(broken), throwsA(isA<StateError>()));
  });

  test('an unsolvable puzzle still says why', () async {
    // One diamond a quarter turn off can't happen by turning sides.
    final solved = MorphixState.solved();
    final turned = MorphixState.fromPieces([
      for (final p in solved.pieces)
        p.home == const Vec3(0, 0, 1)
            ? Piece(p.id, p.home, const Mat3([0, -1, 0, 1, 0, 0, 0, 0, 1]))
            : p,
    ]);
    await expectLater(
        SolverService.instance.solve(turned), throwsA(isA<ArgumentError>()));
  });
}
