/// Piece-level description of a Mastermorphix for the 3D piece editor.
///
/// A [PuzzleAssignment] says, for each of the 26 visible cubie positions
/// ("slots"), which piece sits there and how it is turned, restricted to what
/// can actually be SEEN: options that look identical (face-corner twist, edge
/// flip, which of the 3 identical edges) are merged into one [SlotOption].
/// While editing, the assignment may be physically impossible (duplicated or
/// missing pieces); [PuzzleAssignment.validate] explains what is wrong and
/// [PuzzleAssignment.toSolvableState] fills the invisible details so that the
/// result can be solved.
///
/// Slots are indexed like [MorphixState.homes] (slot i is where piece i lives
/// when solved). All colours are MODEL colour indices 0..3 (-1 = unknown).
library;

import 'cubie.dart';
import 'geometry.dart';
import 'morphix_state.dart';
import 'validation.dart';

/// What kind of position a slot is in the 3x3x3 mechanism.
enum SlotKind { corner, edge, centre }

/// One visually distinct way of filling a slot.
class SlotOption {
  const SlotOption._(
      this.slot, this.index, this.pieceId, this.rot, this.pattern, this.pieceIds);

  /// Slot index (into [MorphixState.homes]).
  final int slot;

  /// Index of this option in [PuzzleAssignment.optionsForIndex] of [slot].
  final int index;

  /// Representative piece (id = index into [MorphixState.homes]).
  final int pieceId;

  /// Representative rotation (`rot.apply(home) == slot position`).
  final Mat3 rot;

  /// Model colours of the slot's triangles (see [AssignmentSlots.stickerIndices]).
  final List<int> pattern;

  /// Every piece that can produce this appearance (e.g. all 3 Blue edges).
  final Set<int> pieceIds;

  Vec3 get home => MorphixState.homes[pieceId];
  Vec3 get position => MorphixState.homes[slot];
  PieceKind get pieceKind => Piece(pieceId, home, rot).kind;
  Piece get piece => Piece(pieceId, home, rot);

  /// Colours carried by the piece (tips: 3, centres: 2, others: 1), sorted.
  List<int> get pieceColours => pieceColoursOf(pieceId);

  /// Wedge tilt of an edge option: 0 when the coloured face tilts like the
  /// edge that sits in this slot when solved, 1 when flipped; -1 otherwise.
  int get edgeFlip => pieceKind == PieceKind.edge ? edgeFlipOf(slot, pieceId, rot) : -1;

  /// Clockwise quarter turns of a centre option (0..3), -1 otherwise.
  int get centreTurns {
    if (pieceKind != PieceKind.center) return -1;
    final side = Side.values.firstWhere((s) => s.normal == position);
    return _centreTurns(side, rot);
  }

  /// Short human-readable name, e.g. "Red-Blue-Green tip", "Blue edge".
  String describe([String Function(int model) name = defaultColourName]) {
    final cols = pieceColours.map(name).toList();
    switch (pieceKind) {
      case PieceKind.tip:
        return '${cols.join('-')} tip';
      case PieceKind.faceCorner:
        return '${cols.single} face centre';
      case PieceKind.edge:
        return '${cols.single} wedge${edgeFlip == 1 ? ' (flipped)' : ''}';
      case PieceKind.center:
        final t = centreTurns;
        return '${cols.join('/')} diamond'
            '${t == 0 ? '' : ', turned ${const ['', '90° clockwise', '180°', '90° counter-clockwise'][t]}'}';
    }
  }

  @override
  bool operator ==(Object other) =>
      other is SlotOption && other.slot == slot && other.index == index;
  @override
  int get hashCode => slot * 64 + index;
  @override
  String toString() => 'SlotOption(slot $position, ${describe()})';
}

String defaultColourName(int model) =>
    model >= 0 && model < 4 ? colourNames[model] : 'Unknown';

