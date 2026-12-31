/// Cubie-level (3x3x3 mechanism) representation of a [MorphixState], used by
/// the validator and the solver.
///
/// Conventions (all derived from the shared model, never from colours):
/// * Corner slots in Kociemba order URF, UFL, ULB, UBR, DFR, DLF, DBL, DRB;
///   edge slots UR, UF, UL, UB, DR, DF, DL, DB, FR, FL, BL, BR.
/// * `cp[i]` / `ep[i]` = index of the HOME slot of the piece now in slot i.
/// * Corner twist `co[i]`: which outward axis of slot i the piece's home
///   U/D axis now points along (axes listed U/D-first, in a fixed handedness).
/// * Edge flip `eo[i]`: 0 when the piece's reference axis (U/D axis, or F/B
///   axis for E-slice homes) lies on the slot's reference axis.
/// * Centre `ce[s]`: clockwise quarter turns of the centre on side s.
///
/// With these conventions moves compose as in Kociemba's cubie model:
/// `fromState(s.apply(m)) == fromState(s) * moveCube(m)`.
library;

import 'dart:typed_data';

import 'geometry.dart';
import 'morphix_state.dart';
import 'move.dart';

const List<Vec3> cornerSlots = [
  Vec3(1, 1, 1), Vec3(-1, 1, 1), Vec3(-1, 1, -1), Vec3(1, 1, -1), //
  Vec3(1, -1, 1), Vec3(-1, -1, 1), Vec3(-1, -1, -1), Vec3(1, -1, -1),
];

const List<Vec3> edgeSlots = [
  Vec3(1, 1, 0), Vec3(0, 1, 1), Vec3(-1, 1, 0), Vec3(0, 1, -1), //
  Vec3(1, -1, 0), Vec3(0, -1, 1), Vec3(-1, -1, 0), Vec3(0, -1, -1),
  Vec3(1, 0, 1), Vec3(-1, 0, 1), Vec3(-1, 0, -1), Vec3(1, 0, -1),
];

/// All 24 proper rotations of the cube.
final List<Mat3> allRotations = () {
  final gens = [
    Mat3.quarterAbout(const Vec3(1, 0, 0)),
    Mat3.quarterAbout(const Vec3(0, 1, 0)),
    Mat3.quarterAbout(const Vec3(0, 0, 1)),
  ];
  final out = <Mat3>[Mat3.identity];
  for (var i = 0; i < out.length; i++) {
    for (final g in gens) {
      final n = g * out[i];
      if (!out.contains(n)) out.add(n);
    }
  }
  return List<Mat3>.unmodifiable(out);
}();

/// Outward axes of each corner slot, U/D axis first, fixed handedness.
final List<List<Vec3>> cornerAxes = [
  for (final p in cornerSlots)
    p.x * p.y * p.z < 0
        ? [Vec3(0, p.y, 0), Vec3(p.x, 0, 0), Vec3(0, 0, p.z)]
        : [Vec3(0, p.y, 0), Vec3(0, 0, p.z), Vec3(p.x, 0, 0)]
];

Vec3 _edgeRef(Vec3 v) => v.y != 0 ? Vec3(0, v.y, 0) : Vec3(0, 0, v.z);

/// Physical (wedge) flip of an edge piece with home [home] and rotation [rot]
/// (see [MorphixState.edgeFlipAt]).
int physicalEdgeFlip(Vec3 home, Mat3 rot) {
  final n = rot.apply(MorphixState.edgeColourNormal(home));
  return n.x * n.y * n.z < 0 ? 0 : 1;
}

/// Offsets b[i] such that, for the piece with home slot h in slot s,
///   physical flip = eo[s] ^ b[s] ^ b[h]
/// (verified for all 12x12 pairs in the tests). Kociemba's eo is preserved
/// by `<U, D, R2, L2, F2, B2>` while the physical flip is not, hence the
/// offsets.
final List<int> edgeFlipOffset = () {
  Mat3 r0(int h, int s) => allRotations.firstWhere((r) =>
      r.apply(edgeSlots[h]) == edgeSlots[s] &&
      r.apply(_edgeRef(edgeSlots[h])) == _edgeRef(edgeSlots[s]));
  return List<int>.unmodifiable(
      [for (var s = 0; s < 12; s++) physicalEdgeFlip(edgeSlots[0], r0(0, s))]);
}();

/// True when corner home slot [i] is a tetrahedron tip (x*y*z = +1).
bool isTipCorner(int i) {
  final p = cornerSlots[i];
  return p.x * p.y * p.z > 0;
}

/// Colour (0..3) of the monocolour edge whose home is edge slot [i].
int edgeColor(int i) {
  final h = edgeSlots[i];
  for (var c = 0; c < 4; c++) {
    if (faceNormals[c].dot(h) == 2) return c;
  }
  throw StateError('edge without colour');
}

/// Colour of the monocolour face-corner whose home is corner slot [i]
/// (only meaningful when ![isTipCorner]).
int faceCornerColor(int i) {
  final h = cornerSlots[i];
  for (var c = 0; c < 4; c++) {
    if (faceNormals[c] == h) return c;
  }
  throw StateError('not a face-corner');
}

/// Clockwise quarter turns (0..3) of a centre with rotation [rot] on [side],
/// or -1 if [rot] is not a rotation about that side's axis.
int centreTurns(Side side, Mat3 rot) {
  if (rot == Mat3.identity) return 0;
  for (var t = 1; t <= 3; t++) {
    if (Move(side, t).matrix == rot) return t;
  }
  return -1;
}

