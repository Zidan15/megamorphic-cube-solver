import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/main.dart';
import 'package:megamorphic_cube_solver/solve/solve_screen.dart';

const _next = ValueKey('solve-next'), _hold = ValueKey('solve-hold');

Future<void> _lastTurnRunning(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 2376);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
      home: SolveScreen(
          start: MorphixState.solved().apply(Move.parse("R'")),
          moves: [Move.parse('R')])));
  await tester.tap(find.byKey(const ValueKey('solve-start')));
  await tester.pump(const Duration(milliseconds: 200));
  await tester.tap(find.byKey(_next));
  await tester.pump(const Duration(milliseconds: 100));
}

double _banner(WidgetTester tester) => tester
    .widget<ScaleTransition>(find.ancestor(
        of: find.text('Solved!'), matching: find.byType(ScaleTransition)))
    .scale
    .value;

void main() {
  testWidgets('Next twice on the last step still celebrates', (tester) async {
    await _lastTurnRunning(tester);
    await tester.tap(find.byKey(_next));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1500));
    expect(find.text('All 1 steps done'), findsOneWidget);
    expect(_banner(tester), 1);
  });

  testWidgets('How to hold during the last turn ends on the solved puzzle',
      (tester) async {
    await _lastTurnRunning(tester);
    await tester.tap(find.byKey(_hold));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1500));
    expect(find.text('Hold it like this'), findsNothing);
    expect(_banner(tester), 1);
    expect(tester.widget<TextButton>(find.byKey(_hold)).onPressed, isNull);
  });

  testWidgets('solving is started once, however often it is tapped',
      (tester) async {
    await tester.pumpWidget(const MegamorphicApp());
    await tester.pump();
    final ctx = tester.element(find.byType(HomeScreen));
    final state = MorphixState.solved().apply(Move.parse('R'));
    solveAndShow(ctx, state);
    solveAndShow(ctx, state);
    await tester.pump();
    expect(find.byType(AlertDialog), findsOneWidget);
    for (var i = 0;
        i < 100 && find.byType(SolveScreen).evaluate().isEmpty;
        i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(seconds: 1));
    Navigator.of(ctx).pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SolveScreen), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
  });

  test('an empty move is a bad move', () {
    expect(() => Move.parse(' '), throwsFormatException);
  });
}
