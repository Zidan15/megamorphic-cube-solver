/// Plain, hand-oriented wording for turns (pure Dart).
///
/// The Mastermorphix shows 4 triangular colour faces but turns like a 3x3
/// around 6 axes, so "Front/Right/Up" are ambiguous on the real puzzle. Each
/// axis however passes through a two-colour "diamond" centre that never moves
/// relative to the others, so the diamonds are used as landmarks:
///
///   the user holds the puzzle with the Front (F) diamond facing them and the
///   Up (U) diamond on top for the whole solve, and every instruction names
///   the turning side by its POSITION ("Right side", "Top", "Back") and its
///   DIAMOND colours ("Blue/Green diamond").
///
/// Directions are derived from [Move.matrix] (never hand-typed), so they are
/// always consistent with the engine and the 3D animation.
library;

import 'colour_scheme.dart';
import 'geometry.dart';
import 'move.dart';

/// Where [side] is relative to the user in the canonical hold:
/// 'top', 'right', 'front', 'bottom', 'left' or 'back'.
String sidePlace(Side side) =>
    const ['top', 'right', 'front', 'bottom', 'left', 'back'][side.index];

/// Capitalised position name used as an instruction title.
String sideTitle(Side side) => const [
      'Top',
      'Right side',
      'Front',
      'Bottom',
      'Left side',
      'Back',
    ][side.index];

/// The two MODEL colours of [side]'s diamond centre: the tetrahedron faces
/// whose normals lean toward the side's axis.
List<int> diamondModelColours(Side side) => [
      for (var i = 0; i < faceNormals.length; i++)
        if (faceNormals[i].dot(side.normal) > 0) i,
    ];

/// The two PHYSICAL colour ids of [side]'s diamond, sorted.
List<int> diamondPhysicalColours(Side side,
        [ColourScheme scheme = ColourScheme.standard]) =>
    [for (final c in diamondModelColours(side)) scheme.toPhysical(c)]..sort();

/// E.g. "Red/Blue".
String diamondLabel(Side side, [ColourScheme scheme = ColourScheme.standard]) =>
    diamondPhysicalColours(side, scheme)
        .map((c) => physicalColourNames[c])
        .join('/');

/// The start-of-solve holding instruction.
String holdInstruction([ColourScheme scheme = ColourScheme.standard]) =>
    'Hold your puzzle so the ${diamondLabel(Side.F, scheme)} diamond faces '
    'you and the ${diamondLabel(Side.U, scheme)} diamond is on top. Keep '
    'holding it this way for the whole solve.';

/// Hand-oriented description of one [Move].
class MovePhrase {
  const MovePhrase._({
    required this.move,
    required this.title,
    required this.action,
    required this.detail,
    required this.shortAction,
    required this.probe,
    required this.probeTo,
  });

  final Move move;

  /// "Right side (Blue/Green diamond)".
  final String title;

  /// "turn it up".
  final String action;

  /// "The part facing you moves to the top" (may be empty).
  final String detail;

  /// Compact direction: "up", "left", "clockwise", "180°", ...
  final String shortAction;

  /// A reference point of the turning layer (cube coordinates) and where the
  /// turn takes it; the wording is derived from this pair.
  final Vec3 probe, probeTo;

  /// Both lines together, e.g. "Right side (Blue/Green diamond): turn it up.
  /// The part facing you moves to the top."
  String get sentence =>
      detail.isEmpty ? '$title: $action.' : '$title: $action. $detail.';

  @override
  String toString() => sentence;
}

const Vec3 _towardYou = Vec3(0, 0, 1);
const Vec3 _upward = Vec3(0, 1, 0);

/// How the viewer's screen is oriented relative to the puzzle: the object-space
/// unit vectors that point right and up on screen.
///
/// The default is the canonical hold (Front facing the user, Up on top). When
/// the 3D view looks at another side (e.g. from behind), pass that view's
/// basis so the wording describes what is actually visible on screen.
class ScreenBasis {
  final double rightX, rightY, rightZ;
  final double upX, upY, upZ;
  const ScreenBasis({
    this.rightX = 1,
    this.rightY = 0,
    this.rightZ = 0,
    this.upX = 0,
    this.upY = 1,
    this.upZ = 0,
  });

  /// Front facing the user, Up on top.
  static const hold = ScreenBasis();

  /// Component of object-space direction [d] along screen right.
  double right(Vec3 d) => d.x * rightX + d.y * rightY + d.z * rightZ;

  /// Component of object-space direction [d] along screen up.
  double up(Vec3 d) => d.x * upX + d.y * upY + d.z * upZ;
}

/// Word for an axis direction as the user sees it on screen:
/// ("up", "the top").
(String, String) _dirWords(Vec3 d, ScreenBasis screen) {
  final x = screen.right(d);
  final y = screen.up(d);
  if (y.abs() >= x.abs()) {
    return y >= 0 ? ('up', 'the top') : ('down', 'the bottom');
  }
  return x >= 0 ? ('right', 'the right') : ('left', 'the left');
}

/// Builds the wording for [move]; diamond colours use [scheme] and direction
/// words follow [screen] (what the viewer sees). [fromFront] is for a picture
/// that keeps looking at the front: the back is then described from there.
MovePhrase describeMove(Move move,
    [ColourScheme scheme = ColourScheme.standard,
    ScreenBasis screen = ScreenBasis.hold,
    bool fromFront = false]) {
  final side = move.side;
  final n = side.normal;
  final diamond = diamondLabel(side, scheme);
  final title = side == Side.B
      ? 'Back ($diamond diamond, facing away from you)'
      : '${sideTitle(side)} ($diamond diamond)';
  final faceOn = side == Side.F || side == Side.B;
  // Reference point: the edge of the layer facing you, or (for the front and
  // back layers, which turn like a steering wheel) the edge on top.
  final probe = n + (faceOn ? _upward : _towardYou);
  final to = move.matrix.apply(probe);
  final (way, place) = _dirWords(to - n, screen);

  String action, detail, short;
  if (move.turns == 2) {
    action = 'turn it twice, either way';
    detail = faceOn
        ? 'Its top ends up at the bottom'
        : 'The part facing you ends up at the back';
    short = '180°';
  } else if (side == Side.F) {
    final cw = way == 'right';
    action = cw
        ? 'turn it clockwise, like steering right'
        : 'turn it counter-clockwise, like steering left';
    detail = 'Its top moves to $place';
    short = cw ? 'clockwise' : 'counter-clockwise';
  } else if (side == Side.B && fromFront) {
    final cw = move.turns == 1;
    action = 'reach behind and turn its top to your ${cw ? 'left' : 'right'}';
    detail = 'From behind that looks '
        '${cw ? 'clockwise' : 'counter-clockwise'}';
    short = cw ? 'left' : 'right';
  } else if (side == Side.B) {
    // The picture looks from behind while the puzzle is held front first, so
    // "left" and "right" would mean opposite things in the two. Clockwise
    // seen from behind fits the picture; the detail is for the hands.
    final cw = move.turns == 1;
    action = 'looking from behind, turn it '
        '${cw ? 'clockwise' : 'counter-clockwise'}';
    detail = 'Keep holding the puzzle the same way. Its top moves to your '
        '${cw ? 'left' : 'right'}';
    short = cw ? 'clockwise' : 'counter-clockwise';
  } else {
    action = 'turn it $way';
    detail = 'The part facing you moves to $place';
    short = way;
  }
  return MovePhrase._(
    move: move,
    title: title,
    action: action,
    detail: detail,
    shortAction: short,
    probe: probe,
    probeTo: to,
  );
}
