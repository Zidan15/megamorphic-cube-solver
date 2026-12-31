import 'cubie.dart';
import 'geometry.dart';
import 'morphix_state.dart';

/// A problem found while turning scanned stickers into a puzzle state.
class StickerIssue {
  /// Side that should be re-scanned / fixed.
  final Side side;

  /// Cell (0..8) on that side, when the problem is localised to one piece.
  final int? cell;
  final String message;
  const StickerIssue(this.side, this.cell, this.message);
  @override
  String toString() => '${side.longName}${cell == null ? '' : ' square ${cell! + 1}'}: $message';
}

class ValidationResult {
  /// Reconstructed, guaranteed-solvable state (null when invalid).
  final MorphixState? state;
  final List<StickerIssue> issues;
  const ValidationResult(this.state, this.issues);
  bool get isValid => state != null && issues.isEmpty;
}

/// Human-readable names of colour indices 0..3 (see [faceNormals]).
const List<String> colourNames = ['Yellow', 'Red', 'Blue', 'Green'];

class _Facelet {
  final Side side;
  final int cell;
  const _Facelet(this.side, this.cell);
}

class _Cand {
  /// Home slot index (cornerSlots / edgeSlots index, or Side index).
  final int home;
  final Mat3 rot;
  final List<int> pattern;
  const _Cand(this.home, this.rot, this.pattern);
}

enum _Kind { corner, edge, centre }

class _Slot {
  final _Kind kind;
  final int index;
  final List<_Facelet> facelets;
  final List<_Cand> cands;
  const _Slot(this.kind, this.index, this.facelets, this.cands);
}

final List<_Slot> _slots = () {
  List<_Facelet> faceletsAt(Vec3 p) => [
        for (final s in Side.values)
          if (p.dot(s.normal) == 1)
            _Facelet(s, List.generate(9, (c) => c).firstWhere((c) => s.cellPosition(c) == p))
      ];
  List<int> pattern(List<_Facelet> fs, Mat3 r) {
    final rt = r.transpose;
    return [
      for (final f in fs)
        for (var t = 0; t < 4; t++)
          () {
            final w = StickerIndex.samplePoint(f.side, f.cell, t);
            final h = rt.applyD(w[0], w[1], w[2]);
            return colorAtHomePoint(h[0], h[1], h[2]);
          }()
    ];
  }

  _Slot make(_Kind kind, int index, Vec3 pos, List<Vec3> homes) {
    final fs = faceletsAt(pos);
    return _Slot(kind, index, fs, [
      for (var h = 0; h < homes.length; h++)
        for (final r in allRotations)
          if (r.apply(homes[h]) == pos) _Cand(h, r, pattern(fs, r))
    ]);
  }

  return [
    for (var i = 0; i < 8; i++) make(_Kind.corner, i, cornerSlots[i], cornerSlots),
    for (var i = 0; i < 12; i++) make(_Kind.edge, i, edgeSlots[i], edgeSlots),
    for (final s in Side.values)
      () {
        final sl = make(_Kind.centre, s.index, s.normal, [s.normal]);
        return _Slot(_Kind.centre, s.index, sl.facelets,
            [for (final c in sl.cands) _Cand(s.index, c.rot, c.pattern)]);
      }(),
  ];
}();

String _square(_Facelet f) => 'square ${f.cell + 1} on the ${f.side.longName} side';

String _tipName(int corner) {
  final h = cornerSlots[corner];
  final cols = [for (var c = 0; c < 4; c++) if (faceNormals[c].dot(h) == 1) colourNames[c]];
  return 'the ${cols.join('-')} tip';
}

String _cornerName(int corner) => isTipCorner(corner)
    ? _tipName(corner)
    : 'the ${colourNames[faceCornerColor(corner)]} face centre';

String _centrePair(int side) {
  final p = _slots[20 + side].cands.first.pattern.toSet().toList()..sort();
  return p.map((c) => colourNames[c]).join('/');
}

