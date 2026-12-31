/// Two-phase (Kociemba-style) solver for the Mastermorphix, adapted to its
/// goal (see [MorphixState.isPhysicallySolved]) and supercube-style centres.
///
/// The puzzle is solved on the 3x3x3 cubie model ([CubieCube]):
/// * face-corner twist is invisible, so it is ignored (only tips must be
///   untwisted);
/// * edge orientation is visible by shape, so it is solved; but the 3 edges
///   of each colour are interchangeable. The search tries every labelling
///   of same-colour edges (6 per colour, those with the right permutation
///   parity) as phase-1 start points;
/// * centre orientations are visible. Centres never move, so a centre's
///   orientation is just the number of quarter turns of its side mod 4; the
///   search tracks these and only accepts solutions that also restore them.
///
/// Phase 1 (all 18 moves) reaches the subgroup G1 = `<U, D, R2, L2, F2, B2>`
/// for the chosen labelling (tips untwisted, Kociemba edge orientation
/// solved, E-slice edges in the E slice) and additionally leaves an even
/// number of quarter turns on each of R, L, F, B (their centres at 0°/180°).
/// Phase 2 (G1 moves only) solves corner and edge permutation and the
/// remaining centre orientations (U/D mod 4, R/L/F/B 0° vs 180°).
///
/// Pure Dart, no Flutter imports: safe to call inside `Isolate.run` (each
/// isolate builds its own tables on first use, ~1 s on desktop JIT).
library;

import 'dart:typed_data';

import 'cubie.dart';
import 'geometry.dart';
import 'morphix_state.dart';
import 'move.dart';

class SolveResult {
  final List<Move> moves;
  final Duration elapsed;
  const SolveResult(this.moves, this.elapsed);
}

/// Mastermorphix solver.
class MorphixSolver {
  static _Tables? _tables;

  /// Builds lookup tables (call once at startup; ~1 s on desktop JIT).
  static void warmUp() {
    _tables ??= _Tables();
  }

  /// Like [warmUp], but hands control back every few milliseconds, for places
  /// without background threads (browsers), so the page never freezes.
  static Future<void> warmUpInSlices() =>
      _warming ??= _warmInSlices().whenComplete(() => _warming = null);
  static Future<void>? _warming;

  static Future<void> _warmInSlices() async {
    if (_tables != null) return;
    final tables = _Tables._();
    final slice = Stopwatch()..start();
    for (final _ in tables._steps()) {
      if (_tables != null) return; // someone couldn't wait and built them at once
      if (slice.elapsedMilliseconds < 8) continue;
      await Future<void>.delayed(Duration.zero);
      slice.reset();
    }
    _tables ??= tables;
  }

  static bool get isWarm => _tables != null;

  /// Returns moves that bring [state] to a physically solved state
  /// ([MorphixState.isPhysicallySolved], which implies visually solved).
  ///
  /// Searches until a solution of at most [targetLength] moves is found or
  /// [timeLimit] has passed (the best solution so far is then returned; the
  /// first solution is always awaited). Throws [ArgumentError] for states
  /// that cannot be solved (centre parity or edge-flip parity broken); run
  /// `validateState` first to get friendly messages.
  static SolveResult solve(
    MorphixState state, {
    Duration timeLimit = const Duration(milliseconds: 250),
    int targetLength = 22,
  }) {
    final sw = Stopwatch()..start();
    warmUp();
    final cube = CubieCube.fromState(state);
    final col = Uint8List(12), flip = Uint8List(12);
    final counts = List<int>.filled(4, 0);
    for (var i = 0; i < 12; i++) {
      final p = state.pieceAt(edgeSlots[i])!;
      col[i] = edgeColor(edgeSlots.indexOf(p.home));
      flip[i] = physicalEdgeFlip(p.home, p.rot);
      counts[col[i]]++;
    }
    if (cube.centreSum % 2 != cube.cornerParity) {
      throw ArgumentError('This position cannot be solved: a diamond is '
          'twisted by a quarter turn on its own.');
    }
    if (flip.fold(0, (a, b) => a + b).isOdd) {
      throw ArgumentError('This position cannot be solved: one wedge is '
          'flipped on its own.');
    }
    if (counts.any((c) => c != 3)) {
      throw ArgumentError('Every colour must have exactly 3 wedges.');
    }
    final raw = _Search(_tables!, cube, col, flip, sw, timeLimit.inMicroseconds,
            targetLength)
        .run();
    return SolveResult(simplifyMoves(raw), sw.elapsed);
  }
}

