/// Review widgets that show the REAL puzzle appearance: the photo with the
/// 3D model's piece seams projected onto it (AR style), and a picture-to-
/// picture comparison of the photo with a 3D render of what was read.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../engine/geometry.dart';
import '../engine/morphix_state.dart';
import '../visualizer/morphix_mesh.dart';
import '../visualizer/morphix_painter.dart';
import 'homography.dart';
import 'recognition.dart';
import 'photo_fit.dart';

export 'photo_fit.dart' show displayRotation;

MorphixState rotatedWhole(MorphixState s, Mat3 g) => MorphixState.fromPieces(
    [for (final p in s.pieces) Piece(p.id, p.home, g * p.rot)]);

/// Scale (pixels per cube unit) MorphixPainter uses for a [size] canvas.
double painterScale(Size size, {double zoom = 1}) =>
    math.min(size.width, size.height) /
    2 /
    (MorphixMesh.standard.k * 1.95 + 0.6) *
    zoom;

/// Paints the curved piece seams of [state] as the camera of [pose] sees
/// it, hidden lines removed. [toCanvas] maps photo pixels to the canvas.
void paintSeams(Canvas canvas, Rect bounds, MorphixState state, Side side,
    int quarter, Pose pose, Offset Function(P2) toCanvas,
    {Color color = const Color(0xE6FFFFFF), double width = 1.3}) {
  canvas.saveLayer(bounds, Paint());
  final clear = Paint()..blendMode = BlendMode.clear;
  final line = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeJoin = StrokeJoin.round
    ..color = color;
  PoseProjector(side, quarter, pose).forEachVisiblePatch(state,
      (patch, outline, piece) {
    final path = Path()..addPolygon([for (final q in outline) toCanvas(q)], true);
    canvas.drawPath(path, clear);
    if (patch.isColored) canvas.drawPath(path, line);
  });
  canvas.restore();
}

/// The captured photo, fitted into the widget, with the read puzzle's seams
/// on top. When the seams sit on the real seams, the read is right.
class SeamPhoto extends StatelessWidget {
  const SeamPhoto({
    super.key,
    required this.image,
    required this.state,
    required this.side,
    required this.quarter,
    required this.pose,
    this.padding = 12,
    this.showSeams = true,
  });

  final ui.Image image;
  final MorphixState state;
  final Side side;
  final int quarter;
  final Pose pose;
  final double padding;
  final bool showSeams;

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.infinite,
        painter: _SeamPhotoPainter(this),
      );
}

class _SeamPhotoPainter extends CustomPainter {
  _SeamPhotoPainter(this.w);
  final SeamPhoto w;

  @override
  void paint(Canvas canvas, Size size) {
    final iw = w.image.width.toDouble(), ih = w.image.height.toDouble();
    final s = math.min((size.width - 2 * w.padding) / iw,
        (size.height - 2 * w.padding) / ih);
    final ox = (size.width - iw * s) / 2, oy = (size.height - ih * s) / 2;
    final dst = Rect.fromLTWH(ox, oy, iw * s, ih * s);
    canvas.drawImageRect(w.image, Rect.fromLTWH(0, 0, iw, ih), dst,
        Paint()..filterQuality = FilterQuality.medium);
    if (!w.showSeams) return;
    paintSeams(canvas, dst, w.state, w.side, w.quarter, w.pose,
        (p) => Offset(ox + p.x * s, oy + p.y * s),
        width: 1.2);
  }

  @override
  bool shouldRepaint(_SeamPhotoPainter old) =>
      old.w.image != w.image ||
      old.w.state != w.state ||
      old.w.pose != w.pose ||
      old.w.quarter != w.quarter ||
      old.w.showSeams != w.showSeams ||
      old.w.side != w.side;
}

/// The photo cropped around the puzzle, the way round it was taken, at the same
/// scale as a [MorphixView] of the same size.
class PhotoCrop extends StatelessWidget {
  const PhotoCrop(
      {super.key, required this.image, required this.pose, this.size = 150});

  final ui.Image image;
  final Pose pose;
  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox.square(
          dimension: size,
          child: CustomPaint(painter: _CropPainter(image, pose)),
        ),
      );
}

class _CropPainter extends CustomPainter {
  _CropPainter(this.image, this.pose);
  final ui.Image image;
  final Pose pose;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF111111));
    final k = painterScale(size) / pose.scale;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(k);
    canvas.translate(-pose.cx, -pose.cy);
    canvas.drawImage(image, Offset.zero, Paint()..filterQuality = FilterQuality.medium);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CropPainter old) => old.image != image || old.pose != pose;
}

/// "Your photo" next to "What was read": a 3D render of [state] seen the
/// same way as the photo. Tap a piece in the render to fix it ([onTapSlot]
/// gets the slot in puzzle coordinates). [unsure] pieces glow.
class ReadComparison extends StatefulWidget {
  const ReadComparison({
    super.key,
    required this.image,
    required this.pose,
    required this.state,
    required this.side,
    required this.quarter,
    required this.unsure,
    this.onTapSlot,
    this.size = 150,
    this.pointOut = false,
  });

  /// Draws attention to the render: the user has to tap a piece in it.
  final bool pointOut;

  final ui.Image image;
  final Pose pose;
  final MorphixState state;
  final Side side;
  final int quarter;
  final Set<Vec3> unsure;
  final ValueChanged<Vec3>? onTapSlot;
  final double size;

  static const Key renderKey = Key('scan-read-render');

  @override
  State<ReadComparison> createState() => _ReadComparisonState();
}

class _ReadComparisonState extends State<ReadComparison> {
  late MorphixCamera _camera = _makeCamera();

  MorphixCamera _makeCamera() => MorphixCamera(
      defaultYaw: widget.pose.yaw,
      defaultPitch: widget.pose.pitch,
      // Turned like the photo (roll is clockwise there).
      defaultRoll: -widget.pose.roll,
      distance: widget.pose.cameraDistance);

  @override
  void didUpdateWidget(ReadComparison old) {
    super.didUpdateWidget(old);
    if (old.pose != widget.pose) {
      _camera.dispose();
      _camera = _makeCamera();
    }
  }

  @override
  void dispose() {
    _camera.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final g = displayRotation(widget.side, widget.quarter);
    final shown = rotatedWhole(widget.state, g);
    final label = theme.textTheme.labelMedium
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    Widget caption(String text) => SizedBox(
          width: widget.size,
          child: Text(text, textAlign: TextAlign.center, style: label),
        );
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Column(children: [
          PhotoCrop(image: widget.image, pose: widget.pose, size: widget.size),
          const SizedBox(height: 4),
          caption('Your photo'),
        ]),
        const SizedBox(width: 12),
        Column(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Container(
              key: ReadComparison.renderKey,
              width: widget.size,
              height: widget.size,
              color: const Color(0xFF111111),
              foregroundDecoration: widget.pointOut
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: theme.colorScheme.primary, width: 4),
                    )
                  : null,
              child: MorphixView(
                state: shown,
                camera: _camera,
                showArrow: false,
                highlightSlots: {for (final s in widget.unsure) g.apply(s)},
                onTapSlot: widget.onTapSlot == null
                    ? null
                    : (s) => widget.onTapSlot!(g.transpose.apply(s)),
              ),
            ),
          ),
          const SizedBox(height: 4),
          caption('What the app saw'),
        ]),
      ],
    );
  }
}
