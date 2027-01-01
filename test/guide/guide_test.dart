import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/colour_scheme.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/guide/guide_text.dart';
import 'package:megamorphic_cube_solver/guide/guide_turns.dart';

import 'reader.dart';

/// Every row of turns: the sentence next to it, and what has to be true before
/// and after it on the puzzle of its picture.
final _rows = <(String, int, String, bool Function(Eyes), bool Function(Eyes))>[
  (
    'bottom-wedges', 0, 'Now turn the front half way round:', //
    (e) => e.colours('UF') == e.want('DF') && !e.home('DF'),
    (e) => e.right('DF'),
  ),
  (
    'bottom-wedges', 1, 'If the wedge is in but sticks out:', //
    (e) => e.home('DF') && !e.flat('DF'),
    (e) => e.right('DF'),
  ),
  (
    'bottom-corners', 0, //
    'Then repeat these four turns until it is in and looks right:',
    (e) => e.isTip('UFR') && e.colours('UFR') == e.want('DFR') && _all(e, lowWedges),
    (e) => e.right('DFR') && _all(e, lowWedges),
  ),
  (
    'middle-wedges', 0, //
    'Hold the puzzle so that its place is at the front right, then turn the '
        'top until the wedge is at the front:',
    (e) => e.colours('UF') == e.want('FR') && !e.home('FR') && _bottom(e),
    (e) => e.right('FR') && _bottom(e),
  ),
  (
    'middle-wedges', 1, //
    'You can also hold its place at the front left. Then do the mirror image:',
    (e) => e.colours('UF') == e.want('FL') && !e.home('FL') && _bottom(e),
    (e) => e.right('FL') && _bottom(e),
  ),
  (
    'flat', 0, 'If two opposite each other stick out, do the turns below once '
        'and look again.', //
    (e) =>
        e.flat('UF') && e.flat('UL') && !e.flat('UR') && !e.flat('UB') && _lower(e),
    (e) => topWedges.every(e.flat) && _lower(e),
  ),
  (
    'places', 0, 'The other three go round, so do this once or twice:', //
    (e) => _home(e, topCorners) == 1 && e.home('UFR') && _lower(e),
    (e) => _home(e, topCorners) == 4 && _lower(e),
  ),
  (
    'tips', 0, 'Repeat these turns until that tip is right:', //
    (e) => e.isTip('UFR') && e.home('UFR') && !e.right('UFR') && _lower(e),
    (e) => e.right('UFR') && !_lower(e),
  ),
  (
    'corners', 0, 'Hold the puzzle so that the swapped ones are on the right:', //
    (e) =>
        !e.home('UFR') && !e.home('UBR') && e.right('UFL') && e.right('UBL') &&
        _lower(e),
    (e) => _all(e, topCorners) && _lower(e),
  ),
  (
    'tip', 0, 'The rest of the turns puts everything else back:', //
    (e) => e.wrong.join(' ') == 'UFR' && e.isTip('UFR'),
    (e) => e.wrong.isEmpty,
  ),
  (
    'wedges', 0, 'Left and right:', //
    (e) => e.isTip('UFR') && e.wrong.join(' ') == 'UR UL',
    (e) => _half(e) == 'U B',
  ),
  (
    'wedges', 1, 'Front and right:', //
    (e) => e.isTip('UFR') && e.wrong.join(' ') == 'UF UR',
    (e) => _half(e) == 'U B',
  ),
  (
    'wedges', 2, 'Front and back:', //
    (e) => e.isTip('UFR') && e.wrong.join(' ') == 'UF UB',
    (e) => _half(e) == 'U L',
  ),
  (
    'diamonds', 0, //
    'When the left one has to turn clockwise, seen from the left:',
    (e) => e.wrong.join(' ') == 'U L' && e.needs('L') == 1,
    (e) => e.wrong.isEmpty,
  ),
  (
    'diamonds', 1, 'When the left one has to turn the other way:', //
    (e) => e.wrong.join(' ') == 'U L' && e.needs('L') == 3,
    (e) => e.wrong.isEmpty,
  ),
  (
    'diamonds', 2, 'Hold the puzzle with that diamond on top:', //
    (e) => e.wrong.join(' ') == 'U' && e.needs('U') == 2,
    (e) => e.wrong.isEmpty,
  ),
];

