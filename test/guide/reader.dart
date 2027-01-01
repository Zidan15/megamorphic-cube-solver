/// Somebody who knows nothing but the guide. They see colours and shape, never
/// what is hidden, and do what each sentence says.
///
/// Every rule in here quotes its sentence: [Reader.says] fails when the page
/// does not say it any more. Where the page leaves the choice to them, they
/// pick at random.
library;

import 'dart:io';
import 'dart:math';

import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/guide/guide_text.dart';
import 'package:megamorphic_cube_solver/guide/guide_turns.dart';

final List<GuidePart> guide = parseGuide(File(guideFile).readAsStringSync());

GuidePart part(String id) => guide.firstWhere((p) => p.id == id);

/// The rows of turns of a part.
List<GuidePicture> rowsOf(String id) =>
    [for (final b in part(id).blocks.whereType<GuideRow>()) b.picture!];

/// All sentences of the guide.
final String words = [
  for (final p in guide) ...[
    p.title,
    for (final b in p.blocks)
      if (b is GuideText) b.spans.map((s) => s.text).join(),
  ],
].join('\n');

const sides = ['U', 'D', 'L', 'R', 'F', 'B'];
const wedges = [
  'UF', 'UR', 'UB', 'UL', 'FR', 'FL', 'BL', 'BR', 'DF', 'DR', 'DB', 'DL', //
];
const corners = ['UFR', 'UFL', 'UBL', 'UBR', 'DFR', 'DFL', 'DBL', 'DBR'];
const topCorners = ['UFR', 'UFL', 'UBL', 'UBR'];
const topWedges = ['UF', 'UR', 'UB', 'UL'];
const lowCorners = ['DFR', 'DFL', 'DBL', 'DBR'];
const lowWedges = ['DF', 'DR', 'DB', 'DL'];
const midWedges = ['FR', 'FL', 'BL', 'BR'];

const _opposite = {'U': 'D', 'D': 'U', 'L': 'R', 'R': 'L', 'F': 'B', 'B': 'F'};

/// One turn, also of the whole puzzle: x like R, y like U, z like F.
MorphixState turned(MorphixState state, String name) {
  final like = const {'x': 'R', 'y': 'U', 'z': 'F'}[name[0]];
  if (like == null) return state.apply(parseTurn(name));
  final m = Move.parse(like + name.substring(1)).matrix;
  return MorphixState.fromPieces(
      [for (final p in state.pieces) p.withRot(m * p.rot)]);
}

MorphixState played(MorphixState state, String turns) =>
    turns.split(' ').where((t) => t.isNotEmpty).fold(state, turned);

/// Every way to hold the puzzle.
final List<String> holds = [
  for (final x in ['', 'x ', 'x2 ', "x' ", 'z ', "z' "])
    for (final y in ['', 'y', 'y2', "y'"]) '$x$y'.trim(),
];

/// The puzzle as it is held now. Nothing in here uses what is hidden: the
/// twist of a face centre, or which of three wedges one is.
class Eyes {
  Eyes(this.state) {
    for (final p in state.pieces) {
      _at[p.position] = lookOf(p);
    }
    for (final c in corners) {
      final three = belongs(c);
      if (three.length == 1) _face[three.single] = placeOf(c);
    }
  }
  final MorphixState state;
  final Map<Vec3, Set<(int, Vec3)>> _at = {};

  /// Which way the side of each colour faces: where its three diamonds meet.
  final Map<int, Vec3> _face = {};

  Set<(int, Vec3)> look(String place) => _at[placeOf(place)]!;
  String colours(String place) => _sorted(look(place).map((l) => l.$1));

  /// The colours that belong at a place, read off the diamonds.
  List<int> belongs(String place) {
    final all = [
      for (final s in place.split('')) ...look(s).map((l) => l.$1),
    ];
    final count = <int, int>{};
    for (final c in all) {
      count[c] = (count[c] ?? 0) + 1;
    }
    final most = count.values.reduce(max);
    return [
      for (final c in count.entries)
        if (c.value == most) c.key,
    ];
  }

  String want(String place) => _sorted(belongs(place));
  bool isTip(String place) => look(place).length == 3;

  /// A wedge that lies flat shows its colour in one of the four faces.
  bool flat(String place) => _face.containsValue(look(place).single.$2);

  /// The piece that belongs there is there. It may still be turned.
  bool home(String place) => colours(place) == want(place);

