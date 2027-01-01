/// "Which matches your puzzle?" sheet that picks the mirror layout (A/B).
///
/// A 4-colour tetrahedron exists in two mirror-image colourings. The user
/// finds the tip WITHOUT Yellow (it shows Red, Blue and Green), points it at
/// themselves and reads the three colours clockwise.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../engine/colour_scheme.dart';
import '../engine/geometry.dart';
import '../ui/puzzle_palette.dart';
import '../ui/settings.dart';

/// MODEL colours of the three faces meeting at [tip], in clockwise order as
/// seen from outside the puzzle looking straight at the tip.
List<int> clockwiseFacesAroundTip(Vec3 tip) {
  final faces = [for (var c = 0; c < 4; c++) if (faceNormals[c].dot(tip) == 1) c];
  assert(faces.length == 3);
  // a -> b is clockwise (seen from outside, i.e. from +tip) when
  // (a x b) . tip < 0.
  int crossDot(Vec3 a, Vec3 b) =>
      (a.y * b.z - a.z * b.y) * tip.x +
      (a.z * b.x - a.x * b.z) * tip.y +
      (a.x * b.y - a.y * b.x) * tip.z;
  final out = [faces.first];
  while (out.length < 3) {
    final cur = faceNormals[out.last];
    out.add(faces.firstWhere(
        (f) => !out.contains(f) && crossDot(cur, faceNormals[f]) < 0));
  }
  return out;
}

/// PHYSICAL colour ids around the tip that has no Yellow, read clockwise
/// starting at Red, for [scheme].
List<int> noYellowTipClockwise(ColourScheme scheme) {
  // Physical Yellow (0) is model colour toModel(0); the tip opposite face c
  // is tipCorners[c].
  final tip = tipCorners[scheme.toModel(0)];
  final phys = clockwiseFacesAroundTip(tip).map(scheme.toPhysical).toList();
  final r = phys.indexOf(1);
  return [for (var k = 0; k < 3; k++) phys[(r + k) % 3]];
}

/// The scheme whose no-Yellow tip reads [physicalClockwiseFromRed]
/// (e.g. `[1, 2, 3]` = Red → Blue → Green).
ColourScheme schemeForNoYellowTip(List<int> physicalClockwiseFromRed) =>
    ColourScheme.all.firstWhere((s) {
      final o = noYellowTipClockwise(s);
      return o[0] == physicalClockwiseFromRed[0] &&
          o[1] == physicalClockwiseFromRed[1] &&
          o[2] == physicalClockwiseFromRed[2];
    });

/// Opens the layout picker; sets [currentScheme] when [apply] is true.
/// [showCurrent] ticks the layout in use; off for the very first question, where
/// a tick would look like the app had already recognised the puzzle.
Future<ColourScheme?> showLayoutPicker(
  BuildContext context, {
  bool apply = true,
  bool showCurrent = true,
}) async {
  final chosen = await showModalBottomSheet<ColourScheme>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => LayoutPickerSheet(showCurrent: showCurrent),
  );
  if (chosen != null && apply) setLayout(chosen);
  return chosen;
}

