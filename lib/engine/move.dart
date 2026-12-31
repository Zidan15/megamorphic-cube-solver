import 'geometry.dart';

/// A single outer-layer turn of the cube mechanism.
///
/// [turns] is 1 (90° clockwise, looking at that side), 2 (180°) or
/// 3 (90° counter-clockwise, written with a prime: R').
class Move {
  final Side side;
  final int turns;
  const Move(this.side, this.turns) : assert(turns >= 1 && turns <= 3);

  Move get inverse => Move(side, 4 - turns);

  String get notation =>
      side.name + (turns == 1 ? '' : (turns == 2 ? '2' : "'"));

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

  /// Rotation matrix for this move (clockwise looking at the side = negative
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
      other is Move && other.side == side && other.turns == turns;
  @override
  int get hashCode => side.index * 4 + turns;
  @override
  String toString() => notation;

  static final List<Move> all = [
    for (final s in Side.values)
      for (var t = 1; t <= 3; t++) Move(s, t)
  ];
}
