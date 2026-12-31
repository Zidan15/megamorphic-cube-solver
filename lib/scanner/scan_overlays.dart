import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../ui/settings.dart';
import 'homography.dart';
import 'recognition.dart' show kTargetHalf;

const Color _glowGood = Color(0xFF39FF88);
const Color _glowSearching = Color(0xFF4FD8FF);

/// Draws a glowing quadrilateral (doc-scanner "detected page" look).
void paintGlowQuad(Canvas canvas, List<Offset> pts, Color color,
    {double fillAlpha = 0.12, double width = 2.5}) {
  final path = Path()..addPolygon(pts, true);
  canvas.drawPath(
      path, Paint()..color = color.withValues(alpha: fillAlpha));
  canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width * 4
        ..strokeJoin = StrokeJoin.round
        ..color = color.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8));
  canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeJoin = StrokeJoin.round
        ..color = color);
}

/// The four corners (top, right, bottom, left) of a diamond.
List<Offset> _diamond(Offset c, double half) => [
      c.translate(0, -half),
      c.translate(half, 0),
      c.translate(0, half),
      c.translate(-half, 0),
    ];

/// Live camera overlay: the middle diamond at its guided size, its halves
/// outlined in the colours that belong there, with the cut lines around it.
/// Those are the same on every scramble (the outer shape is not), so they
/// can really be matched. Turns green when they match and fills up while the
/// photo is about to be taken.
class LiveGuidePainter extends CustomPainter {
  LiveGuidePainter({
    required this.good,
    required this.progress,
    required this.left,
    required this.right,
  });

  final bool good;

  /// Auto-capture progress 0..1.
  final double progress;

  /// Colours of the diamond's halves.
  final Color left, right;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final half = size.shortestSide * kTargetHalf;
    final d = _diamond(c, half);
    Paint stroke(double width, Color color) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;

    // The cuts between the pieces: the diamond's edges carried on outwards.
    for (final (w, col) in [(5.0, const Color(0x66000000)), (2.0, Colors.white70)]) {
      for (var i = 0; i < 4; i++) {
        for (final j in [(i + 1) % 4, (i + 3) % 4]) {
          final dir = d[i] - d[j];
          canvas.drawLine(d[i] + dir * 0.08, d[i] + dir * 0.9, stroke(w, col));
        }
      }
    }
    final outline = Path()..addPolygon(d, true);
    canvas.drawPath(outline, stroke(10, const Color(0xB3000000)));
    if (good) {
      canvas.drawPath(outline, stroke(5, Colors.white));
      for (final m in outline.computeMetrics()) {
        canvas.drawPath(m.extractPath(0, m.length * progress.clamp(0, 1)),
            stroke(8, _glowGood));
      }
    } else {
      canvas.drawPath(Path()..addPolygon([d[0], d[3], d[2]], false),
          stroke(6, left));
      canvas.drawPath(Path()..addPolygon([d[0], d[1], d[2]], false),
          stroke(6, right));
      drawColourLetter(canvas, c - Offset(half * 0.75, half * 0.75), half * 0.22, left);
      drawColourLetter(canvas, c + Offset(half * 0.75, -half * 0.75), half * 0.22, right);
    }
  }

  @override
  bool shouldRepaint(LiveGuidePainter old) =>
      old.good != good ||
      old.progress != progress ||
      old.left != left ||
      old.right != right;
}

/// Picture of how to hold the puzzle for one photo: only the middle diamond
/// is coloured, because the other pieces can be anything.
class HoldPicture extends StatelessWidget {
  const HoldPicture({super.key, required this.left, required this.right});

  final Color left, right;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.infinite, painter: _HoldPainter(left, right));
}

class _HoldPainter extends CustomPainter {
  _HoldPainter(this.left, this.right);
  final Color left, right;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide * 0.46;
    final half = r * 0.42;
    canvas.save();
    canvas.clipPath(Path()
      ..addOval(Rect.fromCenter(center: c, width: r * 1.75, height: r * 2)));
    canvas.drawColor(const Color(0xFF101216), BlendMode.srcOver);
    // 3x3 pieces, turned to stand on a corner.
    for (var i = -2; i <= 2; i++) {
      for (var j = -2; j <= 2; j++) {
        if (i == 0 && j == 0) continue;
        final at = c + Offset((i - j) * half, (i + j) * half);
        canvas.drawPath(
            Path()..addPolygon(_diamond(at, half * 0.92), true),
            Paint()
              ..color = (i.abs() + j.abs()).isOdd
                  ? const Color(0xFF8B9099)
                  : const Color(0xFF6F747D));
      }
    }
    canvas.restore();
    final d = _diamond(c, half * 0.94);
    canvas.drawPath(
        Path()..addPolygon([d[0], d[3], d[2]], true), Paint()..color = left);
    canvas.drawPath(
        Path()..addPolygon([d[0], d[1], d[2]], true), Paint()..color = right);
    drawColourLetter(canvas, c - Offset(half * 0.4, 0), half * 0.5, left);
    drawColourLetter(canvas, c + Offset(half * 0.4, 0), half * 0.5, right);
    canvas.drawPath(
        Path()..addPolygon(d, true),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(2, r * 0.045)
          ..strokeJoin = StrokeJoin.round
          ..color = Colors.white);
  }

  @override
  bool shouldRepaint(_HoldPainter old) =>
      old.left != left || old.right != right;
}