/// Merges consecutive turns of the same side (also across a turn of the
/// opposite, commuting side) and drops turns that cancel out.
List<Move> simplifyMoves(List<Move> moves) {
  var cur = List<Move>.of(moves);
  while (true) {
    final out = <Move>[];
    for (final m in cur) {
      var j = out.length - 1;
      if (j >= 0 &&
          out[j].side != m.side &&
          (out[j].side.index + 3) % 6 == m.side.index) {
        j--; // look past one commuting opposite-side turn
      }
      if (j >= 0 && out[j].side == m.side) {
        final t = (out[j].turns + m.turns) % 4;
        if (t == 0) {
          out.removeAt(j);
        } else {
          out[j] = Move(m.side, t);
        }
      } else {
        out.add(m);
      }
    }
    if (out.length == cur.length) return out;
    cur = out;
  }
}

// ---------------------------------------------------------------------------
// Tables

const int _nC1 = 70 * 81; // tip slots (8C4) x tip twists (3^4)
const int _nFlip = 2048; // Kociemba edge orientation
const int _nSlice = 495; // 12C4 slots holding the E-slice edges
const int _nP8 = 40320; // corner / U-D edge permutation
const int _nSp = 24; // colours of the 4 E-slice slots
const int _nCen = 256; // cU | cD<<2 | (R,F,L,B half-turn bits)<<4

/// Phase-2 moves: U U2 U' D D2 D' R2 F2 L2 B2 as full move indices.
const List<int> _p2Moves = [0, 1, 2, 9, 10, 11, 4, 7, 13, 16];

/// Bit of the R/F/L/B centre-parity mask toggled by a quarter turn.
const List<int> _sideBit = [0, 1, 2, 0, 4, 8];

int _rank8(List<int> p) {
  var r = 0;
  for (var i = 0; i < 7; i++) {
    var c = 0;
    for (var j = i + 1; j < 8; j++) {
      if (p[j] < p[i]) c++;
    }
    r = r * (8 - i) + c;
  }
  return r;
}

void _unrank8(int r, List<int> out) {
  final digits = List<int>.filled(8, 0);
  for (var i = 6; i >= 0; i--) {
    digits[i] = r % (8 - i);
    r ~/= 8 - i;
  }
  final avail = List<int>.generate(8, (i) => i);
  for (var i = 0; i < 8; i++) {
    out[i] = avail.removeAt(digits[i]);
  }
}

class _Tables {
  final comb8Rank = Int16List(256)..fillRange(0, 256, -1);
  final comb8Mask = Uint8List(70);
  final comb12Rank = Int16List(4096)..fillRange(0, 4096, -1);
  final comb12Mask = Uint16List(495);
  final spDecode = Uint8List(_nSp * 4);
  final spEncode = Int8List(256);
  final spParity = Uint8List(_nSp); // parity relative to the solved slice
  final tips = <int>[for (var i = 0; i < 8; i++) if (isTipCorner(i)) i];
  final faces = <int>[for (var i = 0; i < 8; i++) if (!isTipCorner(i)) i];
  final edgeCol = Uint8List.fromList(List.generate(12, edgeColor));

  // move tables
  final c1Move = Uint16List(_nC1 * 18);
  final flipMove = Uint16List(_nFlip * 18);
  final sliceMove = Uint16List(_nSlice * 18);
  final cpMove = Uint16List(_nP8 * 10);
  final epMove = Uint16List(_nP8 * 10);
  final spMove = Uint16List(_nSp * 10);
  final cenMove = Uint16List(_nCen * 10);

  late final int sliceGoal, spGoal;

  // pruning tables
  // phase 1
  final pC1Slice = Uint8List(_nC1 * _nSlice);
  final pFlipSlice = Uint8List(_nFlip * _nSlice);
  // phase 2
  final pCpSp = Uint8List(_nP8 * _nSp);
  final pCpCud = Uint8List(_nP8 * 16);
  final pEpSp = Uint8List(_nP8 * _nSp);
  final pEpBits = Uint8List(_nP8 * 16);
  final pCpBits = Uint8List(_nP8 * 16);
  final pEpCud = Uint8List(_nP8 * 16);

  _Tables._();

  factory _Tables() {
    final t = _Tables._();
    for (final _ in t._steps()) {}
    return t;
  }

