import 'geometry.dart';
import 'move.dart';

/// Kind of physical piece on a Mastermorphix.
enum PieceKind {
  /// Tetrahedron vertex: a cube corner showing 3 colours (orientation visible).
  tip,

  /// Centre of a tetrahedral face: a cube corner showing ONE colour
  /// (its twist is invisible).
  faceCorner,

  /// Cube edge: shows one colour; 3 identical edges per colour, flip invisible.
  edge,

  /// Cube face-centre: sits on a tetrahedron edge and shows 2 colours split
  /// along a diagonal (all 4 orientations are distinguishable).
  center,
}

/// One cubie: where it lives when solved ([home]) and its current rigid
/// transform ([rot]); its current position is `rot.apply(home)`.
class Piece {
  final int id;
  final Vec3 home;
  final Mat3 rot;
  const Piece(this.id, this.home, this.rot);

  Vec3 get position => rot.apply(home);

  PieceKind get kind {
    switch (home.nonZero) {
      case 3:
        return home.x * home.y * home.z > 0
            ? PieceKind.tip
            : PieceKind.faceCorner;
      case 2:
        return PieceKind.edge;
      default:
        return PieceKind.center;
    }
  }

  Piece withRot(Mat3 r) => Piece(id, home, r);
}

/// Sticker addressing used by the scanner, editor, validator and renderer.
///
/// The visible state is 6 sides x 9 cells x 4 triangles = 216 colours.
/// Each cell (a cube facelet) is split by its two diagonals into 4
/// triangles: 0 = top, 1 = right, 2 = bottom, 3 = left (in the net view of
/// that side, see [SideGeometry.netUp]/[SideGeometry.netRight]).
/// Edge and face-corner facelets show one colour in all 4 triangles; centre
/// and tip facelets are split diagonally into two colours.
///
/// Flat index = side.index * 36 + cell * 4 + triangle.
class StickerIndex {
  static const int perCell = 4;
  static const int perSide = 36;
  static const int total = 216;

  static int of(Side side, int cell, int tri) =>
      side.index * perSide + cell * perCell + tri;
  static Side sideOf(int i) => Side.values[i ~/ perSide];
  static int cellOf(int i) => (i % perSide) ~/ perCell;
  static int triOf(int i) => i % perCell;

  /// World-space sample point (cube units, cubie centres at -1/0/1) used to
  /// decide the colour of a triangle.
  static List<double> samplePoint(Side side, int cell, int tri) {
    final p = side.cellPosition(cell);
    final n = side.normal, u = side.netUp, r = side.netRight;
    const off = 0.3;
    final dir = const [
      [1, 0],
      [0, 1],
      [-1, 0],
      [0, -1]
    ][tri];
    return [
      p.x + n.x * 0.5 + (u.x * dir[0] + r.x * dir[1]) * off,
      p.y + n.y * 0.5 + (u.y * dir[0] + r.y * dir[1]) * off,
      p.z + n.z * 0.5 + (u.z * dir[0] + r.z * dir[1]) * off,
    ];
  }
}

/// Full physical state of a Megamorphic Cube (Mastermorphix).
///
/// Immutable; [apply] returns a new state.
class MorphixState {
  /// 26 pieces, indexed by id. Ids are stable: piece id i always has the
  /// same [Piece.home].
  final List<Piece> pieces;
  const MorphixState._(this.pieces);

  static final List<Vec3> homes = [
    for (var x = -1; x <= 1; x++)
      for (var y = -1; y <= 1; y++)
        for (var z = -1; z <= 1; z++)
          if (x != 0 || y != 0 || z != 0) Vec3(x, y, z)
  ];

  factory MorphixState.solved() => MorphixState._(List.unmodifiable([
        for (var i = 0; i < homes.length; i++)
          Piece(i, homes[i], Mat3.identity)
      ]));

  factory MorphixState.fromPieces(List<Piece> pieces) =>
      MorphixState._(List.unmodifiable(pieces));

  MorphixState apply(Move m) {
    final mat = m.matrix;
    final n = m.side.normal;
    return MorphixState._(List.unmodifiable([
      for (final p in pieces)
        p.position.dot(n) == 1 ? p.withRot(mat * p.rot) : p
    ]));
  }

  MorphixState applyAll(Iterable<Move> moves) {
    var s = this;
    for (final m in moves) {
      s = s.apply(m);
    }
    return s;
  }

  /// Piece currently at [pos], or null for the hidden core.
  Piece? pieceAt(Vec3 pos) {
    for (final p in pieces) {
      if (p.position == pos) return p;
    }
    return null;
  }

  /// Visible colour of one triangle sticker.
  int stickerColor(Side side, int cell, int tri) {
    final piece = pieceAt(side.cellPosition(cell))!;
    final w = StickerIndex.samplePoint(side, cell, tri);
    final h = piece.rot.transpose.applyD(w[0], w[1], w[2]);
    return colorAtHomePoint(h[0], h[1], h[2]);
  }

  /// All 216 visible triangle colours (see [StickerIndex]).
  List<int> get stickers => [
        for (final s in Side.values)
          for (var c = 0; c < 9; c++)
            for (var t = 0; t < 4; t++) stickerColor(s, c, t)
      ];

  /// True when the puzzle LOOKS solved (identical edges may be swapped and
  /// face-corner twist / edge flip are invisible).
  bool get isVisuallySolved {
    final a = stickers, b = solvedStickers;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Physical (shape-visible) flip of the edge piece at edge position [slot]:
  /// 0 when its coloured wedge leans toward a face-centre corner (as in the
  /// solved puzzle), 1 when it leans toward a tip. The 216-triangle sticker
  /// model cannot see this, but the real puzzle can.
  int edgeFlipAt(Vec3 slot) {
    final p = pieceAt(slot)!;
    final n = p.rot.apply(edgeColourNormal(p.home));
    return n.x * n.y * n.z < 0 ? 0 : 1;
  }

  /// Normal of the coloured face of an edge whose home is [home] (the face
  /// normal n with n·home = 2).
  static Vec3 edgeColourNormal(Vec3 home) =>
      faceNormals.firstWhere((n) => n.dot(home) == 2);

  /// The tip direction next to edge position [home] (x*y*z = +1, d·home = 2).
  static Vec3 _edgeTipDirection(Vec3 home) =>
      tipCorners.firstWhere((d) => d.dot(home) == 2);

  /// True when the puzzle is solved including edge orientation (which is
  /// visible by shape on the real puzzle): visually solved and every edge's
  /// coloured wedge lies exactly where the solved edge of that slot has it.
  /// Identical edges may still be swapped; face-corner twist is ignored.
  bool get isPhysicallySolved {
    if (!isVisuallySolved) return false;
    for (final p in pieces) {
      if (p.kind != PieceKind.edge) continue;
      final slot = p.position;
      if (p.rot.apply(edgeColourNormal(p.home)) != edgeColourNormal(slot) ||
          p.rot.apply(_edgeTipDirection(p.home)) != _edgeTipDirection(slot)) {
        return false;
      }
    }
    return true;
  }

  /// True when every piece is home with identity orientation.
  bool get isExactlySolved =>
      pieces.every((p) => p.rot == Mat3.identity);

  static final List<int> solvedStickers = MorphixState.solved().stickers;
}