  /// It is there and every colour faces the right way.
  bool right(String place) =>
      home(place) && look(place).every((l) => _face[l.$1] == l.$2);

  /// How many quarter turns clockwise a diamond still needs.
  int needs(String side) {
    final (colour, to) = look(side).first;
    final turn = Move.parse(side).matrix;
    var at = to;
    for (var n = 0; n < 4; n++) {
      if (at == _face[colour]) return n;
      at = turn.apply(at);
    }
    throw StateError('That diamond is not in its place');
  }

  Iterable<String> get wrong =>
      [...sides, ...wedges, ...corners].where((p) => !right(p));

  static String _sorted(Iterable<int> c) => (c.toList()..sort()).join();
}

/// The guide does not say how to go on, or says something that is not true.
class GuideFault implements Exception {
  GuideFault(this.what);
  final String what;
  @override
  String toString() => what;
}

class Reader {
  Reader(this.state, this.random);
  MorphixState state;
  final Random random;
  int turns = 0;

  /// Sentences that were used.
  static final Set<String> used = {};

  Eyes? _eyes;
  Eyes get now => _eyes ??= Eyes(state);

  void says(String sentence) {
    if (used.contains(sentence)) return;
    if (!words.contains(sentence)) {
      throw GuideFault('The guide does not say this any more: $sentence');
    }
    used.add(sentence);
  }

  /// What the page promises at this point.
  void isTrue(String what, bool yes) {
    if (!yes) throw GuideFault('Not true: $what');
  }

  T any<T>(List<T> list) => list[random.nextInt(list.length)];

  void go(String turnsToDo) {
    for (final t in turnsToDo.split(' ')) {
      if (t.isEmpty) continue;
      state = turned(state, t);
      if (!'xyz'.contains(t[0])) turns++;
    }
    _eyes = null;
    if (turns > 900) throw GuideFault('It goes on for ever');
  }

  void row(String id, [int which = 0]) => go(_rows[(id, which)] ??= [
        for (final g in parseRow(rowsOf(id)[which].turns))
          for (var i = 0; i < g.times; i++) ...g.turns,
      ].join(' '));
  static final Map<(String, int), String> _rows = {};

  /// "Hold the puzzle so that": turns the whole puzzle, same bottom.
  void hold(String what, bool Function() fits) {
    says('"Hold the puzzle so that" means you turn the whole puzzle in your '
        'hands first, without turning any side.');
    for (var i = 0; i < 4; i++) {
      if (fits()) return;
      go('y');
    }
    throw GuideFault('It can\'t be held so that $what');
  }

  /// "Turn the top until".
  void top(String what, bool Function(Eyes) fits) {
    for (final t in ['', 'U', "U'", 'U2']) {
      if (fits(Eyes(played(state, t)))) return go(t);
    }
    throw GuideFault('Turning the top never gives: $what');
  }

  /// Any way to hold it that fits, with every side as the bottom.
  void holdAny(String what, bool Function(Eyes) fits) {
    final ways = [
      for (final h in holds)
        if (fits(Eyes(played(state, h)))) h,
    ];
    if (ways.isEmpty) throw GuideFault('It can\'t be held so that $what');
    go(any(ways));
  }

  /// Keeps a finger on the piece at a place: where is it after some turns?
  String follow(String place, String turnsToDo) {
    final id = state.pieceAt(placeOf(place))!.id;
    final to = played(state, turnsToDo).pieces[id].position;
    return [...wedges, ...corners].firstWhere((n) => placeOf(n) == to);
  }

  int count(List<String> places) => places.where(now.right).length;
  bool get bottomDone => count(lowWedges) == 4 && count(lowCorners) == 4;
  bool get lowerDone => bottomDone && count(midWedges) == 4;
  bool get topFlat => topWedges.every(now.flat);

  // ------------------------------------------------- Solve it like a 3x3

  void solve() {
    says('pick a diamond for the bottom and keep it there');
    says('You fill the bottom layer first, then the middle layer, then the '
        'top.');
    go(any(holds));
    bottomWedges();
    bottomCorners();
    middle();
    solveTop();
  }

  void solveTop() {
    flatFirst();
    cornerPlaces();
    tips();
    says('Some wedges on top may still have the wrong colour, and some '
        'diamonds may be turned.');
    says('Fix the wedges first, then the diamonds.');
    swappedWedges();
    diamonds();
    finished();
  }

