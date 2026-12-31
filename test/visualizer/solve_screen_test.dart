import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/solve/solve_screen.dart';
import 'package:megamorphic_cube_solver/visualizer/morphix_painter.dart';

Widget _app() {
  final start =
      MorphixState.solved().applyAll(Move.parseSequence("R U R' U'"));
  final moves = Move.parseSequence("U R U' R'");
  return MaterialApp(
    theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
    home: SolveScreen(start: start, moves: moves),
  );
}

void main() {
  testWidgets('Next steps through all moves to Solved', (tester) async {
    await tester.pumpWidget(_app());
    expect(find.text('Step 1 of 4'), findsOneWidget);
    expect(find.text('U'), findsWidgets); // notation chip

    for (var i = 2; i <= 4; i++) {
      await tester.tap(find.byKey(const ValueKey('solve-next')));
      await tester.pump(); // starts the turn animation
      await tester.pumpAndSettle();
      expect(find.text('Step $i of 4'), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('solve-next')));
    await tester.pumpAndSettle();
    expect(find.text('All 4 steps done'), findsOneWidget);
    expect(find.text('Solved!'), findsOneWidget);

    // Previous goes back one step.
    await tester.tap(find.byKey(const ValueKey('solve-prev')));
    await tester.pumpAndSettle();
    expect(find.text('Step 4 of 4'), findsOneWidget);
    expect(find.text('Solved!'), findsNothing);

    // Reset returns to the start.
    await tester.tap(find.byKey(const ValueKey('solve-reset')));
    await tester.pumpAndSettle();
    expect(find.text('Step 1 of 4'), findsOneWidget);
  });

  testWidgets('Play auto-advances to the end and stops', (tester) async {
    await tester.pumpWidget(_app());
    await tester.tap(find.byKey(const ValueKey('solve-play')));
    for (var i = 0; i < 450; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    expect(find.text('All 4 steps done'), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
  });

  testWidgets('Pause stops auto-play; chips jump; reset view works',
      (tester) async {
    await tester.pumpWidget(_app());
    await tester.tap(find.byKey(const ValueKey('solve-play')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const ValueKey('solve-play'))); // pause
    await tester.pumpAndSettle();
    // It stops right there, in the middle of the turn.
    expect(find.text('Step 1 of 4'), findsOneWidget);
    await tester.pump(const Duration(seconds: 9));
    expect(find.text('Step 1 of 4'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('solve-chip-3')));
    await tester.pumpAndSettle();
    expect(find.text('Step 4 of 4'), findsOneWidget);

    await tester.drag(find.byType(MorphixView), const Offset(80, 20));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('solve-centre')));
    await tester.pumpAndSettle();
  });
}