  /// Builds everything. Each step is short, so a caller can pause in between.
  Iterable<void> _steps() sync* {
    _initCoords();
    yield* _initMoves();
    sliceGoal = comb12Rank[0xF00];
    spGoal = encodeSp([for (var i = 8; i < 12; i++) edgeCol[i]]);
    final goalCols = [for (var i = 8; i < 12; i++) edgeCol[i]];
    for (var r = 0; r < _nSp; r++) {
      spParity[r] = permParity(
          [for (var j = 0; j < 4; j++) goalCols.indexOf(spDecode[r * 4 + j])]);
    }

    final z18 = Uint16List(18), z10 = Uint16List(10);
    yield* _bfs(pC1Slice, _nC1, _nSlice, 1, c1Move, sliceMove, z18, 18,
        [for (var r = 0; r < 70; r++) (r * 81) * _nSlice + sliceGoal]);
    yield* _bfs(pFlipSlice, _nFlip, _nSlice, 1, flipMove, sliceMove, z18, 18, [sliceGoal]);
    // (cU, cD) and R/F/L/B bits are the low/high nibble of the centre coord.
    final cudMove = Uint16List(16 * 10);
    final bitsMove = Uint16List(16 * 10);
    for (var c = 0; c < 16; c++) {
      for (var k = 0; k < 10; k++) {
        cudMove[c * 10 + k] = cenMove[c * 10 + k] & 15;
        bitsMove[c * 10 + k] = cenMove[(c << 4) * 10 + k] >> 4;
      }
    }
    yield* _bfs(pCpSp, _nP8, _nSp, 1, cpMove, spMove, z10, 10, [spGoal]);
    yield* _bfs(pCpCud, _nP8, 16, 1, cpMove, cudMove, z10, 10, [0]);
    yield* _bfs(pEpSp, _nP8, _nSp, 1, epMove, spMove, z10, 10, [spGoal]);
    yield* _bfs(pEpBits, _nP8, 16, 1, epMove, bitsMove, z10, 10, [0]);
    yield* _bfs(pCpBits, _nP8, 16, 1, cpMove, bitsMove, z10, 10, [0]);
    yield* _bfs(pEpCud, _nP8, 16, 1, epMove, cudMove, z10, 10, [0]);
  }

  int encodeSp(List<int> cols) =>
      spEncode[cols[0] | cols[1] << 2 | cols[2] << 4 | cols[3] << 6];

  void _initCoords() {
    var n = 0;
    for (var m = 0; m < 256; m++) {
      if (_popcount(m) == 4) {
        comb8Rank[m] = n;
        comb8Mask[n++] = m;
      }
    }
    n = 0;
    for (var m = 0; m < 4096; m++) {
      if (_popcount(m) == 4) {
        comb12Rank[m] = n;
        comb12Mask[n++] = m;
      }
    }
    n = 0;
    spEncode.fillRange(0, 256, -1);
    for (var a = 0; a < 4; a++) {
      for (var b = 0; b < 4; b++) {
        for (var c = 0; c < 4; c++) {
          for (var d = 0; d < 4; d++) {
            if (a == b || a == c || a == d || b == c || b == d || c == d) {
              continue;
            }
            spDecode.setAll(n * 4, [a, b, c, d]);
            spEncode[a | b << 2 | c << 4 | d << 6] = n++;
          }
        }
      }
    }
  }