/// Turns 216 scanned triangle colours (see [StickerIndex]) into a solvable
/// [MorphixState], choosing identities of identical edges, edge flips and
/// face-corner twists so that the result is reachable from solved.
///
/// Edge flip is visible on the real puzzle (by the wedge shape) but NOT in
/// the 216 triangle colours, so this assumes every edge is correctly oriented
/// ([MorphixState.edgeFlipAt] == 0 everywhere). If the user's edges are
/// flipped, let them mark flips in the piece editor and use [validateState].
///
/// Every problem found is reported as a [StickerIssue] pointing at the side
/// (and square, when possible) that should be re-scanned.
ValidationResult reconstructState(List<int> stickers) {
  if (stickers.length != StickerIndex.total) {
    return ValidationResult(null, [
      StickerIssue(Side.U, null,
          'Expected colours for all ${StickerIndex.total} triangles (6 sides × 9 squares × 4 triangles) '
          'but got ${stickers.length}. Scan every side.')
    ]);
  }
  final issues = <StickerIssue>[];
  final badCells = <int>{};
  for (var i = 0; i < stickers.length; i++) {
    if (stickers[i] < 0 || stickers[i] > 3) badCells.add(i ~/ StickerIndex.perCell);
  }
  if (badCells.isNotEmpty) {
    for (final bc in badCells) {
      final side = Side.values[bc ~/ 9];
      issues.add(StickerIssue(side, bc % 9,
          'The scan couldn\'t read a colour on square ${bc % 9 + 1}. Scan the ${side.longName} side again.'));
    }
    return ValidationResult(null, issues);
  }

  // Match every piece position against all real pieces / orientations.
  final matched = List<_Cand?>.filled(_slots.length, null);
  for (var si = 0; si < _slots.length; si++) {
    final slot = _slots[si];
    final obs = [
      for (final f in slot.facelets)
        for (var t = 0; t < 4; t++) stickers[StickerIndex.of(f.side, f.cell, t)]
    ];
    bool same(List<int> a) {
      for (var k = 0; k < a.length; k++) {
        if (a[k] != obs[k]) return false;
      }
      return true;
    }

    final hit = slot.cands.where((c) => same(c.pattern)).firstOrNull;
    if (hit != null) {
      matched[si] = hit;
    } else {
      issues.add(_unrecognised(slot, obs));
    }
  }

  final cornerHome = [for (var i = 0; i < 8; i++) matched[i]?.home];
  final edgeCol = [for (var i = 0; i < 12; i++) matched[8 + i] == null ? null : edgeColor(matched[8 + i]!.home)];
  _checkPieces(cornerHome, edgeCol, issues);
  _checkColourCounts(stickers, issues);
  if (issues.isNotEmpty) return ValidationResult(null, issues);

  return _build(
    cornerHome: cornerHome.cast<int>(),
    cornerCo: [
      for (var i = 0; i < 8; i++)
        cornerAxes[i].indexOf(matched[i]!.rot.apply(Vec3(0, cornerSlots[matched[i]!.home].y, 0)))
    ],
    edgeCol: edgeCol.cast<int>(),
    // Edge flip is visible only by shape, not in the stickers: assume every
    // edge is correctly oriented (the piece editor can change this).
    edgeFlip: List<int>.filled(12, 0),
    centre: [for (final s in Side.values) centreTurns(s, matched[20 + s.index]!.rot)],
    expectStickers: stickers,
  );
}

