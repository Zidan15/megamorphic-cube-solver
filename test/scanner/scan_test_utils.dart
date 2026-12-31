import 'dart:math';
import 'dart:typed_data';

import 'package:megamorphic_cube_solver/scanner/homography.dart';
import 'package:megamorphic_cube_solver/scanner/scan_image.dart';

/// Real pixel values measured on the reference photos of the user's puzzle
/// (lit faces), physical ids 0 Yellow, 1 Red, 2 Blue, 3 Green.
const List<List<int>> truthRgb = [
  [195, 206, 9],
  [211, 53, 75],
  [12, 178, 214],
  [44, 229, 119],
];

const List<int> darkCloth = [15, 15, 15];
const List<int> skin = [177, 134, 124];

/// Renders a synthetic side: [colors] (36 physical ids) drawn into [quad]
/// of a [w] x [h] image with dark seams along the cut lines and diagonals,
/// over a dark background, plus optional pixel noise.
ScanImage renderSide(List<int> colors, Quad quad, int w, int h,
    {List<int> background = darkCloth, int noise = 10, int seed = 1}) {
  final rng = Random(seed);
  final img = ScanImage(w, h, Uint8List(w * h * 3));
  final inv = quad.fromUnitSquare!.inverse()!;
  int jitter(int v) =>
      (v + rng.nextInt(2 * noise + 1) - noise).clamp(0, 255).toInt();
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final uv = inv.apply(x + 0.5, y + 0.5);
      List<int> c = background;
      if (uv.x >= 0 && uv.x < 1 && uv.y >= 0 && uv.y < 1) {
        final fx = uv.x * 3, fy = uv.y * 3;
        final cell = fy.floor() * 3 + fx.floor();
        final lx = fx - fx.floor() - 0.5, ly = fy - fy.floor() - 0.5;
        final tri =
            ly.abs() >= lx.abs() ? (ly < 0 ? 0 : 2) : (lx > 0 ? 1 : 3);
        final seam = (lx.abs() > 0.47 || ly.abs() > 0.47) ||
            (lx.abs() - ly.abs()).abs() < 0.03;
        c = seam ? const [30, 30, 30] : truthRgb[colors[cell * 4 + tri]];
      }
      img.setPixel(x, y, jitter(c[0]), jitter(c[1]), jitter(c[2]));
    }
  }
  return img;
}

/// A slightly rotated, perspective-distorted quad roughly centred in a
/// [w] x [h] frame.
Quad tiltedQuad(double w, double h) => Quad(const [
      P2(0.27, 0.30),
      P2(0.78, 0.26),
      P2(0.74, 0.70),
      P2(0.22, 0.66),
    ].map((p) => P2(p.x * w, p.y * h)).toList());