  void finished() => isTrue(
      'the puzzle is solved (${now.wrong.join(', ')})', now.wrong.isEmpty);

  void bottomWedges() {
    says('One wedge goes between the bottom diamond and each of the four '
        'diamonds around it. It has the colour that those two diamonds '
        'share.');
    while (count(lowWedges) < 4) {
      final place = any([...lowWedges.where((p) => !now.right(p))]);
      final colour = now.want(place), done = count(lowWedges);
      String? from;
      if (now.colours(place) != colour) {
        says("There are three wedges of every colour, so take any of them "
            "that isn't finished yet.");
        from = any([
          for (final w in wedges)
            if (now.colours(w) == colour &&
                !(lowWedges.contains(w) && now.right(w)))
              w,
        ]);
      }
      says('Hold the puzzle so that the place you want to fill is at the '
          'front.');
      final spin = const {'DF': '', 'DR': 'y', 'DB': 'y2', 'DL': "y'"}[place]!;
      if (from != null) from = follow(from, spin);
      go(spin);
      void along(String t) {
        from = follow(from!, t);
        go(t);
      }

      if (from != null) {
        says('First bring that wedge to the top.');
        if (midWedges.contains(from)) {
          says('If it is in the middle layer, turn one of the two sides it is '
              'on so that it comes up. Then turn the top to move it along, and '
              'turn the side back.');
          final side = any(from!.split(''));
          final up = [side, "$side'"]
              .firstWhere((t) => follow(from!, t).startsWith('U'));
          along(up);
          along(any(['U', "U'", 'U2']));
          go(up.length == 2 ? side : "$side'");
        } else if (from!.startsWith('D')) {
          says('If it is in a wrong place at the bottom, turn its side half '
              'way round.');
          along('${from![1]}2');
        }
        says('Turn the top until the wedge is right above that place. Now turn '
            'the front half way round:');
        go(const {'UF': '', 'UR': 'U', 'UB': 'U2', 'UL': "U'"}[from]!);
        row('bottom-wedges');
      }
      says('If the wedge is in but sticks out:');
      isTrue('the wedge is in', now.colours('DF') == colour);
      if (!now.flat('DF')) row('bottom-wedges', 1);
      isTrue('the finished ones stay', count(lowWedges) > done);
    }
  }

  void bottomCorners() {
    says('Between those wedges go two tips and two face centres.');
    while (count(lowCorners) < 4) {
      final place = any([...lowCorners.where((p) => !now.right(p))]);
      final piece = now.want(place), done = count(lowCorners);
      String at() => corners.firstWhere((c) => now.colours(c) == piece);
      if (at().startsWith('D') && at() != place) {
        says('If a piece is at the bottom but in the wrong place, hold it at '
            'the front right and do one round. That brings it to the top.');
        hold('the piece is at the front right', () => at() == 'DFR');
        row('bottom-corners');
        isTrue('that brings it to the top', at().startsWith('U'));
      }
      says('Hold the puzzle so that the place you want to fill is at the '
          'bottom, front right.');
      hold('the place is at the front right', () => now.want('DFR') == piece);
      final twisted = at() == 'DFR';
      if (twisted) {
        says('If a tip is in its place but twisted, hold it at the front '
            'right and repeat the four turns until it looks right.');
      } else {
        says('Turn the top until the piece for it is right above that place.');
        top('the piece above its place', (e) => e.colours('UFR') == piece);
      }
      says('Then repeat these four turns until it is in and looks right:');
      var rounds = 0;
      while (!now.right('DFR')) {
        row('bottom-corners');
        if (++rounds > 6) throw GuideFault('The four turns never help');
      }
      if (!twisted) {
        says('A face centre takes one round. A tip takes one, three or five.');
        isTrue('the number of rounds',
            piece.length == 3 ? const {1, 3, 5}.contains(rounds) : rounds == 1);
      }
      isTrue('the finished ones stay',
          count(lowCorners) > done && count(lowWedges) == 4);
    }
  }

