import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/assignment.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/visualizer/morphix_painter.dart';

/// While a scan is being corrected the same piece can sit in two places.
/// Some of those states have more vertices than a real puzzle; the model
/// must still be drawn (it used to turn black).
void main() {
  testWidgets('the model is drawn whatever piece is picked', (tester) async {
    for (final slot in MorphixState.homes) {
      for (final o in PuzzleAssignment.candidatesFor(slot)) {
        final state =
            PuzzleAssignment.solved().withSlot(slot, o).toMorphixState();
        await tester.pumpWidget(MaterialApp(
          home: MorphixView(key: ValueKey('$slot-${o.index}'), state: state),
        ));
        expect(tester.takeException(), isNull, reason: '$slot ${o.index}');
      }
    }
  });
}
