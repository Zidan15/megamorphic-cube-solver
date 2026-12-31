/// Physical colour layout of the user's puzzle.
///
/// A tetrahedron with 4 differently coloured faces exists in two mirror-image
/// layouts. The engine always works with MODEL colour indices 0..3 (see
/// `faceNormals` in geometry.dart). A [ColourScheme] maps each model index to
/// a PHYSICAL colour id (0 Yellow, 1 Red, 2 Blue, 3 Green) as it appears on
/// the user's real puzzle.
///
/// Everything shown to the user (palette, scanner output, 3D render, side
/// hints such as "Red/Green diamond on top") uses PHYSICAL ids; convert with
/// [toModel] before validation/solving and [toPhysical] for display.
library;

class ColourScheme {
  /// physical[modelIndex] = physical colour id.
  final List<int> physical;
  final String id;
  const ColourScheme._(this.id, this.physical);

  /// Layout A: model index == physical id.
  static const standard = ColourScheme._('A', [0, 1, 2, 3]);

  /// Layout B: the mirror image (Blue and Green faces swapped).
  static const mirrored = ColourScheme._('B', [0, 1, 3, 2]);

  static const all = [standard, mirrored];

  int toPhysical(int model) => model < 0 ? model : physical[model];

  int toModel(int phys) => phys < 0 ? phys : physical.indexOf(phys);

  List<int> listToModel(List<int> phys) => [for (final c in phys) toModel(c)];
  List<int> listToPhysical(List<int> model) =>
      [for (final c in model) toPhysical(c)];

  static ColourScheme byId(String id) =>
      all.firstWhere((s) => s.id == id, orElse: () => standard);
}

/// Physical colour names, indexed by physical id.
const List<String> physicalColourNames = ['Yellow', 'Red', 'Blue', 'Green'];
