import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/solve/solve_screen.dart';
import 'package:megamorphic_cube_solver/ui/settings.dart';
import 'package:megamorphic_cube_solver/visualizer/morphix_painter.dart';

const _solution = "R U' F2 D B' L";

Widget _app() {
  final moves = Move.parseSequence(_solution);
  final start = MorphixState.solved()
      .applyAll(moves.reversed.map((m) => m.inverse));
  return MaterialApp(
    theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
    home: SolveScreen(start: start, moves: moves),
  );
}

/// Pumps fixed frames (the highlight pulse and camera tours are finite, but
/// fixed pumping keeps the test fast and deterministic).
Future<void> _run(WidgetTester t, int ms) async {
  for (var i = 0; i < ms ~/ 50; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  testWidgets('hold card, then step through a 6-move solve with follow camera',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2200);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_app());
    expect(find.text('Hold it like this'), findsOneWidget);
    expect(
        find.textContaining('Red/Blue diamond faces you and the Red/Green '
            'diamond is on top'),
        findsOneWidget);
    expect(find.text('Red/Green diamond on top'), findsOneWidget);
    expect(find.text('Red/Blue diamond facing you'), findsOneWidget);
    expect(find.text('Step 1 of 6'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('solve-start')));
    await _run(tester, 8000);
    expect(find.text('Hold it like this'), findsNothing);
    expect(find.text('Turn it up'), findsOneWidget); // R
    expect(find.textContaining('Blue/Green diamond'), findsWidgets);
    expect(find.text('This is the right side'), findsOneWidget);
    expect(find.text('R'), findsWidgets); // notation chip still shown

    final expected = [
      ('Turn it right', 'This is the top, seen from above'), // U'
      ('Turn it twice, either way', 'This is the front, the side facing you'), // F2
      ('Turn it right', 'This is the bottom, seen from below'), // D
      (
        'Looking from behind, turn it counter-clockwise',
        'This is the back, the side away from you'
      ), // B'
      ('Turn it down', 'This is the left side'), // L
    ];
    for (var i = 0; i < expected.length; i++) {
      await tester.tap(find.byKey(const ValueKey('solve-next')));
      await _run(tester, 8000);
      expect(find.text('Step ${i + 2} of 6'), findsOneWidget);
      expect(find.text(expected[i].$1), findsOneWidget);
      expect(find.text(expected[i].$2), findsOneWidget);
    }

    // "Show me" replays without advancing.
    await tester.tap(find.byKey(const ValueKey('solve-show-me')));
    await _run(tester, 8000);
    expect(find.text('Step 6 of 6'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('solve-next')));
    await tester.pumpAndSettle();
    expect(find.text('All 6 steps done'), findsOneWidget);
    expect(find.text('Solved!'), findsOneWidget);
  });

  testWidgets('back side shows the facing-away note; follow toggle',
      (tester) async {
    addTearDown(() => followTurns.value = true);
    await tester.pumpWidget(_app());
    await tester.tap(find.byKey(const ValueKey('solve-chip-4'))); // B'
    await tester.pumpAndSettle();
    expect(find.text('Step 5 of 6'), findsOneWidget);
    expect(find.text('This is the back, the side away from you'),
        findsOneWidget);

    followTurns.value = false;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app());
    await tester.tap(find.byKey(const ValueKey('solve-chip-4')));
    await tester.pumpAndSettle();
    // The camera is at the front again: the words must fit that picture.
    expect(find.text('The back turns now. You can\'t see it from here'),
        findsOneWidget);
    expect(find.text('Reach behind and turn its top to your right'),
        findsOneWidget);
    expect(find.textContaining('ooking from behind'), findsNothing);
    followTurns.value = true;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(_app());
    await tester.tap(find.byKey(const ValueKey('solve-chip-4')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('solve-view-note')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('solve-hold')));
    await tester.pumpAndSettle();
    expect(find.text('Hold it like this'), findsOneWidget);
  });

  testWidgets('the puzzle can be centred after dragging and pinching',
      (tester) async {
    final button = find.byKey(const ValueKey('solve-centre'));
    await tester.pumpWidget(_app());
    await tester.tap(find.byKey(const ValueKey('solve-chip-4'))); // B'
    await tester.pumpAndSettle();
    expect(button, findsNothing);
    final camera = tester.widget<MorphixView>(find.byType(MorphixView)).camera!;
    final before = camera.viewDirection;
    await tester.drag(find.byType(MorphixView), const Offset(120, 40));
    camera.zoom = 1.8;
    await tester.pumpAndSettle();
    expect(camera.viewDirection.dot(before), lessThan(0.95));

    await tester.tap(button);
    await tester.pumpAndSettle();
    // The side the words describe, at the normal size.
    expect(camera.viewDirection.dot(before), greaterThan(0.999));
    expect(camera.zoom, 1);
    expect(button, findsNothing);
  });

  testWidgets('going on after zooming in returns to the normal size',
      (tester) async {
    await tester.pumpWidget(_app());
    await tester.tap(find.byKey(const ValueKey('solve-start')));
    await tester.pumpAndSettle();
    final camera = tester.widget<MorphixView>(find.byType(MorphixView)).camera!;
    camera.zoom = 2;
    await tester.tap(find.byKey(const ValueKey('solve-next')));
    await tester.pumpAndSettle();
    expect(find.text('Step 2 of 6'), findsOneWidget);
    expect(camera.zoom, 1);
  });

  testWidgets('sideways, the puzzle keeps the full height', (tester) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(MorphixView)).height, greaterThan(300));
    await tester.tap(find.byKey(const ValueKey('solve-start')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('the letters are explained on tap', (tester) async {
    await tester.pumpWidget(_app());
    await tester.tap(find.byKey(const ValueKey('solve-chip-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('solve-notation')));
    await tester.pumpAndSettle();
    expect(find.text('What the letters mean'), findsOneWidget);
  });

  testWidgets('fast autoplay keeps top badge, arrow and bottom card in sync every frame',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2200);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);

    final moves = Move.parseSequence(_solution);
    await tester.pumpWidget(_app());
    // Switch speed Normal -> Fast.
    await tester.tap(find.byKey(const ValueKey('solve-speed')));
    await tester.pump();
    expect(find.text('Fast'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('solve-play')));

    var sawDone = false;
    for (var frame = 0; frame < 2500; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      final doneFinder = find.text('All ${moves.length} steps done');
      if (doneFinder.evaluate().isNotEmpty) {
        sawDone = true;
        // Play must be disabled when solved.
        expect(
          tester.widget<IconButton>(find.byKey(const ValueKey('solve-play'))).onPressed,
          isNull,
        );
        expect(find.byKey(ValueKey('instr-${moves.length}-true')), findsOneWidget);
        break;
      }
      // Exactly one step badge and exactly one instruction card matching it.
      int? badgeStep;
      for (var s = 0; s < moves.length; s++) {
        if (find.text('Step ${s + 1} of ${moves.length}').evaluate().isNotEmpty) {
          expect(badgeStep, isNull, reason: 'Multiple step badges on frame $frame');
          badgeStep = s;
        }
      }
      expect(badgeStep, isNotNull, reason: 'Missing step badge on frame $frame');
      final m = moves[badgeStep!];
      final instrCards = find.byWidgetPredicate((w) {
        final k = w.key;
        return k is ValueKey<String> && k.value.startsWith('instr-');
      });
      expect(instrCards, findsOneWidget, reason: 'Frame $frame must render only 1 bottom card');
      expect(
        find.byKey(ValueKey('instr-$badgeStep-false')),
        findsOneWidget,
        reason: 'Bottom card must match top badge step ${badgeStep + 1} on frame $frame',
      );
      final view = tester.widget<MorphixView>(find.byType(MorphixView));
      expect(
        view.activeMove,
        m,
        reason: '3D arrow move must match step ${badgeStep + 1} on frame $frame',
      );
    }
    expect(sawDone, isTrue, reason: 'fast autoplay should finish the 6-move solve');
    // Progress bar semantics label reflects final step.
    expect(
      find.bySemanticsLabel('Step ${moves.length} of ${moves.length}'),
      findsOneWidget,
    );
  });
}
