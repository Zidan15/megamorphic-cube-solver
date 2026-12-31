import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/colour_scheme.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/engine/move_language.dart';

/// Independent expectation (hand-derived for a user holding F toward them,
/// U on top): where the probe point of each clockwise quarter turn goes,
/// as a direction from the layer centre. x = right, y = up, z = toward you.
const Map<Side, (Vec3, Vec3)> _quarter = {
  // side: (probe offset from layer centre, destination offset)
  Side.R: (Vec3(0, 0, 1), Vec3(0, 1, 0)), // facing-you part -> top
  Side.L: (Vec3(0, 0, 1), Vec3(0, -1, 0)), // -> bottom
  Side.U: (Vec3(0, 0, 1), Vec3(-1, 0, 0)), // -> left
  Side.D: (Vec3(0, 0, 1), Vec3(1, 0, 0)), // -> right
  Side.F: (Vec3(0, 1, 0), Vec3(1, 0, 0)), // top -> right (steering right)
  Side.B: (Vec3(0, 1, 0), Vec3(-1, 0, 0)), // top -> left (seen from front)
};

void main() {
  group('directions agree with Move.matrix', () {
    for (final e in _quarter.entries) {
      final side = e.key;
      final (off, dest) = e.value;
      test('${side.name}, ${side.name}\' and ${side.name}2', () {
        final n = side.normal;
        final p = n + off;
        expect(Move(side, 1).matrix.apply(p), n + dest);
        expect(Move(side, 3).matrix.apply(p), n - dest);
        expect(Move(side, 2).matrix.apply(p), n - off);
        for (final t in [1, 2, 3]) {
          final ph = describeMove(Move(side, t));
          expect(ph.probe, p);
          expect(ph.probeTo, Move(side, t).matrix.apply(p));
        }
      });
    }
  });

  test('exact wording of every quarter turn', () {
    String s(String m) => describeMove(Move.parse(m)).sentence;
    expect(s('R'),
        'Right side (Blue/Green diamond): turn it up. The part facing you moves to the top.');
    expect(s("R'"),
        'Right side (Blue/Green diamond): turn it down. The part facing you moves to the bottom.');
    expect(s('L'),
        'Left side (Yellow/Red diamond): turn it down. The part facing you moves to the bottom.');
    expect(s("L'"), contains('turn it up. The part facing you moves to the top'));
    expect(s('U'),
        'Top (Red/Green diamond): turn it left. The part facing you moves to the left.');
    expect(s("U'"), contains('turn it right. The part facing you moves to the right'));
    expect(s('D'),
        'Bottom (Yellow/Blue diamond): turn it right. The part facing you moves to the right.');
    expect(s("D'"), contains('turn it left'));
    expect(s('F'),
        'Front (Red/Blue diamond): turn it clockwise, like steering right. Its top moves to the right.');
    expect(s("F'"), contains('counter-clockwise, like steering left'));
    expect(s('B'), startsWith(
        'Back (Yellow/Green diamond, facing away from you): looking from behind, turn it clockwise'));
    expect(s("B'"), contains('looking from behind, turn it counter-clockwise'));
  });

  test('the back is described from the front when the picture stays there', () {
    String s(String m) => describeMove(Move.parse(m), ColourScheme.standard,
            ScreenBasis.hold, true)
        .sentence;
    // Seen from the front, B takes the top to the left (see Move.matrix).
    expect(Move.parse('B').matrix.apply(const Vec3(0, 1, -1)).x, -1);
    expect(s('B'), contains('turn its top to your left'));
    expect(Move.parse("B'").matrix.apply(const Vec3(0, 1, -1)).x, 1);
    expect(s("B'"), contains('turn its top to your right'));
  });

  test('every move has a phrase; half turns say twice', () {
    for (final m in Move.all) {
      final p = describeMove(m);
      expect(p.sentence, isNotEmpty);
      expect(p.title, isNotEmpty);
      expect(p.shortAction, isNotEmpty);
      if (m.turns == 2) {
        expect(p.sentence, contains('twice'));
      } else {
        expect(p.sentence, isNot(contains('twice')));
      }
      // Quarter and inverse quarter must be described differently.
      if (m.turns == 1) {
        expect(describeMove(m.inverse).action, isNot(p.action));
      }
    }
  });

  test('diamonds follow face normals and the colour scheme', () {
    expect(diamondLabel(Side.F), 'Red/Blue');
    expect(diamondLabel(Side.U), 'Red/Green');
    expect(diamondLabel(Side.R), 'Blue/Green');
    expect(diamondLabel(Side.B), 'Yellow/Green');
    // Each colour appears on exactly 3 diamonds; pairs are unique.
    final pairs = {for (final s in Side.values) diamondLabel(s)};
    expect(pairs.length, 6);
    expect(diamondLabel(Side.F, ColourScheme.mirrored), 'Red/Green');
    expect(holdInstruction(),
        'Hold your puzzle so the Red/Blue diamond faces you and the Red/Green '
        'diamond is on top. Keep holding it this way for the whole solve.');
    expect(sidePlace(Side.B), 'back');
  });
}