  Iterable<void> _initMoves() sync* {
    final mcs = CubieCube.moveCubes;
    final isTip = List<bool>.generate(8, isTipCorner);
    // Phase 1 corners: tip slots + tip twists.
    final cp = List<int>.filled(8, 0), co = List<int>.filled(8, 0);
    for (var r = 0; r < 70; r++) {
      yield null;
      final mask = comb8Mask[r];
      for (var tw = 0; tw < 81; tw++) {
        var ti = 0, fi = 0, t = tw;
        for (var i = 0; i < 8; i++) {
          if (mask & (1 << i) != 0) {
            cp[i] = tips[ti++];
            co[i] = t % 3;
            t ~/= 3;
          } else {
            cp[i] = faces[fi++];
            co[i] = 0;
          }
        }
        for (var m = 0; m < 18; m++) {
          final mc = mcs[m];
          var nmask = 0, ntw = 0, mul = 1;
          for (var i = 0; i < 8; i++) {
            final from = mc.cp[i];
            if (isTip[cp[from]]) {
              nmask |= 1 << i;
              ntw += ((co[from] + mc.co[i]) % 3) * mul;
              mul *= 3;
            }
          }
          c1Move[(r * 81 + tw) * 18 + m] = comb8Rank[nmask] * 81 + ntw;
        }
      }
    }
    // Phase 1 edge orientation (slot 11 implied by even parity).
    final eo = List<int>.filled(12, 0);
    yield null;
    for (var f = 0; f < _nFlip; f++) {
      var par = 0;
      for (var i = 0; i < 11; i++) {
        eo[i] = (f >> i) & 1;
        par ^= eo[i];
      }
      eo[11] = par;
      for (var m = 0; m < 18; m++) {
        final mc = mcs[m];
        var nf = 0;
        for (var i = 0; i < 11; i++) {
          nf |= ((eo[mc.ep[i]] + mc.eo[i]) & 1) << i;
        }
        flipMove[f * 18 + m] = nf;
      }
    }
    // Phase 1 E-slice edge positions.
    for (var r = 0; r < _nSlice; r++) {
      final mask = comb12Mask[r];
      for (var m = 0; m < 18; m++) {
        final mc = mcs[m];
        var nmask = 0;
        for (var i = 0; i < 12; i++) {
          if (mask & (1 << mc.ep[i]) != 0) nmask |= 1 << i;
        }
        sliceMove[r * 18 + m] = comb12Rank[nmask];
      }
    }
    // Phase 2.
    final p = List<int>.filled(8, 0), q = List<int>.filled(8, 0);
    for (var r = 0; r < _nP8; r++) {
      if (r % 1024 == 0) yield null;
      _unrank8(r, p);
      for (var k = 0; k < 10; k++) {
        final mc = mcs[_p2Moves[k]];
        for (var i = 0; i < 8; i++) {
          q[i] = p[mc.cp[i]];
        }
        cpMove[r * 10 + k] = _rank8(q);
        for (var i = 0; i < 8; i++) {
          q[i] = p[mc.ep[i]];
        }
        epMove[r * 10 + k] = _rank8(q);
      }
    }
    for (var r = 0; r < _nSp; r++) {
      for (var k = 0; k < 10; k++) {
        final mc = mcs[_p2Moves[k]];
        final cols = [
          for (var j = 0; j < 4; j++) spDecode[r * 4 + mc.ep[8 + j] - 8]
        ];
        spMove[r * 10 + k] = encodeSp(cols);
      }
    }
    for (var c = 0; c < _nCen; c++) {
      for (var k = 0; k < 10; k++) {
        final m = _p2Moves[k], side = m ~/ 3, turns = m % 3 + 1;
        var cu = c & 3, cd = (c >> 2) & 3, bits = c >> 4;
        if (side == Side.U.index) {
          cu = (cu + turns) & 3;
        } else if (side == Side.D.index) {
          cd = (cd + turns) & 3;
        } else {
          bits ^= _sideBit[side];
        }
        cenMove[c * 10 + k] = cu | cd << 2 | bits << 4;
      }
    }
  }

  /// Breadth-first distance table over the product of up to 3 coordinates.
  static Iterable<void> _bfs(Uint8List t, int na, int nb, int nc, Uint16List ma,
      Uint16List mb, Uint16List mc, int nMoves, List<int> sources) sync* {
    final n = na * nb * nc;
    t.fillRange(0, n, 255);
    for (final s in sources) {
      t[s] = 0;
    }
    var depth = 0, remaining = n - sources.length, frontier = sources.length;
    while (frontier > 0) {
      var found = 0;
      final backward = frontier > remaining; // cheaper to scan unvisited
      for (var idx = 0; idx < n; idx++) {
        if (idx % 32768 == 0) yield null;
        final v = t[idx];
        if (backward ? v != 255 : v != depth) continue;
        final c = idx % nc, ab = idx ~/ nc, b = ab % nb, a = ab ~/ nb;
        final ao = a * nMoves, bo = b * nMoves, co = c * nMoves;
        for (var m = 0; m < nMoves; m++) {
          final ni = (ma[ao + m] * nb + mb[bo + m]) * nc + mc[co + m];
          if (backward) {
            if (t[ni] == depth) {
              t[idx] = depth + 1;
              found++;
              break;
            }
          } else if (t[ni] == 255) {
            t[ni] = depth + 1;
            found++;
          }
        }
      }
      remaining -= found;
      frontier = found;
      depth++;
    }
  }
}