bool _all(Eyes e, List<String> places) => places.every(e.right);
bool _bottom(Eyes e) => _all(e, lowWedges) && _all(e, lowCorners);
bool _lower(Eyes e) => _bottom(e) && _all(e, midWedges);
int _home(Eyes e, List<String> places) => places.where(e.home).length;

/// The wedge turns give two diamonds half a turn, and nothing else is wrong.
String _half(Eyes e) =>
    e.wrong.every((w) => w.length == 1 && e.needs(w) == 2) ? e.wrong.join(' ') : '';

/// All pictures of the guide, with the part they are in.
final List<(String, GuidePicture)> _pictures = [
  for (final p in guide) ...[
    if (p.picture != null) (p.id, p.picture!),
    for (final b in p.blocks)
      if (b is GuideKeys)
        for (final k in b.keys) (p.id, k.$3)
      else if (b.picture != null)
        (p.id, b.picture!),
  ],
];

void main() {
  test('the app has every word of the page that is not only for the website',
      () {
    final page = File(guideFile).readAsStringSync();
    final main = page
        .substring(page.indexOf('<main'), page.indexOf('</main>'))
        .replaceAll(RegExp(r'<(section|p|nav)( data-web| aria-labelledby="contents")[\s\S]*?</\1>'), '')
        .replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
    final there = main
        .substring(0, main.indexOf('<table'))
        .followedBy(main.substring(main.indexOf('<tbody>')));
    expect(there, isNot(contains('data-web')));
    String bare(String s) => s.replaceAll(RegExp(r'\s+'), '');
    final inApp = [
      for (final p in guide) ...[
        p.title,
        for (final b in p.blocks)
          ...switch (b) {
            GuideText() => b.spans.map((s) => s.text),
            GuidePiece() => [b.name, b.count, b.looks, b.onCube],
            GuideRow() => [b.picture!.turns],
            GuideKeys() => b.keys.map((k) => k.$1 + k.$2),
          },
      ],
    ].join();
    expect(bare(inApp), bare(there.replaceAll(RegExp(r'<[^>]+>'), '')));
  });

  test('every row of turns does what the sentence next to it says', () {
    expect([for (final r in _rows) (r.$1, r.$2)], [
      for (final p in guide)
        for (var i = 0; i < rowsOf(p.id).length; i++) (p.id, i),
    ]);
    for (final (id, which, sentence, before, after) in _rows) {
      final blocks = part(id).blocks;
      final at = blocks.indexOf([...blocks.whereType<GuideRow>()][which]);
      final text = (blocks[at - 1] as GuideText).spans.map((s) => s.text).join();
      expect(text, endsWith(sentence), reason: '$id $which');
      final scene = GuideScene(rowsOf(id)[which]);
      expect(before(Eyes(scene.states.first)), isTrue, reason: '$id $which before');
      expect(after(Eyes(scene.states.last)), isTrue, reason: '$id $which after');
      // The pieces that glow are in their place at the end.
      final end = Eyes(scene.states.last);
      expect(scene.about, isNotEmpty);
      for (final piece in scene.about) {
        final place = scene.states.last.pieces[piece].position;
        final name = [...sides, ...wedges, ...corners]
            .firstWhere((n) => placeOf(n) == place);
        expect(id == 'flat' ? end.flat(name) : end.home(name), isTrue,
            reason: '$id $which: $name');
      }
    }
  });

  test('the pictures show what the words next to them say', () {
    final solved = MorphixState.solved();
    for (final scheme in ColourScheme.all) {
      for (final (id, picture) in _pictures) {
        final said = inColours(picture.say.join(' '), scheme).toLowerCase();
        final named = {
          for (var c = 0; c < 4; c++)
            if (said.contains(physicalColourNames[c].toLowerCase())) c,
        };
        if (named.isEmpty) continue;
        for (final name in picture.mark!.split(' ')) {
          final own = {
            for (final (model, _) in lookOf(solved.pieceAt(placeOf(name))!))
              scheme.toPhysical(model),
          };
          expect(own.intersection(named), isNotEmpty,
              reason: '${scheme.id} $id: $said, $name');
        }
      }
    }
    Eyes start(String say) => Eyes(GuideScene(_pictures
            .firstWhere((p) => p.$2.say.join().startsWith(say))
            .$2)
        .states
        .first);
    final out = start('This wedge sticks out');
    expect(out.home('UF') && !out.flat('UF'), isTrue);
    expect(start('This one is half a turn off').wrong, ['U']);
    final left = start('Two wedges swapped');
    expect(left.colours('UF') == left.want('UR'), isTrue);
    expect(left.colours('UR') == left.want('UF'), isTrue);
    expect(left.needs('U'), 2);
  });

  test('on the mirrored version only blue and green trade places', () {
    String b(String text) => inColours(text, ColourScheme.mirrored);
    expect(b('Yellow and blue at the bottom'), 'Yellow and green at the bottom');
    expect(b('Red, green and blue'), 'Red, blue and green');
    expect(b('Green diamonds, uncoloured'), 'Blue diamonds, uncoloured');
    expect(inColours('Blue and green', ColourScheme.standard), 'Blue and green');
  });

  test('the table counts the pieces right', () {
    final pieces = part('pieces').blocks.whereType<GuidePiece>();
    expect([for (final p in pieces) p.name],
        ['Diamond', 'Wedge', 'Tip', 'Face centre']);
    for (final p in pieces) {
      final count = GuideScene(p.picture!).about.length;
      expect(p.count, '$count pieces');
      expect(p.picture!.say.single, startsWith('The $count '));
    }
  });

  test('links lead to a part, and every part has its own name', () {
    final ids = [for (final p in guide) p.id];
    expect(ids.toSet(), hasLength(ids.length));
    for (final p in guide) {
      for (final b in p.blocks.whereType<GuideText>()) {
        for (final s in b.spans) {
          if (s.to != null) expect(ids, contains(s.to), reason: s.text);
        }
      }
    }
  });

  test('turns are called the same as on the page', () {
    final script = File('web/how-to-solve-a-mastermorphix/puzzle.js')
        .readAsStringSync();
    final names = RegExp(r"const part = \{([^}]*)\}").firstMatch(script)![1]!;
    for (final m in RegExp(r"([A-Z]): '([^']*)'").allMatches(names)) {
      expect(turnWords(parseTurn('${m[1]}2')), '${m[2]}: half a turn');
    }
    // Worked out by hand, holding the puzzle.
    expect([for (final t in "U D' R L F B' M E S'".split(' ')) turnWords(parseTurn(t))], [
      'Top: front goes left',
      'Bottom: front goes left',
      'Right side: front goes up',
      'Left side: front goes down',
      'Front: top goes right',
      'Back: top goes right',
      'Slice between left and right: front goes down',
      'Slice between top and bottom: front goes right',
      'Slice between front and back: top goes left',
    ]);
  });

  test('a slice goes the same way as the side it is named after', () {
    for (final (slice, side, other) in [('M', 'L', 'R'), ('E', 'D', 'U'), ('S', 'F', 'B')]) {
      // Both sides and the slice together are the whole puzzle in the hands.
      final all = [slice, side, "$other'"]
          .map(parseTurn)
          .fold(MorphixState.solved(), (s, t) => s.apply(t));
      expect({for (final p in all.pieces) p.rot}, hasLength(1));
      final turn = parseTurn("$slice'");
      expect((turn.notation, turn.inverse.notation), ("$slice'", slice));
      expect(MorphixState.solved().apply(turn).apply(turn.inverse).isExactlySolved,
          isTrue);
    }
    expect(const Move(Side.L, 1) == const Turn(Side.L, 1, layer: 0), isFalse);
    expect(const Turn(Side.L, 1) == const Move(Side.L, 1), isTrue);
    expect(const Turn(Side.F, 2, layer: 0).takes(const Vec3(1, 1, 0)), isTrue);
    expect(const Turn(Side.F, 2, layer: 0).takes(const Vec3(1, 1, 1)), isFalse);
  });
}

extension on String {
  String followedBy(String more) => this + more;
}
