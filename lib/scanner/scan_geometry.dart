/// Pure geometry + wording helpers for the scanner (no Flutter imports).
library;

import '../engine/colour_scheme.dart';
import '../engine/geometry.dart';
import '../engine/morphix_state.dart';

/// Order in which the scanner asks for the 6 diamonds: opposite pairs, so
/// every second step is simply "the opposite side" however the puzzle is held.
const List<Side> kScanOrder = [Side.F, Side.B, Side.R, Side.L, Side.U, Side.D];

/// Piece types in user vocabulary, with their slots (cube positions).
enum PieceType { tip, diamond, faceCentre, wedge }

extension PieceTypeInfo on PieceType {
  String get label => const ['Tips', 'Diamonds', 'Face centres', 'Wedges'][index];

  String get blurb => const [
        '4 pointy corners, 3 colours each.',
        '6 two-colour pieces, one in the middle of each edge. '
            'Every turn spins around one of them.',
        '4 small one-colour triangles, one in the middle of each big face.',
        '12 one-colour pieces around the face centres.',
      ][index];

  Set<Vec3> get slots => {
        for (final p in MorphixState.homes)
          if (switch (this) {
            PieceType.tip => p.nonZero == 3 && p.x * p.y * p.z > 0,
            PieceType.faceCentre => p.nonZero == 3 && p.x * p.y * p.z < 0,
            PieceType.diamond => p.nonZero == 1,
            PieceType.wedge => p.nonZero == 2,
          })
            p
      };
}

/// Which way is up on a solved puzzle for [side]'s diamond to stand on its
/// point with its first colour on the left, as [holdInstruction] says.
Vec3 holdUp(Side side, [ColourScheme scheme = ColourScheme.standard]) {
  final left = faceNormals[scheme.toModel(centerPhysical(side, scheme).first)];
  final r = side.netRight, u = side.netUp;
  for (final up in [u + r, u - r, -u - r, r - u]) {
    // Screen right: up turned clockwise.
    final right = r.scale(up.dot(u)) - u.scale(up.dot(r));
    if (left.dot(right) < 0 && left.dot(up) == 0) return up;
  }
  return u;
}

/// One short line telling the user which diamond comes next. [from] is the
/// diamond photographed just before, if any.
String findInstruction(Side? from, Side to,
    [ColourScheme scheme = ColourScheme.standard]) {
  final d = diamondName(to, scheme);
  if (from == null) return 'Find the $d diamond';
  if (from.normal == -to.normal) return 'Now the opposite side:\n$d';
  return 'Find the $d diamond';
}

/// How to hold it: "Red on the left, Blue on the right".
String holdInstruction(Side side,
    [ColourScheme scheme = ColourScheme.standard]) {
  final c = centerPhysical(side, scheme);
  return '${physicalColourNames[c[0]]} on the left, '
      '${physicalColourNames[c[1]]} on the right';
}

/// Maps a point in the upright displayed frame to raw buffer coordinates.
///
/// [bufferWidth]/[bufferHeight] are the raw camera buffer dimensions and
/// [rotation] the clockwise rotation (0/90/180/270, usually the camera's
/// sensorOrientation) applied to the buffer to display it upright.
/// For 90/270 the displayed frame is bufferHeight wide, bufferWidth tall.
(double, double) displayToBuffer(double dx, double dy, int bufferWidth,
    int bufferHeight, int rotation) {
  switch (((rotation % 360) + 360) % 360) {
    case 90:
      return (dy, bufferHeight - 1 - dx);
    case 180:
      return (bufferWidth - 1 - dx, bufferHeight - 1 - dy);
    case 270:
      return (bufferWidth - 1 - dy, dx);
    default:
      return (dx, dy);
  }
}

/// The side whose outward normal is [v].
Side sideWithNormal(Vec3 v) => Side.values.firstWhere((s) => s.normal == v);

/// The two MODEL colours of [side]'s centre piece (the two face normals with
/// a positive component along the side's axis). The centre never leaves its
/// side, so this pair identifies the side on a scrambled puzzle.
List<int> centerColors(Side side) {
  final solved = MorphixState.solvedStickers;
  final set = <int>{};
  for (var t = 0; t < 4; t++) {
    set.add(solved[StickerIndex.of(side, 4, t)]);
  }
  return set.toList()..sort();
}

/// The two PHYSICAL colour ids of [side]'s diamond centre under [scheme].
List<int> centerPhysical(Side side,
        [ColourScheme scheme = ColourScheme.standard]) =>
    [for (final c in centerColors(side)) scheme.toPhysical(c)]..sort();

/// E.g. "Red/Blue".
String diamondName(Side side, [ColourScheme scheme = ColourScheme.standard]) =>
    centerPhysical(side, scheme).map((c) => physicalColourNames[c]).join('/');

/// Short reference for identifying all sides by their centre colours.
String sideLegend([ColourScheme scheme = ColourScheme.standard]) => [
      for (final s in Side.values) '${s.name} = ${diamondName(s, scheme)}'
    ].join(' · ');
