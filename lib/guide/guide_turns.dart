/// The turns of the guide: rows like "(R' D' R D) ×2 U", and what the puzzle
/// looks like before and after each of them.
library;

import '../engine/geometry.dart';
import '../engine/morphix_state.dart';
import '../engine/move.dart';
import 'guide_text.dart';

/// "U", "R'" and "F2", and the slices in the middle: M, E and S.
Turn parseTurn(String word) {
  final slice = word.isEmpty ? null : Turn.slices[word[0]];
  if (slice == null) return Move.parse(word);
  return Turn(slice, Move.parse(slice.name + word.substring(1)).turns,
      layer: 0);
}

/// Turns in a row that belong together. With [times] over 1 they stand in
/// brackets.
class TurnGroup {
  const TurnGroup(this.turns, this.times, this.first);
  final List<Turn> turns;
  final int times;

  /// Counts the turns as they are written, over the whole row.
  final int first;
}

/// Splits a row as it is written.
List<TurnGroup> parseRow(String row) {
  final out = <TurnGroup>[];
  var first = 0;
  for (final m in RegExp(r'\(([^()]+)\) ×(\d)|([^()×]+)').allMatches(row)) {
    final turns = [
      for (final w in (m[1] ?? m[3]!).trim().split(' '))
        if (w.isNotEmpty) parseTurn(w),
    ];
    if (turns.isEmpty) continue;
    out.add(TurnGroup(turns, int.parse(m[2] ?? '1'), first));
    first += turns.length;
  }
  return out;
}

/// One turn of a row, in the order you do them.
class GuideStep {
  const GuideStep(this.turn, this.written, this.round, this.rounds);
  final Turn turn;

  /// Which of the written turns this is.
  final int written;

  /// The brackets, or the whole row, are done several times.
  final int round, rounds;
}

/// [state] after turning the whole puzzle in the hands, like the top.
MorphixState _turnWhole(MorphixState state, int turns) {
  if (turns % 4 == 0) return state;
  final m = Move(Side.U, turns % 4).matrix;
  return MorphixState.fromPieces(
      [for (final p in state.pieces) p.withRot(m * p.rot)]);
}

/// A picture of the guide, worked out: the puzzle after every turn, and which
/// pieces it is about.
class GuideScene {
  GuideScene(this.picture)
      : groups = parseRow(picture.turns) {
    var start = MorphixState.solved(), held = 0;
    for (final word in picture.from.split(' ')) {
      if (word.isEmpty) continue;
      if (word[0] == 'y') {
        final turns = Move.parse('U${word.substring(1)}').turns;
        start = _turnWhole(start, turns);
        held += turns;
      } else {
        start = start.apply(parseTurn(word));
      }
    }
    for (var r = 1; r <= picture.rounds; r++) {
      for (final g in groups) {
        for (var i = 1; i <= g.times; i++) {
          for (final (at, turn) in g.turns.indexed) {
            steps.add(GuideStep(
                turn,
                g.first + at,
                picture.rounds > 1 ? r : i,
                picture.rounds > 1 ? picture.rounds : g.times));
          }
        }
      }
    }
    states.add(start);
    for (final s in steps) {
      states.add(states.last.apply(s.turn));
    }

    Set<int> at(String places) => {
          for (final name in places.split(' '))
            if (name.isNotEmpty) start.pieceAt(placeOf(name))!.id,
        };
    final kind = picture.kind, mark = picture.mark;
    if (kind != null) {
      about = {
        for (final p in start.pieces)
          if (p.kind.name == const {'diamond': 'center', 'wedge': 'edge', 'centre': 'faceCorner'}[kind] ||
              p.kind.name == kind)
            p.id,
      };
    } else if (steps.isEmpty) {
      about = at(mark ?? '');
    } else if (picture.from.isNotEmpty) {
      // What the turns are about: pieces that are wrong before and right
      // afterwards. Diamonds only when there is nothing else.
      final before = wrongPieces(_turnWhole(start, -held));
      final after = wrongPieces(_turnWhole(states.last, -held));
      bool diamond(int id) => start.pieces[id].kind == PieceKind.center;
      final fixed = before.difference(after);
      final others = {...fixed.where((id) => !diamond(id))};
      about = mark != null ? at(mark) : (others.isEmpty ? fixed : others);
      // Wrong before and after: not finished yet.
      faded = picture.faded != null
          ? at(picture.faded!)
          : {...before.intersection(after).where((id) => !diamond(id))};
      return;
    }
    if (about.isEmpty) return;
    faded = {
      for (final p in start.pieces)
        if (!about.contains(p.id)) p.id,
    };
  }

  final GuidePicture picture;
  final List<TurnGroup> groups;
  final List<GuideStep> steps = [];

  /// The puzzle before the first turn, and after each one.
  final List<MorphixState> states = [];

  /// Pieces that stand out, and pieces that are shown dark.
  Set<int> about = {}, faded = {};
}

/// "UF" is the place between top and front, "UFR" a corner, "U" a diamond.
Vec3 placeOf(String name) => name
    .split('')
    .fold(const Vec3(0, 0, 0), (at, side) => at + Side.values.byName(side).normal);

/// The colours you can see on a piece, each with the way it faces.
Set<(int, Vec3)> lookOf(Piece p) {
  final least = switch (p.kind) {
    PieceKind.edge => 2,
    PieceKind.faceCorner => 3,
    _ => 1,
  };
  return {
    for (var c = 0; c < 4; c++)
      if (faceNormals[c].dot(p.home) >= least) (c, p.rot.apply(faceNormals[c])),
  };
}

/// The pieces that don't look the way they do on the solved puzzle.
Set<int> wrongPieces(MorphixState state) => {
      for (final p in state.pieces)
        if (!_same(lookOf(p),
            lookOf(Piece(0, p.position, Mat3.identity))))
          p.id,
    };

bool _same(Set<Object> a, Set<Object> b) =>
    a.length == b.length && a.containsAll(b);

/// A turn in plain words, for somebody who holds the puzzle like the picture.
String turnWords(Turn turn) {
  final part = const {
    'U': 'Top',
    'D': 'Bottom',
    'R': 'Right side',
    'L': 'Left side',
    'F': 'Front',
    'B': 'Back',
    'M': 'Slice in the middle, left to right',
    'E': 'Layer in the middle',
    'S': 'Slice in the middle, front to back',
  }[turn.letter]!;
  if (turn.turns == 2) return '$part: half a turn';
  // Where its top goes, or for all others the part that faces you.
  final upright = turn.side == Side.F || turn.side == Side.B;
  final to = turn.matrix.apply((upright ? Side.U : Side.F).normal);
  final way = to.y != 0
      ? (to.y > 0 ? 'up' : 'down')
      : (to.x > 0 ? 'right' : 'left');
  return '$part: ${upright ? 'top' : 'front'} goes $way';
}
