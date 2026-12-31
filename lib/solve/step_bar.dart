import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The progress bar of a solution. Tap it or drag along it to go to a step.
class StepBar extends StatelessWidget {
  const StepBar({
    super.key,
    required this.step,
    required this.total,
    required this.label,
    required this.onStep,
    this.above = 12,
    this.below = 6,
  });

  /// Finished steps, 0 to [total].
  final int step;
  final int total;
  final String label;
  final ValueChanged<int> onStep;

  /// Free space around the bar that can be tapped too.
  final double above, below;

  static const double _bar = 6, _knob = 14;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final done = total == 0 ? 1.0 : step / total;
    return LayoutBuilder(builder: (context, box) {
      final width = box.maxWidth;
      void goTo(Offset at) {
        final to = (at.dx / width * total).round().clamp(0, total);
        if (to != step) onStep(to);
      }

      return Semantics(
        label: label,
        excludeSemantics: true,
        child: MouseRegion(
          cursor: total == 0 ? MouseCursor.defer : SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: total == 0 ? null : (d) => goTo(d.localPosition),
            onHorizontalDragUpdate:
                total == 0 ? null : (d) => goTo(d.localPosition),
            child: SizedBox(
              height: above + _bar + below,
              child: Stack(clipBehavior: Clip.none, children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: above,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                        value: done.clamp(0.0, 1.0), minHeight: _bar),
                  ),
                ),
                if (total > 0)
                  Positioned(
                    left: math.max(0, (width - _knob) * done),
                    top: above + (_bar - _knob) / 2,
                    child: Container(
                      width: _knob,
                      height: _knob,
                      decoration: BoxDecoration(
                          color: scheme.primary, shape: BoxShape.circle),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      );
    });
  }
}