int permParity(List<int> p) {
  var parity = 0;
  for (var i = 0; i < p.length; i++) {
    for (var j = i + 1; j < p.length; j++) {
      if (p[i] > p[j]) parity ^= 1;
    }
  }
  return parity;
}

class CubieCube {
  final Uint8List cp, co, ep, eo, ce;
  CubieCube(this.cp, this.co, this.ep, this.eo, this.ce);

  factory CubieCube.solved() => CubieCube(
        Uint8List.fromList(List.generate(8, (i) => i)),
        Uint8List(8),
        Uint8List.fromList(List.generate(12, (i) => i)),
        Uint8List(12),
        Uint8List(6),
      );

  factory CubieCube.fromState(MorphixState s) {
    final byPos = <Vec3, Piece>{for (final p in s.pieces) p.position: p};
    final c = CubieCube.solved();
    for (var i = 0; i < 8; i++) {
      final p = byPos[cornerSlots[i]]!;
      c.cp[i] = cornerSlots.indexOf(p.home);
      c.co[i] = cornerAxes[i].indexOf(p.rot.apply(Vec3(0, p.home.y, 0)));
    }
    for (var i = 0; i < 12; i++) {
      final p = byPos[edgeSlots[i]]!;
      c.ep[i] = edgeSlots.indexOf(p.home);
      c.eo[i] = p.rot.apply(_edgeRef(p.home)) == _edgeRef(edgeSlots[i]) ? 0 : 1;
    }
    for (final side in Side.values) {
      final p = byPos[side.normal]!;
      c.ce[side.index] = centreTurns(side, p.rot);
    }
    return c;
  }

  CubieCube copy() => CubieCube(Uint8List.fromList(cp), Uint8List.fromList(co),
      Uint8List.fromList(ep), Uint8List.fromList(eo), Uint8List.fromList(ce));

  /// Builds the physical state (rotations recovered from the orientations).
  MorphixState toState() {
    final pieces = List<Piece?>.filled(MorphixState.homes.length, null);
    void put(Vec3 home, Mat3 r) {
      final id = MorphixState.homes.indexOf(home);
      pieces[id] = Piece(id, home, r);
    }

    for (var i = 0; i < 8; i++) {
      final h = cornerSlots[cp[i]];
      final want = cornerAxes[i][co[i]];
      put(
          h,
          allRotations.firstWhere((r) =>
              r.apply(h) == cornerSlots[i] &&
              r.apply(Vec3(0, h.y, 0)) == want));
    }
    for (var i = 0; i < 12; i++) {
      final h = edgeSlots[ep[i]];
      final slot = edgeSlots[i];
      put(
          h,
          allRotations.firstWhere((r) =>
              r.apply(h) == slot &&
              (r.apply(_edgeRef(h)) == _edgeRef(slot)) == (eo[i] == 0)));
    }
    for (final side in Side.values) {
      final t = ce[side.index];
      put(side.normal, t == 0 ? Mat3.identity : Move(side, t).matrix);
    }
    return MorphixState.fromPieces(pieces.cast<Piece>());
  }

  /// Composition: state `this` followed by the permutation/orientation
  /// change `b` (Kociemba's "is replaced by" multiplication).
  CubieCube operator *(CubieCube b) {
    final r = CubieCube.solved();
    for (var i = 0; i < 8; i++) {
      r.cp[i] = cp[b.cp[i]];
      r.co[i] = (co[b.cp[i]] + b.co[i]) % 3;
    }
    for (var i = 0; i < 12; i++) {
      r.ep[i] = ep[b.ep[i]];
      r.eo[i] = (eo[b.ep[i]] + b.eo[i]) % 2;
    }
    for (var i = 0; i < 6; i++) {
      r.ce[i] = (ce[i] + b.ce[i]) % 4;
    }
    return r;
  }

  /// Physical (wedge) flip of the edge in slot [i].
  int physicalFlip(int i) => eo[i] ^ edgeFlipOffset[i] ^ edgeFlipOffset[ep[i]];

  int get cornerParity => permParity(cp);
  int get edgeParity => permParity(ep);
  int get twistSum => co.fold(0, (a, b) => a + b) % 3;
  int get flipSum => eo.fold(0, (a, b) => a + b) % 2;
  int get centreSum => ce.fold(0, (a, b) => a + b);

  @override
  bool operator ==(Object other) {
    if (other is! CubieCube) return false;
    bool eq(Uint8List a, Uint8List b) {
      for (var i = 0; i < a.length; i++) {
        if (a[i] != b[i]) return false;
      }
      return true;
    }

    return eq(cp, other.cp) &&
        eq(co, other.co) &&
        eq(ep, other.ep) &&
        eq(eo, other.eo) &&
        eq(ce, other.ce);
  }

  @override
  int get hashCode => Object.hashAll([...cp, ...co, ...ep, ...eo, ...ce]);

  @override
  String toString() => 'cp=$cp co=$co ep=$ep eo=$eo ce=$ce';

  /// Effect of each of the 18 face moves, index `side.index * 3 + turns - 1`.
  static final List<CubieCube> moveCubes = [
    for (final m in Move.all)
      CubieCube.fromState(MorphixState.solved().apply(m))
  ];

  static int moveIndex(Move m) => m.side.index * 3 + m.turns - 1;
}