/// Colours carried by piece [id] (sorted).
List<int> pieceColoursOf(int id) {
  final h = MorphixState.homes[id];
  final p = Piece(id, h, Mat3.identity);
  switch (p.kind) {
    case PieceKind.tip:
      return [for (var c = 0; c < 4; c++) if (faceNormals[c].dot(h) == 1) c];
    case PieceKind.faceCorner:
      return [for (var c = 0; c < 4; c++) if (faceNormals[c] == h) c];
    case PieceKind.edge:
      return [for (var c = 0; c < 4; c++) if (faceNormals[c].dot(h) == 2) c];
    case PieceKind.center:
      return [for (var c = 0; c < 4; c++) if (faceNormals[c].dot(h) == 1) c];
  }
}

int _centreTurns(Side side, Mat3 rot) => centreTurns(side, rot);

/// Wedge tilt (visible shape) of edge piece [id] turned by [rot] in edge
/// [slot]: 0 when its coloured face ends up with the same normal as the face
/// of the edge that belongs in [slot], 1 otherwise. On every reachable
/// puzzle the number of flipped edges is even.
int edgeFlipOf(int slot, int id, Mat3 rot) {
  final want = faceNormals[pieceColoursOf(slot).single];
  return rot.apply(faceNormals[pieceColoursOf(id).single]) == want ? 0 : 1;
}

/// Number of flipped edges (see [edgeFlipOf]) in [state].
int edgeFlipCount(MorphixState state) {
  var f = 0;
  for (final p in state.pieces) {
    if (p.kind != PieceKind.edge) continue;
    f += edgeFlipOf(MorphixState.homes.indexOf(p.position), p.id, p.rot);
  }
  return f;
}

/// Static per-slot tables (positions, sticker indices, options).
class AssignmentSlots {
  AssignmentSlots._();

  static List<Vec3> get positions => MorphixState.homes;
  static int get count => MorphixState.homes.length;

  static int indexOf(Vec3 pos) => MorphixState.homes.indexOf(pos);

  static SlotKind kindOf(int slot) => switch (positions[slot].nonZero) {
        3 => SlotKind.corner,
        2 => SlotKind.edge,
        _ => SlotKind.centre,
      };

  /// Flat [StickerIndex] indices of the slot's visible triangles, grouped by
  /// facelet (4 triangles each).
  static final List<List<int>> stickerIndices = [
    for (final p in MorphixState.homes)
      [
        for (final s in Side.values)
          if (p.dot(s.normal) == 1)
            for (var t = 0; t < 4; t++)
              StickerIndex.of(s,
                  List.generate(9, (c) => c).firstWhere((c) => s.cellPosition(c) == p), t)
      ]
  ];

  static List<int> _pattern(int slot, Mat3 rot) {
    final rt = rot.transpose;
    return [
      for (final i in stickerIndices[slot])
        () {
          final w = StickerIndex.samplePoint(
              StickerIndex.sideOf(i), StickerIndex.cellOf(i), StickerIndex.triOf(i));
          final h = rt.applyD(w[0], w[1], w[2]);
          return colorAtHomePoint(h[0], h[1], h[2]);
        }()
    ];
  }

  /// Visually distinct options per slot.
  static final List<List<SlotOption>> options = [
    for (var s = 0; s < MorphixState.homes.length; s++) _buildOptions(s)
  ];