  void middle() {
    says('In the middle layer, one wedge goes between every two diamonds that '
        'are next to each other. Look on top for a wedge that is still '
        'missing there.');
    for (var looks = 0; count(midWedges) < 4; looks++) {
      if (looks > 12) throw GuideFault('The middle layer goes in circles');
      final open = [...midWedges.where((p) => !now.right(p))];
      final missing = {...open.map(now.want)}, done = count(midWedges);
      final good = [
        for (final t in topWedges)
          if (missing.contains(now.colours(t))) t,
      ];
      final goal = any(['FR', 'FL']), which = goal == 'FR' ? 0 : 1;
      if (good.isEmpty) {
        says("If none of the missing ones is on top, pick a place in the "
            "middle layer that isn't right yet and put any wedge from the top "
            'in there. That pushes out one you need.');
        final place = now.want(any(open));
        hold('that place is at the front', () =>
            now.want(goal) == place && !now.right(goal));
        go(any(['', 'U', "U'", 'U2']));
        row('middle-wedges', which);
        isTrue('that pushes out one you need',
            topWedges.any((t) => missing.contains(now.colours(t))));
        isTrue('the others stay', bottomDone && count(midWedges) >= done);
        continue;
      }
      final colour = now.colours(any(good));
      says('Hold the puzzle so that its place is at the front right, then turn '
          'the top until the wedge is at the front:');
      says('You can also hold its place at the front left. Then do the mirror image:');
      hold('its place is at the front', () => now.want(goal) == colour);
      top('the wedge at the front', (e) => e.colours('UF') == colour);
      row('middle-wedges', which);
      isTrue('the wedge is in', now.colours(goal) == colour);
      if (!now.flat(goal)) {
        says('If the wedge sticks out afterwards, do the same turns again, '
            'then U2, then the same turns once more.');
        row('middle-wedges', which);
        go('U2');
        row('middle-wedges', which);
      }
      isTrue('the finished ones stay',
          bottomDone && count(midWedges) > done);
    }
  }

  void flatFirst() {
    says('Look at the four wedges on top and ignore their colours. Count how '
        'many stick out. It is always none, two or four.');
    for (var looks = 0;; looks++) {
      if (looks > 3) throw GuideFault('The top wedges go in circles');
      final out = [...topWedges.where((p) => !now.flat(p))];
      isTrue('none, two or four', out.length.isEven);
      if (out.isEmpty) {
        says('If none sticks out, go on with the top corners.');
        return;
      }
      if (out.length == 4) {
        says('If all four stick out, turn the top a quarter. Now they all lie '
            'flat.');
        go(any(['U', "U'"]));
        isTrue('now they all lie flat', topFlat);
        continue;
      }
      if (out.join() == 'UFUB' || out.join() == 'URUL') {
        says('If two opposite each other stick out, do the turns below once '
            'and look again.');
      } else {
        says('If two next to each other stick out, hold the puzzle so that '
            'the two flat ones are at the front and on the left. Then do the '
            'turns below.');
        hold('the flat ones are at the front and on the left',
            () => now.flat('UF') && now.flat('UL'));
      }
      row('flat');
      isTrue('the lower layers stay', lowerDone);
    }
  }

  int get _home => topCorners.where(now.home).length;

  void cornerPlaces() {
    says('Now look at the two tips and two face centres on top. First each one '
        'has to get to its own place, even if it is still twisted there.');
    isTrue('two tips and two face centres',
        topCorners.where(now.isTip).length == 2);
    if (_home == 4) return;
    if (_home == 0) {
      says('If none is in its own place, start from any side and do the turns '
          'once. If there is still none, keep holding the puzzle the same way '
          'and do them once more. Then one or two are in place.');
      go(any(['', 'y', 'y2', "y'"]));
      row('places');
      if (_home == 0) row('places');
      isTrue('then one or two are in place', _home == 1 || _home == 2);
    }
    if (_home == 2) {
      says('If two are in their own place and the other two have to swap, go '
          'to Two corners look swapped. Then go on here with the tips.');
      swappedCorners();
    } else {
      _sendRound();
    }
    isTrue('the rest stays', _home == 4 && topFlat && lowerDone);
  }

  void _sendRound() {
    says('If only one is in its own place, hold the puzzle so that this one is '
        'at the front right. The other three go round, so do this once or '
        'twice:');
    hold('the one in its own place is at the front right',
        () => now.home('UFR'));
    row('places');
    if (_home < 4) row('places');
    isTrue('the three are home after one or two times', _home == 4);
  }

  /// "A tip on top is right when the colour that the top diamond doesn't have
  /// points down."
  bool _fine(String tip) {
    says("A tip on top is right when the colour that the top diamond doesn't "
        'have points down.');
    final down = now.look(tip).where((l) => l.$2.y < 0).single.$1;
    return !now.look('U').any((l) => l.$1 == down);
  }