int _popcount(int x) {
  var c = 0;
  while (x != 0) {
    x &= x - 1;
    c++;
  }
  return c;
}

// ---------------------------------------------------------------------------
// Search

/// One labelling of the interchangeable edges: phase-1 start coordinates.
class _Start {
  final Uint8List labels; // labels[slot] = home index assigned to that piece
  final int flip, slice, h;
  _Start(this.labels, this.flip, this.slice, this.h);
}

class _Search {
  final _Tables t;
  final CubieCube cube;
  final Uint8List edgeCol, edgeFlip; // physical colour / flip per edge slot
  final Stopwatch sw;
  final int limitUs;
  final int target;

  final path1 = Int8List(32);
  final path2 = Int8List(48);
  late Uint8List labels; // labelling of the current phase-1 start
  List<int>? best;
  int bestLen = 999;
  int nodes = 0;
  /// Max phase-2 length tried while no solution exists yet; widened after
  /// each fruitless phase-1 depth (deep phase-2 searches are the slow part).
  int phase2Cap = 11;
  bool abort = false;

  _Search(this.t, this.cube, this.edgeCol, this.edgeFlip, this.sw, this.limitUs,
      this.target);

  bool get _done => abort || bestLen <= target;

  void _tick() {
    if (++nodes & 1023 == 0 && best != null && sw.elapsedMicroseconds > limitUs) {
      abort = true;
    }
  }

  int _h1(int c1, int flip, int sl) {
    final a = t.pC1Slice[c1 * _nSlice + sl], b = t.pFlipSlice[flip * _nSlice + sl];
    return a > b ? a : b;
  }

  List<Move> run() {
    // Phase-1 corner coordinate.
    var mask = 0, tw = 0, mul = 1;
    for (var i = 0; i < 8; i++) {
      if (isTipCorner(cube.cp[i])) {
        mask |= 1 << i;
        tw += cube.co[i] * mul;
        mul *= 3;
      }
    }
    final c1 = t.comb8Rank[mask] * 81 + tw;
    var bits = 0;
    for (var s = 0; s < 6; s++) {
      if (cube.ce[s] & 1 == 1) bits |= _sideBit[s];
    }
    final starts = _starts(c1);
    starts.sort((a, b) => a.h.compareTo(b.h));

    for (var d1 = 0; d1 < 30 && d1 < bestLen; d1++) {
      for (final st in starts) {
        if (st.h > d1) break;
        labels = st.labels;
        _search1(c1, st.flip, st.slice, bits, 0, d1);
        if (_done) break;
      }
      if (_done) break;
      if (best == null && starts.first.h <= d1) phase2Cap += 1;
    }
    return [for (final m in best!) Move.all[m]];
  }

  /// All labellings of same-colour edges whose permutation parity matches
  /// the corners (the others are unreachable).
  List<_Start> _starts(int c1) {
    const perms3 = [
      [0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0], //
    ];
    final slotsOf = [
      for (var c = 0; c < 4; c++) [for (var s = 0; s < 12; s++) if (edgeCol[s] == c) s]
    ];
    final homesOf = [
      for (var c = 0; c < 4; c++) [for (var h = 0; h < 12; h++) if (t.edgeCol[h] == c) h]
    ];
    final cornerPar = cube.cornerParity;
    final out = <_Start>[];
    final b = edgeFlipOffset;
    for (var k = 0; k < 1296; k++) {
      final lab = Uint8List(12);
      var kk = k;
      for (var c = 0; c < 4; c++) {
        final perm = perms3[kk % 6];
        kk ~/= 6;
        for (var j = 0; j < 3; j++) {
          lab[slotsOf[c][j]] = homesOf[c][perm[j]];
        }
      }
      if (permParity(lab) != cornerPar) continue;
      var flip = 0, smask = 0;
      for (var s = 0; s < 12; s++) {
        if (s < 11) flip |= (edgeFlip[s] ^ b[s] ^ b[lab[s]]) << s;
        if (lab[s] >= 8) smask |= 1 << s;
      }
      final sl = t.comb12Rank[smask];
      out.add(_Start(lab, flip, sl, _h1(c1, flip, sl)));
    }
    return out;
  }