  static List<SlotOption> _buildOptions(int slot) {
    final pos = MorphixState.homes[slot];
    final kind = kindOf(slot);
    // (pieceId, rot, pattern, preference: lower is better)
    final members = <(int, Mat3, List<int>, int)>[];
    for (var id = 0; id < MorphixState.homes.length; id++) {
      final h = MorphixState.homes[id];
      if (h.nonZero != pos.nonZero) continue;
      if (kind == SlotKind.centre && h != pos) continue; // centres never move
      for (final r in allRotations) {
        if (r.apply(h) != pos) continue;
        var pref = id == slot ? 0 : 4;
        if (kind == SlotKind.corner) {
          final ci = cornerSlots.indexOf(pos);
          if (cornerAxes[ci].indexOf(r.apply(Vec3(0, h.y, 0))) != 0) pref += 1;
        } else if (kind == SlotKind.edge) {
        }
        members.add((id, r, _pattern(slot, r), pref));
      }
    }
    final groups = <String, List<(int, Mat3, List<int>, int)>>{};
    for (final m in members) {
      final tilt = kind == SlotKind.edge ? edgeFlipOf(slot, m.$1, m.$2) : 0;
      (groups['${m.$3.join()}/$tilt'] ??= []).add(m);
    }
    final out = <SlotOption>[];
    final keys = groups.keys.toList();
    if (kind == SlotKind.edge) {
      // Order edge options by colour, then unflipped before flipped.
      int colourOf(String k) => pieceColoursOf(groups[k]!.first.$1).single;
      keys.sort((a, b) {
        final c = colourOf(a).compareTo(colourOf(b));
        return c != 0 ? c : a.compareTo(b);
      });
    }
    for (final g in keys.map((k) => groups[k]!)) {
      final sorted = [...g]..sort((a, b) {
          final c = a.$4.compareTo(b.$4);
          return c != 0 ? c : a.$1.compareTo(b.$1);
        });
      final best = sorted.first;
      out.add(SlotOption._(slot, out.length, best.$1, best.$2,
          List.unmodifiable(best.$3), {for (final m in g) m.$1}));
    }
    return List.unmodifiable(out);
  }

  /// Rotation for edge piece [id] at [slot] that looks exactly like
  /// option [o] (same colours and same wedge tilt).
  static Mat3 _rotFor(int id, int slot, SlotOption o) {
    final pos = MorphixState.homes[slot];
    return allRotations.firstWhere((r) =>
        r.apply(MorphixState.homes[id]) == pos &&
        edgeFlipOf(slot, id, r) == o.edgeFlip);
  }
}

/// A problem with an assignment, attached to the slots involved.
class SlotIssue {
  final List<Vec3> slots;
  final String message;

  /// All pieces are there, but no turns lead to this. It is a mistake in the
  /// entry, or the puzzle was put together the wrong way.
  final bool parity;
  const SlotIssue(this.slots, this.message, {this.parity = false});
  @override
  String toString() => 'SlotIssue($slots: $message)';
}

class AssignmentReport {
  /// Solvable state with invisible details filled in (null when invalid).
  final MorphixState? state;
  final List<SlotIssue> issues;
  const AssignmentReport(this.state, this.issues);
  bool get isValid => state != null && issues.isEmpty;

  /// Every slot mentioned by an issue.
  Set<Vec3> get slots => {for (final i in issues) ...i.slots};
}

/// Human-readable location of a slot, e.g. "Top-Front-Right corner".
String slotName(Vec3 p) {
  final parts = [
    if (p.y > 0) 'Top',
    if (p.y < 0) 'Bottom',
    if (p.z > 0) 'Front',
    if (p.z < 0) 'Back',
    if (p.x > 0) 'Right',
    if (p.x < 0) 'Left',
  ];
  final kind = switch (p.nonZero) { 3 => 'tip/face centre', 2 => 'wedge', _ => 'diamond' };
  return '${parts.join('-')} $kind';
}

/// Which piece (visually) sits in each slot. Immutable.
class PuzzleAssignment {
  PuzzleAssignment._(List<int> choice, List<double> confidence)
      : _choice = List.unmodifiable(choice),
        _confidence = List.unmodifiable(confidence);

  final List<int> _choice; // option index per slot
  final List<double> _confidence;

  /// Confidence below which a slot is listed as "needs checking".
  static const double checkThreshold = 0.6;

  factory PuzzleAssignment.solved() => PuzzleAssignment.fromState(MorphixState.solved());

