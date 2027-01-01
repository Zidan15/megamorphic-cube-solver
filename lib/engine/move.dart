import 'geometry.dart';

/// A turn of one layer: a side of the puzzle, or the slice in the middle next
/// to it. Solutions only use sides (see [Move]); the guide also turns slices.
///
/// [turns] is 1 (90° clockwise, looking at that side), 2 (180°) or
/// 3 (90° counter-clockwise, written with a prime: R').
class Turn {
  final Side side;
  final int turns;

  /// 1 is the side itself. 0 is the slice in the middle, going the same way.
  final int layer;
  const Turn(this.side, this.turns, {this.layer = 1})
      : assert(turns >= 1 && turns <= 3);

  /// M goes the same way as L, E the same way as D, S the same way as F.
  static const Map<String, Side> slices = {
    'M': Side.L,
    'E': Side.D,
    'S': Side.F,
  };

  /// Whether the piece at [place] goes along.
  bool takes(Vec3 place) => place.dot(side.normal) == layer;

  Turn get inverse => Turn(side, 4 - turns, layer: layer);

  String get letter => layer == 1
      ? side.name
      : slices.entries.firstWhere((s) => s.value == side).key;

  String get notation =>
      letter + (turns == 1 ? '' : (turns == 2 ? '2' : "'"));

  /// Rotation matrix for this turn (clockwise looking at the side = negative
  /// rotation about the outward normal).
  Mat3 get matrix {
    final ccw = Mat3.quarterAbout(side.normal);
    var r = Mat3.identity;
    // clockwise k quarters == ccw (4-k) quarters
    for (var i = 0; i < (4 - turns) % 4; i++) {
      r = ccw * r;
    }
    return r;
  }

  @override
  bool operator ==(Object other) =>
      other is Turn &&
      other.side == side &&
      other.turns == turns &&
      other.layer == layer;
  @override
  int get hashCode => (layer * 6 + side.index) * 4 + turns;
  @override
  String toString() => notation;
}

/// A turn of one of the six sides.
class Move extends Turn {
  const Move(super.side, super.turns);

  @override
  Move get inverse => Move(side, 4 - turns);

  /// Plain-English instruction, assuming the user holds the puzzle in the
  /// reference orientation (Front side toward them, Up side on top).
  String get instruction {
    final layer = '${side.longName} layer';
    final dir = turns == 2
        ? '180° (half turn)'
        : (turns == 1 ? '90° clockwise' : '90° counter-clockwise');
    return 'Hold the Front side toward you, turn the $layer $dir '
        '(as seen looking straight at the ${side.longName} side).';
  }

  static Move parse(String token) {
    final t = token.trim();
    if (t.isEmpty) throw const FormatException('Bad move: nothing there');
    final side = Side.values.firstWhere((s) => s.name == t[0],
        orElse: () => throw FormatException('Bad move: $token'));
    if (t.length == 1) return Move(side, 1);
    final suffix = t.substring(1);
    if (suffix == '2') return Move(side, 2);
    if (suffix == "'" || suffix == '3') return Move(side, 3);
    throw FormatException('Bad move: $token');
  }

  static List<Move> parseSequence(String s) => s
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty)
      .map(parse)
      .toList();

  static String format(List<Move> moves) =>
      moves.map((m) => m.notation).join(' ');

  static final List<Move> all = [
    for (final s in Side.values)
      for (var t = 1; t <= 3; t++) Move(s, t)
  ];
}