/// Checks a full state from the piece editor (which may contain swapped
/// identical edges, any face-corner twists and chosen edge flips) and turns it
/// into an equivalent solvable state: same stickers and the same physical
/// edge flips ([MorphixState.edgeFlipAt]), with identical edges relabelled
/// and face-corner twist adjusted as needed.
ValidationResult validateState(MorphixState s) {
  final issues = <StickerIssue>[];
  final slotIndex = <Vec3, int>{};
  for (var i = 0; i < _slots.length; i++) {
    slotIndex[_slotPos(i)] = i;
  }
  final at = List.generate(_slots.length, (_) => <Piece>[]);
  for (final p in s.pieces) {
    final i = allRotations.contains(p.rot) ? slotIndex[p.position] : null;
    if (i == null) {
      issues.add(StickerIssue(Side.U, null,
          'A piece is somewhere it can\'t go. Reset the piece editor and try again.'));
      return ValidationResult(null, issues);
    }
    at[i].add(p);
  }
  for (var i = 0; i < _slots.length; i++) {
    if (at[i].length == 1) continue;
    final f = _slots[i].facelets.first;
    issues.add(StickerIssue(f.side, f.cell,
        at[i].isEmpty
            ? 'A piece is missing at ${_square(f)}. Put one there.'
            : 'Two pieces are in the same spot, at ${_square(f)}. Move one of them.'));
  }
  if (issues.isNotEmpty) return ValidationResult(null, issues);
  for (final side in Side.values) {
    if (at[20 + side.index].single.home != side.normal) {
      issues.add(StickerIssue(side, 4,
          'The diamond on the ${side.longName} side belongs to a different side. Diamonds never move, '
          'so put the ${_centrePair(side.index)} diamond back here.'));
    }
  }
  if (issues.isNotEmpty) return ValidationResult(null, issues);

  final cornerHome = <int>[], cornerCo = <int>[];
  for (var i = 0; i < 8; i++) {
    final p = at[i].single;
    cornerHome.add(cornerSlots.indexOf(p.home));
    cornerCo.add(cornerAxes[i].indexOf(p.rot.apply(Vec3(0, p.home.y, 0))));
  }
  final edgeCol = <int>[], edgeFlip = <int>[];
  for (var i = 0; i < 12; i++) {
    final p = at[8 + i].single;
    edgeCol.add(edgeColor(edgeSlots.indexOf(p.home)));
    edgeFlip.add(physicalEdgeFlip(p.home, p.rot));
  }
  _checkPieces(cornerHome, edgeCol, issues);
  final stickers = s.stickers;
  _checkColourCounts(stickers, issues);
  if (issues.isNotEmpty) return ValidationResult(null, issues);
  return _build(
    cornerHome: cornerHome,
    cornerCo: cornerCo,
    edgeCol: edgeCol,
    edgeFlip: edgeFlip,
    centre: [for (final side in Side.values) centreTurns(side, at[20 + side.index].single.rot)],
    expectStickers: stickers,
  );
}

Vec3 _slotPos(int i) => i < 8
    ? cornerSlots[i]
    : i < 20
        ? edgeSlots[i - 8]
        : Side.values[i - 20].normal;

/// Every corner exactly once, exactly 3 edges per colour.
void _checkPieces(List<int?> cornerHome, List<int?> edgeCol, List<StickerIssue> issues) {
  final cornerSlotsOf = List.generate(8, (_) => <int>[]);
  for (var i = 0; i < 8; i++) {
    final h = cornerHome[i];
    if (h != null) cornerSlotsOf[h].add(i);
  }
  final missing = [for (var h = 0; h < 8; h++) if (cornerSlotsOf[h].isEmpty) _cornerName(h)];
  for (var h = 0; h < 8; h++) {
    final at = cornerSlotsOf[h];
    if (at.length < 2) continue;
    for (final i in at) {
      final f = _slots[i].facelets.first;
      final others = [for (final j in at) if (j != i) _square(_slots[j].facelets.first)];
      issues.add(StickerIssue(
          f.side,
          f.cell,
          'This piece looks like ${_cornerName(h)}, but so does the piece at '
          '${others.join(' and ')}. Each tip and face centre exists only once, so one of them was scanned wrongly'
          '${missing.isEmpty ? '' : ' (not found anywhere: ${missing.join(', ')})'}. '
          'Scan the ${f.side.longName} side again.'));
    }
  }
  for (var c = 0; c < 4; c++) {
    final at = [for (var i = 0; i < 12; i++) if (edgeCol[i] == c) i];
    if (at.length <= 3) continue;
    final f = _slots[8 + at.last].facelets.first;
    issues.add(StickerIssue(
        f.side,
        f.cell,
        'There are ${at.length} ${colourNames[c]} wedges, but the puzzle has only 3. '
        'One of them (maybe this one) was scanned wrongly. Scan the ${f.side.longName} side again.'));
  }
}