  /// Exact visual description of [state] (confidence 1 everywhere).
  factory PuzzleAssignment.fromState(MorphixState state) {
    final st = state.stickers;
    return PuzzleAssignment._([
      for (var s = 0; s < AssignmentSlots.count; s++)
        () {
          final obs = [for (final i in AssignmentSlots.stickerIndices[s]) st[i]];
          if (AssignmentSlots.kindOf(s) != SlotKind.edge) return _bestOption(s, obs).index;
          final p = state.pieceAt(MorphixState.homes[s])!;
          final flip = edgeFlipOf(s, p.id, p.rot);
          final colour = pieceColoursOf(p.id).single;
          return AssignmentSlots.options[s]
              .firstWhere((o) => o.pieceColours.single == colour && o.edgeFlip == flip)
              .index;
        }()
    ], List.filled(AssignmentSlots.count, 1.0));
  }

  static SlotOption _bestOption(int slot, List<int> obs) {
    SlotOption? best;
    var bestCost = 1 << 30;
    for (final o in AssignmentSlots.options[slot]) {
      final c = _mismatch(o.pattern, obs);
      if (c < bestCost) {
        bestCost = c;
        best = o;
      }
    }
    return best!;
  }

  static int _mismatch(List<int> pattern, List<int> obs) {
    var c = 0;
    for (var k = 0; k < pattern.length; k++) {
      if (obs[k] >= 0 && obs[k] != pattern[k]) c++;
    }
    return c;
  }