  int _roundsUntil(bool Function() fine) {
    var rounds = 0;
    while (!fine()) {
      row('tips');
      if (++rounds > 6) throw GuideFault('The four turns never help');
    }
    return rounds;
  }

  void tips() {
    final twisted = [
      for (final p in topCorners)
        if (now.isTip(p) && !_fine(p)) now.colours(p),
    ];
    if (twisted.isEmpty) return;
    says('If a tip on top is twisted, hold the puzzle so that it is at the '
        'front right. Repeat these turns until that tip is right:');
    says('It takes two or four rounds. Always finish all four turns, even if '
        'the tip already looks right before the last one.');
    final first = any(twisted);
    hold('that tip is at the front right', () => now.colours('UFR') == first);
    bool isFine(String tip) => now.colours('UFR') == tip && _fine('UFR');
    final rounds = _roundsUntil(() => isFine(first));
    isTrue('two or four rounds', rounds == 2 || rounds == 4);
    says('The lower layers look broken now, and that is fine. Keep holding the '
        'puzzle the same way. Turn only the top until the other tip is at the '
        'front right, and repeat the same four turns there if it is twisted.');
    top('the other tip at the front right',
        (e) => e.isTip('UFR') && e.colours('UFR') != first);
    final other = now.colours('UFR');
    _roundsUntil(() => isFine(other));
    if (!lowerDone) {
      says('If the lower layers are still broken when both tips are right, '
          'turn the top until a face centre is at the front right. Repeat the '
          'four turns until the lower layers are whole.');
      top('a face centre at the front right', (e) => !e.isTip('UFR'));
      _roundsUntil(() => lowerDone);
    }
    says('At the end, turn the top until the corners are in their own places '
        'again.');
    top('the corners in their own places', (e) => topCorners.every(e.home));
    isTrue('the rest stays', count(topCorners) == 4 && topFlat && lowerDone);
  }

  // --------------------------------------------------- When it gets stuck

  void swappedCorners() {
    final out = [...topCorners.where((p) => !now.home(p))].join();
    final across = out == 'UFRUBL' || out == 'UFLUBR';
    if (across) {
      says('If the swapped ones are diagonally across from each other, do the '
          'turns from any side. After that three corners are left to send '
          'round, as in The top corners, in their places.');
      go(any(['', 'y', 'y2', "y'"]));
    } else {
      says("Two of the four corners on top sit in each other's place, and the "
          'other two are in their own. Hold the puzzle so that the swapped '
          'ones are on the right:');
      hold('the swapped ones are on the right',
          () => !now.home('UFR') && !now.home('UBR'));
    }
    final left = now.colours('UL'), right = now.colours('UR');
    final turn = now.needs('U');
    row('corners');
    says('This also swaps the left and the right wedge on top and turns the '
        'top diamond a quarter.');
    isTrue('the left and the right wedge are swapped',
        now.colours('UL') == right && now.colours('UR') == left);
    isTrue('the top diamond is turned a quarter', (now.needs('U') - turn).isOdd);
    if (across) _sendRound();
  }

  void twistedTips() {
    for (;;) {
      final out = [
        for (final c in corners)
          if (now.home(c) && !now.right(c)) now.colours(c),
      ];
      if (out.isEmpty) return;
      says('Hold the puzzle so that the tip is on top, at the front right.');
      final tip = any(out);
      holdAny('the tip is at the front right', (e) => e.colours('UFR') == tip);
      says("Two rounds of R' D' R D twist it one way, four rounds the other "
          'way. The rest of the turns puts everything else back:');
      says("If the tip isn't right after two rounds, do two more, and then "
          'only two after the U. If two tips are twisted, do one after the '
          'other.');
      final [first, u, second, back] =
          parseRow(rowsOf('tip').single.turns);
      void times(int n) {
        for (; n > 0; n--) {
          go(first.turns.join(' '));
        }
      }

      isTrue('the row is two rounds, U, four rounds, U\'',
          first.times == 2 && second.times == 4 && '${u.turns}' == '[U]' &&
              '${back.turns}' == "[U']" && '${first.turns}' == '${second.turns}');
      times(2);
      final fine = _fine('UFR');
      if (!fine) times(2);
      isTrue('the tip is right now', _fine('UFR'));
      go('U');
      times(fine ? 4 : 2);
      go("U'");
      final left = corners.where((c) => now.home(c) && !now.right(c)).length;
      isTrue('only that tip has changed', left == out.length - 1);
    }
  }

