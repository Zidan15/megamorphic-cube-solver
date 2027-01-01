import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/scramble.dart';
import 'package:megamorphic_cube_solver/engine/validation.dart';
import 'package:megamorphic_cube_solver/guide/guide_turns.dart';

import 'reader.dart';

/// The fixes of the guide for the top layer: part and row.
const _fixes = [
  ('places', 0), ('corners', 0), ('tip', 0), //
  ('wedges', 0), ('wedges', 1), ('wedges', 2),
];
const _quarters = ['', 'y', 'y2', "y'"];

/// [state] after a row, done with the puzzle held a quarter turn further.
MorphixState _after(MorphixState state, (String, int) row, String hold) {
  final r = Reader(state, Random(0))
    ..go(hold)
    ..row(row.$1, row.$2);
  return played(r.state, const {'y': "y'", "y'": 'y'}[hold] ?? hold);
}

/// More scrambles than usual, to look for something rare:
/// GUIDE_RUNS=3000 flutter test test/guide/reader_test.dart
final int _runs = int.parse(Platform.environment['GUIDE_RUNS'] ?? '150');

void main() {
  test('whoever only follows the guide solves every scramble', () {
    final turns = <int>[];
    for (var i = 1; i <= _runs; i++) {
      final random = Random(i);
      final reader =
          Reader(MorphixState.solved().applyAll(randomScramble(random)), random);
      try {
        reader.solve();
      } on GuideFault catch (e) {
        fail('Scramble $i: $e');
      }
      turns.add(reader.turns);
    }
    turns.sort();
    // The page says it is about 200 by hand.
    expect(turns[turns.length ~/ 2], inInclusiveRange(185, 225));
  });

  test('whoever solved the rest their own way gets out of every stuck case',
      () {
    // Every way the top layer can look with the fixes of the guide.
    final found = <String, MorphixState>{}, todo = [MorphixState.solved()];
    while (todo.isNotEmpty) {
      final state = todo.removeLast(), eyes = Eyes(state);
      final look = [
        for (final p in [...topCorners, ...topWedges])
          ([...eyes.look(p).map((l) => '$l')]..sort()).join(),
      ].join(';');
      if (found.containsKey(look)) continue;
      found[look] = state;
      for (final row in _fixes) {
        todo.addAll([for (final h in _quarters) _after(state, row, h)]);
      }
    }
    final random = Random(7), starts = [
      for (final s in found.values)
        if (const {2, 4}.contains(topCorners.where(Eyes(s).home).length)) s,
    ];
    expect(starts, hasLength(378));
    for (final start in starts) {
      final reader = Reader(start, random)
        ..go(_quarters[random.nextInt(4)])
        ..says('If you have more than one of these, take them in the order '
            'they have here. Then no fix spoils an earlier one.');
      if (topCorners.where(reader.now.home).length == 2) {
        reader.swappedCorners();
      }
      reader
        ..twistedTips()
        ..swappedWedges()
        ..diamonds()
        ..finished();
    }
  });

  test('any top layer gets solved', () {
    final random = Random(3);
    T any<T>(List<T> list) => list[random.nextInt(list.length)];
    for (var i = 0; i < _runs * 2; i++) {
      var state = MorphixState.solved();
      for (var n = 0; n < 12; n++) {
        state = turned(_after(state, any([..._fixes, ('flat', 0)]),
            any(_quarters)), any(['U', "U'", 'U2']));
      }
      Reader(state, random).solveTop();
    }
  });

  test('turning alone never gives the cases the guide calls impossible', () {
    final solved = MorphixState.solved();
    // A wedge turned round in its place, and a diamond turned a quarter.
    for (final (place, by) in [('UF', "x U2"), ('U', 'y')]) {
      final own = solved.pieceAt(placeOf(place))!.id;
      final state = MorphixState.fromPieces([
        for (final p in solved.pieces)
          p.id == own ? p.withRot(played(solved, by).pieces[own].rot) : p,
      ]);
      expect(state.pieces[own].position, placeOf(place), reason: place);
      expect(wrongPieces(state), {own});
      expect(validateState(state).isValid, isFalse, reason: place);
    }
  });

  test('the reader used every rule of the guide', () {
    // A new "If ..." on the page needs a rule in the reader, or nobody has
    // checked it.
    final unused = [
      for (final s in words.split(RegExp(r'(?<=[.:])\s+|\n')))
        if (RegExp('^(If|Hold|Repeat|Turn|When) ').hasMatch(s) &&
            !Reader.used.any((u) => u.contains(s)))
          s,
    ];
    expect(unused, [
      // What you see, not what to do.
      'When a wedge is right, it lies flat.',
      'When it is in the right place but the wrong way round, it sticks out.',
      'Hold the puzzle with one diamond on top and one facing you.',
      // The second and the fourth test.
      'If you can already solve a 3x3, use your own way and go on with When it '
          'gets stuck.',
      'When it gets stuck',
      'If one wedge sticks out and everything else is right, or one single '
          'diamond is a quarter turn off, look at the other pieces once more.',
      'If it really is only that one, somebody took the puzzle apart and put '
          'it together the wrong way.',
    ]);
  });
}