void _checkColourCounts(List<int> stickers, List<StickerIssue> issues) {
  final counts = List<int>.filled(4, 0);
  for (final c in stickers) {
    counts[c]++;
  }
  final off = [for (var c = 0; c < 4; c++) if (counts[c] != 54) c];
  if (off.isEmpty) return;
  Side side;
  if (issues.isNotEmpty) {
    side = issues.first.side;
  } else {
    // Blame the side holding the most triangles of an over-counted colour.
    final c = off.firstWhere((c) => counts[c] > 54, orElse: () => off.first);
    int onSide(Side s) => [
          for (var k = 0; k < 36; k++) stickers[s.index * 36 + k]
        ].where((x) => x == c).length;
    side = Side.values.reduce((a, b) => onSide(b) > onSide(a) ? b : a);
  }
  final found = off.map((c) => '${counts[c]} ${colourNames[c]} triangles').toList();
  final list = found.length == 1
      ? found.first
      : '${found.sublist(0, found.length - 1).join(', ')} and ${found.last}';
  issues.add(StickerIssue(
      side,
      null,
      'The colour totals don\'t add up: found $list, but every colour should appear '
      'exactly 54 times. Scan the ${side.longName} side again.'));
}

/// Builds a reachable [CubieCube] from per-slot piece data, choosing the
/// invisible / interchangeable degrees of freedom, and checks the parities
/// that can't be fixed that way.
ValidationResult _build({
  required List<int> cornerHome,
  required List<int> cornerCo,
  required List<int> edgeCol,
  required List<int> edgeFlip,
  required List<int> centre,
  required List<int> expectStickers,
}) {
  final issues = <StickerIssue>[];
  final cube = CubieCube.solved();
  for (var i = 0; i < 8; i++) {
    cube.cp[i] = cornerHome[i];
    cube.co[i] = cornerCo[i];
  }
  final twist = cube.twistSum;
  if (twist != 0) {
    // Face-corner twist is invisible: let one face-corner absorb the tips' twist.
    final fc = List.generate(8, (i) => i).firstWhere((i) => !isTipCorner(cube.cp[i]));
    cube.co[fc] = (cube.co[fc] + 3 - twist) % 3;
  }
  // Identical edges: label each colour's pieces (home slot where possible).
  final edgeSlotsOfColour = [
    for (var c = 0; c < 4; c++) [for (var i = 0; i < 12; i++) if (edgeCol[i] == c) i]
  ];
  for (var c = 0; c < 4; c++) {
    final at = edgeSlotsOfColour[c];
    final homes = [for (var h = 0; h < 12; h++) if (edgeColor(h) == c) h];
    final free = homes.where((h) => !at.contains(h)).toList();
    for (final i in at) {
      cube.ep[i] = homes.contains(i) ? i : free.removeAt(0);
    }
  }
  if (cube.edgeParity != cube.cornerParity) {
    // Swapping two identical edges is invisible.
    final at = edgeSlotsOfColour[0];
    final tmp = cube.ep[at[0]];
    cube.ep[at[0]] = cube.ep[at[1]];
    cube.ep[at[1]] = tmp;
  }
  // Keep the physical flips; Kociemba orientation depends on the labels.
  for (var i = 0; i < 12; i++) {
    cube.eo[i] = edgeFlip[i] ^ edgeFlipOffset[i] ^ edgeFlipOffset[cube.ep[i]];
  }
  if (cube.flipSum != 0) {
    final flipped = [for (var i = 0; i < 12; i++) if (edgeFlip[i] == 1) i];
    final f = _slots[8 + (flipped.isEmpty ? 0 : flipped.first)].facelets.first;
    issues.add(StickerIssue(
        f.side,
        f.cell,
        'One wedge looks flipped, which can\'t happen on a real puzzle. Check which way the wedges lean '
        '(each wedge should lean toward the face centre of its colour, not toward a tip)'
        '${flipped.isEmpty ? '' : ', starting with the wedge at ${_square(f)}'}.'));
  }
  for (var s = 0; s < 6; s++) {
    cube.ce[s] = centre[s];
  }
  if (cube.centreSum % 2 != cube.cornerParity) {
    final odd = [for (final s in Side.values) if (cube.ce[s.index].isOdd) s];
    // No diamond twisted at all: two tips/face centres must be swapped.
    if (odd.isEmpty) {
      issues.add(const StickerIssue(
          Side.U,
          4,
          'Two tips or face centres are swapped, which can\'t happen on a real '
          'puzzle. Check the tips and face centres.'));
      return ValidationResult(null, issues);
    }
    final first = odd.first;
    final rest = odd.skip(1).map((s) => s.longName).toList();
    issues.add(StickerIssue(
        first,
        4,
        'A diamond looks twisted by a quarter turn, which can\'t happen on a real puzzle. '
        'Scan the ${first.longName} side again'
        '${rest.isEmpty ? '' : ' (if that looks right, check the diamond on the ${rest.join(', ')} side${rest.length > 1 ? 's' : ''})'}. '
        'Two swapped tips or face centres can also cause this.'));
  }
  if (issues.isNotEmpty) return ValidationResult(null, issues);

  final state = cube.toState();
  final got = state.stickers;
  for (var i = 0; i < got.length; i++) {
    if (got[i] != expectStickers[i]) {
      final side = StickerIndex.sideOf(i);
      return ValidationResult(null, [
        StickerIssue(side, StickerIndex.cellOf(i),
            'Something about this square doesn\'t add up. Scan the ${side.longName} side again.')
      ]);
    }
  }
  return ValidationResult(state, const []);
}

