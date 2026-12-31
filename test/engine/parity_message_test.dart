import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/cubie.dart' show allRotations;
import 'package:megamorphic_cube_solver/engine/validation.dart';
import 'package:megamorphic_cube_solver/solve/solver_service.dart';

void main() {
  test('two swapped tips give a message, not a crash', () {
    final ps = [...MorphixState.solved().pieces];
    final tips = [
      for (var i = 0; i < ps.length; i++)
        if (ps[i].home.nonZero == 3 &&
            ps[i].home.x * ps[i].home.y * ps[i].home.z > 0)
          i
    ].take(2).toList();
    final a = ps[tips[0]], b = ps[tips[1]];
    Piece moved(Piece p, Piece to) => Piece(p.id, p.home,
        allRotations.firstWhere((r) => r.apply(p.home) == to.home));
    ps[tips[0]] = moved(a, b);
    ps[tips[1]] = moved(b, a);
    final r = validateState(MorphixState.fromPieces(ps));
    expect(r.state, isNull);
    expect(r.issues, isNotEmpty);
    expect(r.issues.last.message, contains('swapped'));
  });

  test('the background solver still answers', () async {
    await SolverService.instance.warmUp();
    final r = await SolverService.instance.solve(MorphixState.solved());
    expect(r.moves, isEmpty);
  });
}
