import 'package:flutter/material.dart';

import '../engine/colour_scheme.dart';

/// Display colours of the user's stickerless, pillowed puzzle (physical ids:
/// 0 Yellow, 1 Red/pink, 2 Blue/cyan, 3 Lime green), matched to their real
/// Mastermorphix.
const List<Color> physicalColours = [
  Color(0xFFFFE21F), // 0 Yellow
  Color(0xFFFF4F6E), // 1 Red (pinkish)
  Color(0xFF2CC6F2), // 2 Blue (cyan)
  Color(0xFF5FE35A), // 3 Green (lime)
];

/// Colour for "unknown / not scanned".
const Color unknownColour = Color(0xFF3A3F47);

/// App-wide current colour layout (chosen once by the user, see
/// ColourScheme docs). Defaults to layout A.
final ValueNotifier<ColourScheme> currentScheme =
    ValueNotifier(ColourScheme.standard);

/// Display colour for a MODEL colour index under the current scheme.
Color modelColour(int model) => model < 0 || model > 3
    ? unknownColour
    : physicalColours[currentScheme.value.toPhysical(model)];

/// Display colour for a PHYSICAL colour id.
Color physicalColour(int phys) =>
    phys < 0 || phys > 3 ? unknownColour : physicalColours[phys];
