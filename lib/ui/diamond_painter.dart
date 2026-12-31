import 'package:flutter/material.dart';

import 'settings.dart';

/// A side's middle diamond, split along its upright diagonal into the two
/// colours of the real centre piece.
class DiamondPainter extends CustomPainter {
  DiamondPainter(this.left, this.right, {this.outlined = false})
      : super(repaint: colourLetters);

  final Color left, right;
  final bool outlined;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final top = Offset(w / 2, 0), bottom = Offset(w / 2, h);
    final west = Offset(0, h / 2), east = Offset(w, h / 2);
    canvas.drawPath(
        Path()..addPolygon([top, west, bottom], true), Paint()..color = left);
    canvas.drawPath(
        Path()..addPolygon([top, east, bottom], true), Paint()..color = right);
    drawColourLetter(canvas, Offset(w * 0.3, h / 2), w * 0.43, left);
    drawColourLetter(canvas, Offset(w * 0.7, h / 2), w * 0.43, right);
    if (!outlined) return;
    canvas.drawPath(
      Path()..addPolygon([top, east, bottom, west], true),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = const Color(0xCC000000),
    );
  }

  @override
  bool shouldRepaint(DiamondPainter old) =>
      old.left != left || old.right != right || old.outlined != outlined;
}
