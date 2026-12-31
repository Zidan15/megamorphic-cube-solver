// Realistic synthetic photos of the puzzle, rendered with the app's own
// pillowed stickerless MorphixPainter, for the recognition harness.
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:megamorphic_cube_solver/engine/colour_scheme.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/scanner/homography.dart';
import 'package:megamorphic_cube_solver/scanner/scan_geometry.dart';
import 'package:megamorphic_cube_solver/scanner/scan_image.dart';
import 'package:megamorphic_cube_solver/visualizer/morphix_painter.dart';

/// Whole-puzzle rotation that brings [side] to face the camera (+z) with
/// its net "up" pointing up (+y) and net "right" to the right (+x).
Mat3 viewRotation(Side side) {
  final r = side.netRight, u = side.netUp, n = side.normal;
  return Mat3([r.x, r.y, r.z, u.x, u.y, u.z, n.x, n.y, n.z]);
}

MorphixState rotatedWhole(MorphixState s, Mat3 g) => MorphixState.fromPieces(
    [for (final p in s.pieces) Piece(p.id, p.home, g * p.rot)]);

/// Photo conditions.
class PhotoSpec {
  final double yaw, pitch; // camera tilt (radians)
  final double roll; // in-plane rotation (radians, clockwise on screen)
  final double zoom;
  final Move? move; // a layer slightly turned (in the rotated frame)
  final double progress;
  final double brightness;
  final List<double> gains; // white-balance shift
  final bool skin;
  final int seed;
  const PhotoSpec({
    this.yaw = 0,
    this.pitch = 0,
    this.roll = 0,
    this.zoom = 1,
    this.move,
    this.progress = 0,
    this.brightness = 1,
    this.gains = const [1, 1, 1],
    this.skin = false,
    this.seed = 1,
  });

  /// Random realistic conditions. Quarter-turn rolls happen with
  /// probability [quarterRollP].
  /// [diamondUp]: held as the app guides instead, the line of the (state's)
  /// side's middle diamond straight up with its first colour on the left.
  factory PhotoSpec.random(Random rng,
      {double quarterRollP = 0.25, (MorphixState, Side)? diamondUp}) {
    double u(double a) => (rng.nextDouble() * 2 - 1) * a;
    const deg = pi / 180;
    final quarter = rng.nextDouble() < quarterRollP ? 1 + rng.nextInt(3) : 0;
    return PhotoSpec(
      yaw: u(10 * deg),
      pitch: u(10 * deg),
      roll: (diamondUp == null
              ? quarter * pi / 2
              : guidedRoll(diamondUp.$1, diamondUp.$2)) +
          u(12 * deg),
      zoom: 0.85 + rng.nextDouble() * 0.5,
      move: rng.nextDouble() < 0.5
          ? Move(Side.values[rng.nextInt(6)], rng.nextBool() ? 1 : 3)
          : null,
      progress: 0.08 + rng.nextDouble() * 0.1,
      brightness: 0.75 + rng.nextDouble() * 0.45,
      gains: [1 + u(0.12), 1 + u(0.08), 1 + u(0.12)],
      skin: rng.nextDouble() < 0.5,
      seed: rng.nextInt(1 << 30),
    );
  }

  Map<String, Object?> toJson() => {
        'yawDeg': (yaw * 180 / pi).toStringAsFixed(1),
        'pitchDeg': (pitch * 180 / pi).toStringAsFixed(1),
        'rollDeg': (roll * 180 / pi).toStringAsFixed(1),
        'layerOff': move?.toString(),
        'skin': skin,
      };
}

/// Roll (clockwise) that puts the first colour of [side]'s middle diamond on
/// the left and the other on the right, however the diamond is turned.
double guidedRoll(MorphixState state, Side side,
    [ColourScheme scheme = ColourScheme.standard]) {
  final left = scheme.toModel(centerPhysical(side, scheme).first);
  var x = 0.0, y = 0.0;
  for (var t = 0; t < 4; t++) {
    if (state.stickers[StickerIndex.of(side, 4, t)] != left) continue;
    x += const [0, 1, 0, -1][t];
    y += const [1, 0, -1, 0][t];
  }
  // Direction of that half on screen (y up), turned clockwise to point left.
  return atan2(y, x) - pi;
}

class SyntheticPhoto {
  final ScanImage image;
  final Uint8List png;
  const SyntheticPhoto(this.image, this.png);
}