  void swappedWedges() {
    bool wrong(String p) => !now.home(p);
    for (var looks = 0; wedges.any(wrong); looks++) {
      if (looks > 2) throw GuideFault('The top wedges go in circles');
      says('Hold the puzzle so that the swapped wedges are on top and one of '
          'the top tips is at the front right. The other top tip is then at '
          "the back left. Now see which two wedges are in each other's place.");
      holdAny('the swapped wedges are on top', (e) =>
          e.isTip('UFR') &&
          wedges.every((w) => topWedges.contains(w) || e.home(w)));
      isTrue('the other top tip is at the back left', now.isTip('UBL'));
      final out = [...topWedges.where(wrong)];
      if (out.length == 4) {
        says('If all four are wrong, do any of these once and look again.');
        row('wedges', random.nextInt(3));
        isTrue('two are left', topWedges.where(wrong).length == 2);
        continue;
      }
      if (out.join() == 'UBUL') {
        says('If it is the back and the left one, turn the whole puzzle half '
            'way round and keep the same diamond on top. Now they are at the '
            'front and on the right.');
        go('y2');
      }
      final (sentence, which) = switch ([...topWedges.where(wrong)].join()) {
        'URUL' => ('Left and right:', 0),
        'UFUR' => ('Front and right:', 1),
        'UFUB' => ('Front and back:', 2),
        final other => throw GuideFault('No turns for $other'),
      };
      says(sentence);
      final before = [...sides.map(now.needs)];
      row('wedges', which);
      says('Each of these also gives two diamonds half a turn, the top one and '
          'one more.');
      final changed = [
        for (final (i, s) in sides.indexed)
          if (now.needs(s) != before[i]) (s, (now.needs(s) - before[i]).abs()),
      ];
      isTrue('two diamonds got half a turn, one of them on top',
          changed.length == 2 && changed.first == ('U', 2) &&
              changed.last.$2 == 2);
      isTrue('the wedges are right and the rest stays',
          lowerDone && count(topWedges) == 4 && count(topCorners) == 4);
    }
  }

  void diamonds() {
    List<String> quarter() => [...sides.where((s) => now.needs(s).isOdd)];
    void holdThese(String top, String? left) {
      final t = now.colours(top), l = left == null ? null : now.colours(left);
      holdAny('this diamond is on top', (e) =>
          e.colours('U') == t && (l == null || e.colours('L') == l));
    }

    for (var looks = 0; quarter().isNotEmpty; looks++) {
      if (looks > 4) throw GuideFault('The diamonds go in circles');
      final out = quarter();
      says('Start with the ones that are a quarter turn off. Their number is '
          'always even, so you fix them in pairs. Hold one of them on top and '
          'another one on the left.');
      isTrue('their number is always even', out.length.isEven);
      final pairs = [
        for (final a in out)
          for (final b in out)
            if (a != b && b != _opposite[a]) (a, b),
      ];
      if (pairs.isNotEmpty) {
        final (top, left) = any(pairs);
        holdThese(top, left);
      } else {
        says('If the last two are opposite each other, hold one of them on the '
            'left and any other diamond on top. After the turns, the two that '
            'are still off are next to each other.');
        isTrue('these are the last two', out.length == 2);
        holdThese(any([...sides.where((s) => !out.contains(s))]), any(out));
      }
      says('When the left one has to turn clockwise, seen from the left:');
      says('When the left one has to turn the other way:');
      row('diamonds', now.needs('L') == 1 ? 0 : 1);
      says('Now the left one is right, and the top one is right or half a turn '
          'off.');
      isTrue('the left one is right', now.needs('L') == 0);
      if (pairs.isNotEmpty) {
        isTrue('the top one is right or half off', now.needs('U').isEven);
      } else {
        final [a, b] = quarter();
        isTrue('the two are next to each other', _opposite[a] != b);
      }
    }
    says('Go on until no diamond is a quarter turn off.');
    for (;;) {
      final half = [...sides.where((s) => now.needs(s) == 2)];
      if (half.isEmpty) return;
      says('Then the ones that are half a turn off. Hold the puzzle with that '
          'diamond on top:');
      holdThese(any(half), null);
      row('diamonds', 2);
      isTrue('only that one has changed',
          sides.where((s) => now.needs(s) == 2).length == half.length - 1);
    }
  }
}