  /// Best guess from 216 MODEL sticker colours (-1 = unknown).
  ///
  /// Corners and edges are assigned globally (each corner piece once, 3 edges
  /// per colour) minimising disagreeing triangles; slots without information
  /// get a plausible unused piece. Confidence per slot is in 0..1.
  factory PuzzleAssignment.guessFromStickers(List<int> stickers) {
    assert(stickers.length == StickerIndex.total);
    final n = AssignmentSlots.count;
    final obs = [
      for (var s = 0; s < n; s++)
        [for (final i in AssignmentSlots.stickerIndices[s]) stickers[i] < 0 || stickers[i] > 3 ? -1 : stickers[i]]
    ];
    final choice = List<int>.filled(n, 0);
    final cost = [
      for (var s = 0; s < n; s++)
        [for (final o in AssignmentSlots.options[s]) _mismatch(o.pattern, obs[s])]
    ];

    // --- Corners: bitmask DP over the 8 corner pieces.
    final cSlots = [for (var s = 0; s < n; s++) if (AssignmentSlots.kindOf(s) == SlotKind.corner) s];
    final cPieces = List.of(cSlots); // corner piece ids == corner slot ids
    // best option per (slot, piece) and its weighted cost
    final bestOpt = List.generate(8, (_) => List<int>.filled(8, -1));
    final w = List.generate(8, (_) => List<int>.filled(8, 1 << 20));
    for (var i = 0; i < 8; i++) {
      final s = cSlots[i];
      final slotIsTip = _isTipPos(MorphixState.homes[s]);
      for (final o in AssignmentSlots.options[s]) {
        for (var j = 0; j < 8; j++) {
          if (!o.pieceIds.contains(cPieces[j])) continue;
          final pieceIsTip = _isTipPos(MorphixState.homes[cPieces[j]]);
          final v = cost[s][o.index] * 100 + (pieceIsTip == slotIsTip ? 0 : 1);
          if (v < w[i][j]) {
            w[i][j] = v;
            bestOpt[i][j] = o.index;
          }
        }
      }
    }
    final dp = List<int>.filled(256, 1 << 30);
    final from = List<int>.filled(256, -1);
    dp[0] = 0;
    for (var mask = 0; mask < 256; mask++) {
      if (dp[mask] >= 1 << 30) continue;
      final i = _popcount(mask);
      if (i >= 8) continue;
      for (var j = 0; j < 8; j++) {
        if (mask & (1 << j) != 0) continue;
        final v = dp[mask] + w[i][j];
        if (v < dp[mask | (1 << j)]) {
          dp[mask | (1 << j)] = v;
          from[mask | (1 << j)] = j;
        }
      }
    }
    var mask = 255;
    for (var i = 7; i >= 0; i--) {
      final j = from[mask];
      choice[cSlots[i]] = bestOpt[i][j];
      mask &= ~(1 << j);
    }

    // --- Edges: DP over per-colour counts (exactly 3 per colour).
    final eSlots = [for (var s = 0; s < n; s++) if (AssignmentSlots.kindOf(s) == SlotKind.edge) s];
    int optOfColour(int s, int c) =>
        AssignmentSlots.options[s]
            .firstWhere((o) => o.pieceColours.single == c && o.edgeFlip == 0)
            .index;
    int ew(int s, int c) =>
        cost[s][optOfColour(s, c)] * 100 + (pieceColoursOf(s).single == c ? 0 : 1);
    // state = counts encoded base 4
    var layer = <int, int>{0: 0};
    final back = <Map<int, (int, int)>>[]; // per slot: newState -> (prevState, colour)
    for (final s in eSlots) {
      final next = <int, int>{};
      final b = <int, (int, int)>{};
      for (final e in layer.entries) {
        for (var c = 0; c < 4; c++) {
          final cnt = (e.key >> (2 * c)) & 3;
          if (cnt >= 3) continue;
          final ns = e.key + (1 << (2 * c));
          final v = e.value + ew(s, c);
          if (v < (next[ns] ?? 1 << 30)) {
            next[ns] = v;
            b[ns] = (e.key, c);
          }
        }
      }
      back.add(b);
      layer = next;
    }
    var st = 0;
    for (var c = 0; c < 4; c++) {
      st += 3 << (2 * c);
    }
    for (var k = eSlots.length - 1; k >= 0; k--) {
      final (prev, c) = back[k][st]!;
      choice[eSlots[k]] = optOfColour(eSlots[k], c);
      st = prev;
    }

    // --- Centres: independent, prefer the unturned orientation on ties.
    final zSlots = [for (var s = 0; s < n; s++) if (AssignmentSlots.kindOf(s) == SlotKind.centre) s];
    for (final s in zSlots) {
      var best = 0;
      for (final o in AssignmentSlots.options[s]) {
        final a = cost[s][o.index], b = cost[s][best];
        if (a < b || (a == b && o.centreTurns == 0)) best = o.index;
      }
      choice[s] = best;
    }

    // Centre parity must match corner parity; fix a centre whose orientation
    // is ambiguous anyway (no extra disagreeing triangles).
    final forced = <int>{};
    final probe = PuzzleAssignment._(choice, List.filled(n, 1));
    if (probe._centreParityBroken()) {
      int? bestS, bestO;
      var bestExtra = 1 << 30;
      for (final s in zSlots) {
        final cur = AssignmentSlots.options[s][choice[s]];
        for (final o in AssignmentSlots.options[s]) {
          if ((o.centreTurns - cur.centreTurns).isEven) continue;
          final extra = cost[s][o.index] - cost[s][cur.index];
          if (extra < bestExtra) {
            bestExtra = extra;
            bestS = s;
            bestO = o.index;
          }
        }
      }
      if (bestS != null && bestExtra == 0) {
        choice[bestS] = bestO!;
        forced.add(bestS);
      }
    }

    // --- Confidence.
    final conf = List<double>.filled(n, 0);
    for (var s = 0; s < n; s++) {
      final known = obs[s].where((c) => c >= 0).length;
      if (known == 0) continue;
      final c = cost[s][choice[s]];
      var alt = 1 << 30;
      final mine = AssignmentSlots.options[s][choice[s]].pattern;
      for (var k = 0; k < cost[s].length; k++) {
        // Options that differ only in invisible-to-the-scanner shape (edge
        // flip) are not alternatives the stickers could rule out.
        if (_samePattern(AssignmentSlots.options[s][k].pattern, mine)) continue;
        if (cost[s][k] < alt) alt = cost[s][k];
      }
      final margin = alt - c;
      double v;
      if (c > 0) {
        v = 0.5 * (1 - c / known);
      } else if (margin >= 2) {
        v = 1.0;
      } else if (margin == 1) {
        v = 0.75;
      } else {
        v = 0.35;
      }
      if (forced.contains(s)) v = v < 0.4 ? v : 0.4;
      conf[s] = v;
    }
    return PuzzleAssignment._(choice, conf);
  }