/// Renders [state] seen straight at [side] under [spec]. Must run inside
/// `tester.runAsync`.
Future<SyntheticPhoto> renderPhoto(MorphixState state, Side side, PhotoSpec spec,
    {int width = 480, int height = 640, bool wantPng = false}) async {
  final rng = Random(spec.seed);
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec);
  final size = Size(width.toDouble(), height.toDouble());
  // Dark cloth with soft folds.
  canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF131313));
  for (var i = 0; i < 6; i++) {
    final shade = 12 + rng.nextInt(14);
    canvas.drawOval(
        Rect.fromCenter(
            center: Offset(rng.nextDouble() * width, rng.nextDouble() * height),
            width: 80 + rng.nextDouble() * 300,
            height: 40 + rng.nextDouble() * 200),
        Paint()
          ..color = Color.fromARGB(255, shade, shade, shade + 2)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 25));
  }
  final cam = MorphixCamera(defaultYaw: spec.yaw, defaultPitch: spec.pitch)
    ..zoom = spec.zoom;
  final shown = rotatedWhole(state, viewRotation(side));
  final c = size.center(Offset.zero);
  canvas.save();
  canvas.translate(c.dx, c.dy);
  canvas.rotate(spec.roll);
  canvas.translate(-c.dx, -c.dy);
  MorphixPainter(
    state: shown,
    camera: cam,
    activeMove: spec.move,
    progress: spec.move == null ? 0 : spec.progress,
    showArrow: false,
  ).paint(canvas, size);
  canvas.restore();
  if (spec.skin) {
    // A thumb over one edge of the puzzle.
    final half = min(width, height) / 2 * 2.13 / 4.99 * spec.zoom;
    final a = rng.nextDouble() * 2 * pi;
    final centre = c + Offset(cos(a), sin(a)) * half * 1.05;
    canvas.save();
    canvas.translate(centre.dx, centre.dy);
    canvas.rotate(a);
    canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: half * 0.7, height: half * 0.45),
        Paint()..color = const Color(0xFFB1867C));
    canvas.drawOval(
        Rect.fromCenter(
            center: const Offset(-6, -4), width: half * 0.45, height: half * 0.22),
        Paint()
          ..color = const Color(0xFFC79A8E)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6));
    canvas.restore();
  }
  cam.dispose();
  final img = await rec.endRecording().toImage(width, height);
  final data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  final rgba = data.buffer.asUint8List();
  // Exposure, white balance and sensor noise.
  for (var i = 0; i < rgba.length; i += 4) {
    for (var k = 0; k < 3; k++) {
      final noise = (rng.nextDouble() + rng.nextDouble() - 1) * 16;
      final v = rgba[i + k] * spec.brightness * spec.gains[k] + noise;
      rgba[i + k] = v.round().clamp(0, 255);
    }
  }
  Uint8List png = Uint8List(0);
  if (wantPng) {
    final out = await _encodePng(rgba, width, height);
    png = out;
  }
  img.dispose();
  return SyntheticPhoto(ScanImage.fromRgba(rgba, width, height), png);
}

Future<Uint8List> _encodePng(Uint8List rgba, int w, int h) async {
  final buf = await ui.ImmutableBuffer.fromUint8List(rgba);
  final desc = ui.ImageDescriptor.raw(buf,
      width: w, height: h, pixelFormat: ui.PixelFormat.rgba8888);
  final codec = await desc.instantiateCodec();
  final frame = await codec.getNextFrame();
  final bytes =
      (await frame.image.toByteData(format: ui.ImageByteFormat.png))!;
  frame.image.dispose();
  codec.dispose();
  desc.dispose();
  buf.dispose();
  return bytes.buffer.asUint8List();
}

/// Where the 4 (solved-shape) tetrahedron tips of [side]'s view land in the
/// photo: the ideal outline quad, TL, TR, BR, BL in the canonical frame.
Quad oracleQuad(Side side, PhotoSpec spec, {int width = 480, int height = 640}) {
  const k = 2.25, tipDisplaced = 3.697, tipR = 3.8971;
  const kk = k * tipDisplaced / tipR;
  final g = viewRotation(side);
  final cy = cos(spec.yaw), sy = sin(spec.yaw);
  final cp = cos(spec.pitch), sp = sin(spec.pitch);
  final scale = min(width, height) / 2 / (k * 1.95 + 0.6) * spec.zoom;
  final cx0 = width / 2, cy0 = height / 2;
  P2 project(List<double> p) {
    // view = rx(pitch) * ry(yaw)
    final x1 = cy * p[0] + sy * p[2], y1 = p[1], z1 = -sy * p[0] + cy * p[2];
    final x2 = x1, y2 = cp * y1 - sp * z1, z2 = sp * y1 + cp * z1;
    final f = 14.0 / (14.0 - z2);
    final dx = x2 * f * scale, dy = -y2 * f * scale;
    final cr = cos(spec.roll), sr = sin(spec.roll);
    return P2(cx0 + dx * cr - dy * sr, cy0 + dx * sr + dy * cr);
  }

  final byCorner = <(int, int), P2>{};
  for (final t in tipCorners) {
    final v = g.apply(t);
    byCorner[(v.x, v.y)] =
        project([v.x * kk, v.y * kk, v.z * kk]);
  }
  return Quad([
    byCorner[(-1, 1)]!,
    byCorner[(1, 1)]!,
    byCorner[(1, -1)]!,
    byCorner[(-1, -1)]!,
  ]);
}