StickerIssue _unrecognised(_Slot slot, List<int> obs) {
  // Closest real piece: blame the square that disagrees with it most.
  var bestMis = 1 << 30;
  late List<int> bestPerFacelet;
  _Cand? best;
  for (final c in slot.cands) {
    final per = List<int>.filled(slot.facelets.length, 0);
    var mis = 0;
    for (var k = 0; k < obs.length; k++) {
      if (obs[k] != c.pattern[k]) {
        per[k ~/ 4]++;
        mis++;
      }
    }
    if (mis < bestMis) {
      bestMis = mis;
      bestPerFacelet = per;
      best = c;
    }
  }
  var fi = 0;
  for (var k = 1; k < bestPerFacelet.length; k++) {
    if (bestPerFacelet[k] > bestPerFacelet[fi]) fi = k;
  }
  final f = slot.facelets[fi];
  final rescan = 'Scan the ${f.side.longName} side again.';
  switch (slot.kind) {
    case _Kind.corner:
      return StickerIssue(f.side, f.cell,
          'The tip or face centre at this spot shows a colour combination that doesn\'t exist on this puzzle '
          '(closest match: ${_cornerName(best!.home)}). $rescan');
    case _Kind.edge:
      return StickerIssue(f.side, f.cell,
          'This wedge should be one solid colour, but it isn\'t. $rescan');
    case _Kind.centre:
      final want = _centrePair(slot.index);
      final own = best!.pattern.toSet();
      final seen = obs.toSet();
      final rightColours = own.length == seen.length && own.containsAll(seen);
      final looksLikeOtherCentre = !rightColours &&
          _slots.sublist(20).any((s) => s.cands.any((c) {
                for (var k = 0; k < obs.length; k++) {
                  if (c.pattern[k] != obs[k]) return false;
                }
                return true;
              }));
      final name = f.side.longName;
      if (rightColours) {
        return StickerIssue(f.side, f.cell,
            'The diamond of the $name side should be split into two halves ($want), '
            'but the scanned triangles don\'t form that pattern. $rescan');
      }
      return StickerIssue(
          f.side,
          f.cell,
          'The diamond of the $name side should be split into $want, but it shows '
          '${(seen.toList()..sort()).map((c) => colourNames[c]).join('/')}. '
          '${looksLikeOtherCentre ? 'Hold the puzzle the way the picture shows, then scan' : 'Scan'} '
          'the $name side again.');
  }
}