  static bool _samePattern(List<int> a, List<int> b) {
    for (var k = 0; k < a.length; k++) {
      if (a[k] != b[k]) return false;
    }
    return true;
  }

  static bool _isTipPos(Vec3 p) => p.x * p.y * p.z > 0;

  static int _popcount(int x) {
    var c = 0;
    while (x != 0) {
      c += x & 1;
      x >>= 1;
    }
    return c;
  }

  // ---------------------------------------------------------------- queries

  /// Visually distinct options for the slot at [slot].
  static List<SlotOption> candidatesFor(Vec3 slot) =>
      AssignmentSlots.options[AssignmentSlots.indexOf(slot)];

  static List<SlotOption> optionsForIndex(int slot) => AssignmentSlots.options[slot];

  SlotOption optionAt(Vec3 slot) => optionAtIndex(AssignmentSlots.indexOf(slot));
  SlotOption optionAtIndex(int slot) => AssignmentSlots.options[slot][_choice[slot]];

  double confidenceAt(Vec3 slot) => _confidence[AssignmentSlots.indexOf(slot)];

  /// Slots whose content was guessed with low confidence.
  Set<Vec3> get uncertainSlots => {
        for (var s = 0; s < AssignmentSlots.count; s++)
          if (_confidence[s] < checkThreshold) MorphixState.homes[s]
      };

  /// Slots the scanner never saw at all (no known sticker): their content is
  /// only a guess, so they must be checked by the user.
  Set<Vec3> get unscannedSlots => {
        for (var s = 0; s < AssignmentSlots.count; s++)
          if (_confidence[s] == 0) MorphixState.homes[s]
      };

  /// Slots the scanner saw but was not sure about (a double-check is nice,
  /// but they do not block solving).
  Set<Vec3> get unsureSlots => {
        for (var s = 0; s < AssignmentSlots.count; s++)
          if (_confidence[s] > 0 && _confidence[s] < checkThreshold)
            MorphixState.homes[s]
      };

  /// Marks every never-scanned slot as checked by the user (confidence 1).
  PuzzleAssignment confirmedUnscanned() {
    final c = List.of(_confidence);
    for (var s = 0; s < c.length; s++) {
      if (c[s] == 0) c[s] = 1.0;
    }
    return PuzzleAssignment._(List.of(_choice), c);
  }

  /// Replaces the content of [slot] (confidence becomes 1).
  PuzzleAssignment withSlot(Vec3 slot, SlotOption option) {
    final s = AssignmentSlots.indexOf(slot);
    if (option.slot != s) {
      throw ArgumentError('Option $option does not belong to slot $slot');
    }
    final c = List.of(_choice)..[s] = option.index;
    final f = List.of(_confidence)..[s] = 1.0;
    return PuzzleAssignment._(c, f);
  }