class LayoutPickerSheet extends StatelessWidget {
  const LayoutPickerSheet({super.key, this.showCurrent = true});
  final bool showCurrent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final orders = [
      // Layout A first, then B.
      [1, 3, 2], // Red -> Green -> Blue
      [1, 2, 3], // Red -> Blue -> Green
    ];
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Which matches your puzzle?', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            const Text(
                'Find the tip with no yellow on it (it has red, blue and green). '
                'Point it straight at you. Start at red and go clockwise: '
                'is it red, green, blue or red, blue, green?'),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final o in orders)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: _LayoutChoice(
                        order: o,
                        scheme: schemeForNoYellowTip(o),
                        selected: showCurrent &&
                            currentScheme.value == schemeForNoYellowTip(o),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _LayoutChoice extends StatelessWidget {
  const _LayoutChoice({required this.order, required this.scheme, required this.selected});
  final List<int> order;
  final ColourScheme scheme;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fontFamily = DefaultTextStyle.of(context).style.fontFamily;
    return Semantics(
      button: true,
      selected: selected,
      label: 'Layout ${scheme.id}: '
          '${order.map((c) => physicalColourNames[c]).join(', then ')}',
      excludeSemantics: true,
      onTap: () => Navigator.of(context).pop(scheme),
      child: Card(
        key: ValueKey('layout-${scheme.id}'),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
              color: selected ? theme.colorScheme.primary : theme.dividerColor,
              width: selected ? 3 : 1),
        ),
        child: InkWell(
          onTap: () => Navigator.of(context).pop(scheme),
          child: Stack(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AspectRatio(
                      aspectRatio: 1,
                      child: CustomPaint(
                        painter: TipDiagramPainter(
                          order,
                          fontFamily: fontFamily,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (var i = 0; i < order.length; i++)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                          children: [
                            Text(
                              '${i + 1}.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(
                                color: physicalColour(order[i]),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.black.withValues(alpha: 0.45),
                                  width: 1,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              physicalColourNames[order[i]],
                              style: theme.textTheme.titleSmall,
                            ),
                          ],
                          ),
                        ),
                      ),
                    const SizedBox(height: 6),
                    Text(
                      'Layout ${scheme.id}',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (selected)
                Positioned(
                  top: 8,
                  right: 8,
                  child: Icon(
                    Icons.check_circle,
                    size: 20,
                    color: theme.colorScheme.primary,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A tetrahedron tip seen head-on: three triangular faces around the tip,
/// [physicalClockwise] coloured clockwise starting at the top, plus a
/// clockwise arrow.
class TipDiagramPainter extends CustomPainter {
  TipDiagramPainter(this.physicalClockwise, {this.fontFamily});
  final List<int> physicalClockwise;
  final String? fontFamily;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide * 0.40;
    Offset at(double deg) =>
        c + Offset(math.cos(deg * math.pi / 180), math.sin(deg * math.pi / 180)) * r;
    // Silhouette triangle pointing down: top edge between -150° and -30°.
    final verts = [at(-150), at(-30), at(90)];
    final fill = Paint()..isAntiAlias = true;
    final seam = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.06
      ..strokeJoin = StrokeJoin.round
      ..color = const Color(0xFF15151A);
    for (var k = 0; k < 3; k++) {
      final a = verts[k], b = verts[(k + 1) % 3];
      final path = Path()
        ..moveTo(c.dx, c.dy)
        ..lineTo(a.dx, a.dy)
        ..lineTo(b.dx, b.dy)
        ..close();
      fill.color = physicalColour(physicalClockwise[k]);
      canvas.drawPath(path, fill);
      canvas.drawPath(path, seam);
      final mid = (c + a + b) / 3;
      final tp = TextPainter(
        text: TextSpan(
          text: '${k + 1}',
          style: TextStyle(
              fontFamily: fontFamily,
              color: const Color(0xFF15151A),
              fontWeight: FontWeight.w800,
              fontSize: r * 0.24),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, mid - Offset(tp.width / 2, tp.height / 2));
      tp.dispose();
    }
    canvas.drawCircle(c, r * 0.06, Paint()..color = const Color(0xFFFFFFFF));
    // Clockwise arrow around the outside.
    final arrowR = r * 1.18;
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.06
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFFB0B4BC);
    const start = -150 * math.pi / 180, sweep = 100 * math.pi / 180;
    canvas.drawArc(Rect.fromCircle(center: c, radius: arrowR), start, sweep, false, arc);
    final end = start + sweep;
    final tip = c + Offset(math.cos(end), math.sin(end)) * arrowR;
    final tangent = Offset(-math.sin(end), math.cos(end)); // clockwise on screen
    final normal = Offset(math.cos(end), math.sin(end));
    final head = Path()
      ..moveTo((tip + tangent * r * 0.16).dx, (tip + tangent * r * 0.16).dy)
      ..lineTo((tip + normal * r * 0.1).dx, (tip + normal * r * 0.1).dy)
      ..lineTo((tip - normal * r * 0.1).dx, (tip - normal * r * 0.1).dy)
      ..close();
    canvas.drawPath(head, Paint()..color = arc.color);
  }

  @override
  bool shouldRepaint(TipDiagramPainter old) =>
      old.physicalClockwise.join() != physicalClockwise.join() ||
      old.fontFamily != fontFamily;
}