  void _search1(int c1, int flip, int sl, int bits, int depth, int togo) {
    final h = _h1(c1, flip, sl);
    if (togo == 0) {
      if (h == 0 && bits == 0) {
        if (depth == 0) {
          _phase2(0);
        } else {
          final m = path1[depth - 1];
          final g1 = m % 3 == 1 || m ~/ 3 == 0 || m ~/ 3 == 3;
          if (!g1) _phase2(depth);
        }
      }
      return;
    }
    if (h > togo || _popcount(bits) > togo) return;
    _tick();
    final last = depth > 0 ? path1[depth - 1] ~/ 3 : -1;
    for (var m = 0; m < 18; m++) {
      final side = m ~/ 3;
      if (last >= 0 && (side == last || (side == (last + 3) % 6 && side < last))) {
        continue;
      }
      path1[depth] = m;
      _search1(t.c1Move[c1 * 18 + m], t.flipMove[flip * 18 + m],
          t.sliceMove[sl * 18 + m],
          m % 3 == 1 ? bits : bits ^ _sideBit[side], depth + 1, togo - 1);
      if (_done) return;
    }
  }

  void _phase2(int d1) {
    final cp = List<int>.of(cube.cp), ep = List<int>.of(labels);
    final ce = List<int>.of(cube.ce);
    final ncp = List<int>.filled(8, 0), nep = List<int>.filled(12, 0);
    for (var k = 0; k < d1; k++) {
      final m = path1[k], mc = CubieCube.moveCubes[m];
      for (var i = 0; i < 8; i++) {
        ncp[i] = cp[mc.cp[i]];
      }
      for (var i = 0; i < 12; i++) {
        nep[i] = ep[mc.ep[i]];
      }
      cp.setAll(0, ncp);
      ep.setAll(0, nep);
      ce[m ~/ 3] = (ce[m ~/ 3] + m % 3 + 1) & 3;
    }
    final cpR = _rank8(cp);
    final epR = _rank8(ep);
    final sp = t.encodeSp([for (var i = 8; i < 12; i++) t.edgeCol[ep[i]]]);
    final cen = ce[Side.U.index] |
        ce[Side.D.index] << 2 |
        ((ce[Side.R.index] >> 1) |
                (ce[Side.F.index] >> 1) << 1 |
                (ce[Side.L.index] >> 1) << 2 |
                (ce[Side.B.index] >> 1) << 3) <<
            4;
    // In G1 every R2/L2/F2/B2 swaps two E-slice edges and toggles one centre
    // bit, so parity(slice perm) + popcount(bits) is invariant: skip phase-1
    // endings from which phase 2 can't succeed (no single table covers it).
    if ((t.spParity[sp] + _popcount(cen >> 4)).isOdd) return;
    final last = d1 > 0 ? path1[d1 - 1] ~/ 3 : -1;
    final maxD2 = best == null ? phase2Cap : bestLen - d1 - 1;
    for (var d2 = _h2(cpR, epR, sp, cen); d2 <= maxD2; d2++) {
      if (_search2(cpR, epR, sp, cen, 0, d2, last)) {
        bestLen = d1 + d2;
        best = [
          for (var k = 0; k < d1; k++) path1[k],
          for (var k = 0; k < d2; k++) _p2Moves[path2[k]],
        ];
        return;
      }
      if (abort) return;
    }
  }

  int _h2(int cp, int ep, int sp, int cen) {
    var h = t.pCpSp[cp * _nSp + sp];
    var x = t.pCpCud[cp * 16 + (cen & 15)];
    if (x > h) h = x;
    x = t.pEpSp[ep * _nSp + sp];
    if (x > h) h = x;
    x = t.pEpBits[ep * 16 + (cen >> 4)];
    if (x > h) h = x;
    x = t.pCpBits[cp * 16 + (cen >> 4)];
    if (x > h) h = x;
    x = t.pEpCud[ep * 16 + (cen & 15)];
    return x > h ? x : h;
  }

  bool _search2(int cp, int ep, int sp, int cen, int depth, int togo, int last) {
    final h = _h2(cp, ep, sp, cen);
    if (h == 0) return togo == 0;
    if (h > togo) return false;
    _tick();
    if (abort) return false;
    for (var k = 0; k < 10; k++) {
      final side = _p2Moves[k] ~/ 3;
      if (last >= 0 && (side == last || (side == (last + 3) % 6 && side < last))) {
        continue;
      }
      path2[depth] = k;
      if (_search2(t.cpMove[cp * 10 + k], t.epMove[ep * 10 + k],
          t.spMove[sp * 10 + k], t.cenMove[cen * 10 + k], depth + 1, togo - 1,
          side)) {
        return true;
      }
    }
    return false;
  }
}