  /// Sets which way the wedges lean, which the sticker colours cannot show:
  /// slot -> (flip, how sure the photos were, 0..1). A single wedge leaning
  /// wrong makes a puzzle impossible; then the least sure one that solves
  /// that is turned and left marked to check.
  PuzzleAssignment withWedgeLeans(Map<Vec3, (int, double)> leans) {
    const unsure = checkThreshold / 2;
    PuzzleAssignment lean(PuzzleAssignment a, Vec3 slot, int flip, bool sure) {
      final s = AssignmentSlots.indexOf(slot);
      final cur = a.optionAtIndex(s);
      final want = AssignmentSlots.options[s].firstWhere((o) =>
          o.pieceColours.single == cur.pieceColours.single &&
          o.edgeFlip == flip);
      final c = List.of(a._choice)..[s] = want.index;
      final f = List.of(a._confidence);
      if (!sure && f[s] > unsure) f[s] = unsure;
      return PuzzleAssignment._(c, f);
    }

    var out = this;
    leans.forEach((slot, l) => out = lean(out, slot, l.$1, l.$2 >= 0.15));
    String name(int m) => '$m';
    if (out.validate(name).isValid) return out;
    final order = leans.keys.toList()
      ..sort((a, b) => leans[a]!.$2.compareTo(leans[b]!.$2));
    for (final slot in order) {
      final t = lean(out, slot, 1 - leans[slot]!.$1, false);
      if (t.validate(name).isValid) return t;
    }
    return out;
  }

  /// Marks [slot] as checked by the user (confidence 1).
  PuzzleAssignment confirmed(Vec3 slot) => withSlot(slot, optionAt(slot));

  /// 216 MODEL sticker colours of this assignment.
  List<int> get stickers {
    final out = List<int>.filled(StickerIndex.total, 0);
    for (var s = 0; s < AssignmentSlots.count; s++) {
      final o = optionAtIndex(s);
      final idx = AssignmentSlots.stickerIndices[s];
      for (var k = 0; k < idx.length; k++) {
        out[idx[k]] = o.pattern[k];
      }
    }
    return out;
  }

  /// Always-renderable state (one piece per slot, even when pieces are
  /// duplicated or missing). Identical edges get distinct ids when possible.
  MorphixState toMorphixState() {
    final n = AssignmentSlots.count;
    final ids = [for (var s = 0; s < n; s++) optionAtIndex(s).pieceId];
    // Distribute the 3 edge pieces of each colour over that colour's slots.
    for (var c = 0; c < 4; c++) {
      final homes = [
        for (var s = 0; s < n; s++)
          if (AssignmentSlots.kindOf(s) == SlotKind.edge && pieceColoursOf(s).single == c) s
      ];
      final at = [
        for (var s = 0; s < n; s++)
          if (AssignmentSlots.kindOf(s) == SlotKind.edge && optionAtIndex(s).pieceColours.single == c) s
      ];
      final free = homes.where((h) => !at.contains(h)).toList();
      for (final s in at) {
        ids[s] = homes.contains(s) ? s : (free.isNotEmpty ? free.removeAt(0) : homes.first);
      }
    }
    final pieces = <Piece>[
      for (var s = 0; s < n; s++)
        () {
          final o = optionAtIndex(s);
          final id = ids[s];
          final rot = id == o.pieceId ? o.rot : AssignmentSlots._rotFor(id, s, o);
          return Piece(id, MorphixState.homes[id], rot);
        }()
    ];
    if (pieces.map((p) => p.id).toSet().length == n) {
      pieces.sort((a, b) => a.id.compareTo(b.id));
    }
    return MorphixState.fromPieces(pieces);
  }

  bool _centreParityBroken() {
    final cp = <int>[];
    for (final pos in cornerSlots) {
      cp.add(cornerSlots.indexOf(optionAt(pos).home));
    }
    if (cp.toSet().length != 8) return false; // reported elsewhere
    var sum = 0;
    for (final side in Side.values) {
      sum += optionAt(side.normal).centreTurns;
    }
    return sum % 2 != permParity(cp);
  }