/// Doc-scanner style review: the captured still with the outline quad, its
/// projected 3x3 cut lines and 4 draggable corner handles.
class QuadEditor extends StatefulWidget {
  const QuadEditor({
    super.key,
    required this.image,
    required this.quad,
    required this.onChanged,
    this.onChangeEnd,
    this.padding = 28,
  });

  final ui.Image image;

  /// Free space around the photo so corner handles near its edge stay easy
  /// to grab.
  final double padding;

  /// Outline in [image] pixel coordinates (TL, TR, BR, BL).
  final Quad quad;
  final ValueChanged<Quad> onChanged;
  final ValueChanged<Quad>? onChangeEnd;

  static Key handleKey(int i) => Key('quad-handle-$i');

  @override
  State<QuadEditor> createState() => _QuadEditorState();
}

class _QuadEditorState extends State<QuadEditor> {
  int? _active;
  late Quad _quad = widget.quad;

  @override
  void didUpdateWidget(QuadEditor old) {
    super.didUpdateWidget(old);
    if (_active == null) _quad = widget.quad;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final iw = widget.image.width.toDouble();
      final ih = widget.image.height.toDouble();
      final pad = widget.padding;
      final s = math.min((box.maxWidth - 2 * pad) / iw,
          (box.maxHeight - 2 * pad) / ih);
      final ox = (box.maxWidth - iw * s) / 2, oy = (box.maxHeight - ih * s) / 2;
      Offset toCanvas(P2 p) => Offset(ox + p.x * s, oy + p.y * s);

      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (d) {
          var best = -1;
          var bestD = 56.0;
          for (var i = 0; i < 4; i++) {
            final dd = (toCanvas(_quad[i]) - d.localPosition).distance;
            if (dd < bestD) {
              bestD = dd;
              best = i;
            }
          }
          setState(() => _active = best < 0 ? null : best);
        },
        onPanUpdate: (d) {
          final i = _active;
          if (i == null) return;
          final p = _quad[i];
          final np = P2((p.x + d.delta.dx / s).clamp(0, iw).toDouble(),
              (p.y + d.delta.dy / s).clamp(0, ih).toDouble());
          setState(() => _quad = _quad.withCorner(i, np));
          widget.onChanged(_quad);
        },
        onPanEnd: (_) {
          if (_active == null) return;
          // A crossed or dented outline can't be read: go back to the last
          // good one instead of showing corners that are not used.
          final ok = _quad.isConvex;
          setState(() {
            _active = null;
            if (!ok) _quad = widget.quad;
          });
          if (ok) widget.onChangeEnd?.call(_quad);
        },
        child: Stack(children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _QuadEditorPainter(
                  widget.image, _quad, s, Offset(ox, oy), _active),
            ),
          ),
          for (var i = 0; i < 4; i++)
            Positioned(
              left: toCanvas(_quad[i]).dx - 22,
              top: toCanvas(_quad[i]).dy - 22,
              width: 44,
              height: 44,
              child: IgnorePointer(
                  child: SizedBox(key: QuadEditor.handleKey(i))),
            ),
        ]),
      );
    });
  }
}

class _QuadEditorPainter extends CustomPainter {
  final ui.Image image;
  final Quad quad;
  final double scale;
  final Offset origin;
  final int? active;
  _QuadEditorPainter(
      this.image, this.quad, this.scale, this.origin, this.active);

  Offset _c(P2 p) => Offset(origin.dx + p.x * scale, origin.dy + p.y * scale);

  @override
  void paint(Canvas canvas, Size size) {
    final dst = Rect.fromLTWH(origin.dx, origin.dy, image.width * scale,
        image.height * scale);
    canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        dst,
        Paint()..filterQuality = FilterQuality.medium);
    final pts = [for (final p in quad.corners) _c(p)];
    // Dim outside the quad.
    canvas.drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(dst)
          ..addPolygon(pts, true),
        Paint()..color = const Color(0x8C000000));
    paintGlowQuad(canvas, pts, _glowSearching, fillAlpha: 0);
    for (var i = 0; i < 4; i++) {
      final on = i == active;
      // Small outline ring: does not hide the tip underneath.
      canvas.drawCircle(
          pts[i],
          on ? 11 : 9,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.5
            ..color = const Color(0x99000000));
      canvas.drawCircle(
          pts[i],
          on ? 11 : 9,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8
            ..color = on ? const Color(0xFF4FD8FF) : Colors.white);
    }
  }

  @override
  bool shouldRepaint(_QuadEditorPainter old) =>
      old.image != image ||
      old.quad != quad ||
      old.scale != scale ||
      old.origin != origin ||
      old.active != active;
}