  /// Checks that the assignment is a real, solvable puzzle.
  AssignmentReport validate([String Function(int model) name = defaultColourName]) {
    final issues = <SlotIssue>[];
    final n = AssignmentSlots.count;

    // Corners: each tip / face-corner exactly once.
    final cornerAt = <int, List<Vec3>>{};
    for (var s = 0; s < n; s++) {
      if (AssignmentSlots.kindOf(s) != SlotKind.corner) continue;
      (cornerAt[optionAtIndex(s).pieceId] ??= []).add(MorphixState.homes[s]);
    }
    String pieceName(int id) =>
        SlotOption._(id, 0, id, Mat3.identity, const [], const {}).describe(name);
    final missing = [
      for (final p in cornerSlots)
        if (!cornerAt.containsKey(MorphixState.homes.indexOf(p))) pieceName(MorphixState.homes.indexOf(p))
    ];
    for (final e in cornerAt.entries) {
      if (e.value.length < 2) continue;
      issues.add(SlotIssue(
          e.value,
          '${e.value.length} pieces are set to the ${pieceName(e.key)}, but it exists only once '
          '(${e.value.map(slotName).join(', ')}). '
          '${missing.isEmpty ? '' : 'Missing: ${missing.join(', ')}.'}'));
    }

    // Edges: exactly 3 per colour.
    final edgeAt = List.generate(4, (_) => <Vec3>[]);
    for (var s = 0; s < n; s++) {
      if (AssignmentSlots.kindOf(s) != SlotKind.edge) continue;
      edgeAt[optionAtIndex(s).pieceColours.single].add(MorphixState.homes[s]);
    }
    final few = [for (var c = 0; c < 4; c++) if (edgeAt[c].length < 3) name(c)];
    for (var c = 0; c < 4; c++) {
      if (edgeAt[c].length <= 3) continue;
      issues.add(SlotIssue(
          edgeAt[c],
          'There are ${edgeAt[c].length} ${name(c)} wedges, but the puzzle has only 3. '
          '${few.isEmpty ? '' : 'Too few: ${few.join(', ')}.'}'));
    }
    if (issues.isNotEmpty) return AssignmentReport(null, issues);

    if (_centreParityBroken()) {
      final odd = [
        for (final side in Side.values)
          if (optionAt(side.normal).centreTurns.isOdd) side.normal
      ];
      return AssignmentReport(null, [
        SlotIssue(
            odd.isEmpty ? [for (final s in Side.values) s.normal] : odd,
            'This can\'t happen on a real puzzle. Check the highlighted diamonds first. '
            'If they match yours, look for two tips or face centres that swapped places.',
            parity: true)
      ]);
    }

    final flipped = [
      for (var s = 0; s < n; s++)
        if (optionAtIndex(s).edgeFlip == 1) MorphixState.homes[s]
    ];
    if (flipped.length.isOdd) {
      return AssignmentReport(null, [
        SlotIssue(
            flipped.isEmpty
                ? [for (var s = 0; s < n; s++) if (AssignmentSlots.kindOf(s) == SlotKind.edge) MorphixState.homes[s]]
                : flipped,
            'One wedge leans the wrong way. On a real puzzle flipped wedges always come in '
            'pairs, so check the wedges: tap one that doesn\'t match your puzzle and press Flip.',
            parity: true)
      ]);
    }

    return _validateFullState(toMorphixState(), name);
  }

  /// Validates the full editor state with the engine's [validateState],
  /// which keeps the visible edge flips and fills invisible details
  /// (face-corner twist, identical-edge identity).
  static AssignmentReport _validateFullState(
      MorphixState state, String Function(int model) name) {
    // The engine names colours by model; say the ones on the user's puzzle.
    String own(String message) => message.replaceAllMapped(
        RegExp(colourNames.join('|')), (m) => name(colourNames.indexOf(m[0]!)));
    final r = validateState(state);
    if (r.isValid) return AssignmentReport(r.state, const []);
    return AssignmentReport(null, [
      for (final i in r.issues)
        SlotIssue([if (i.cell != null) i.side.cellPosition(i.cell!)],
            own(i.message))
    ]);
  }

  /// Solvable state (invisible details auto-filled) or null when invalid.
  MorphixState? toSolvableState() => validate().state;

  @override
  bool operator ==(Object other) {
    if (other is! PuzzleAssignment) return false;
    for (var s = 0; s < _choice.length; s++) {
      if (_choice[s] != other._choice[s]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(_choice);
}
