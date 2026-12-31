import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/solve/solve_screen.dart';
import 'package:megamorphic_cube_solver/visualizer/morphix_painter.dart';

const _solution = "R U' F2 D B' L R2 U F' D2 L' B R U2 F D' L2 U B2 R2";

Finder _key(String k) => find.byKey(ValueKey(k));

MorphixView _view(WidgetTester t) =>
    t.widget<MorphixView>(find.byType(MorphixView));

Future<void> _run(WidgetTester t, int ms) async {
  for (var i = 0; i < ms ~/ 50; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _open(WidgetTester t) async {
  t.view.physicalSize = const Size(1080, 2376);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final moves = Move.parseSequence(_solution);
  final start = MorphixState.solved()
      .applyAll(moves.reversed.map((m) => m.inverse));
  await t.pumpWidget(MaterialApp(
    theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
    home: SolveScreen(start: start, moves: moves),
  ));
}

/// Nothing on screen moves for a while.
Future<void> _expectStill(WidgetTester t) async {
  final p = _view(t).progress, view = [..._view(t).camera!.viewMatrix];
  await _run(t, 9000);
  expect(_view(t).progress, p);
  expect(_view(t).camera!.viewMatrix, view);
}

void main() {
  testWidgets('pause works at every moment of autoplay', (tester) async {
    await _open(tester);
    // Turning, waiting and swinging the camera all happen in this time.
    for (var ms = 100; ms <= 12000; ms += 700) {
      await tester.tap(_key('solve-play'));
      await _run(tester, ms);
      expect(find.byTooltip('Pause'), findsOneWidget);
      await tester.tap(_key('solve-play'));
      await tester.pump();
      expect(find.byTooltip('Play'), findsOneWidget);
      await _expectStill(tester);
      await tester.tap(_key('solve-reset'));
      await _run(tester, 5000);
    }
  });

  testWidgets('a turn started with Next can be paused and carried on',
      (tester) async {
    await _open(tester);
    await tester.tap(_key('solve-start'));
    await _run(tester, 3000);
    await tester.tap(_key('solve-next'));
    await _run(tester, 700);
    expect(find.byTooltip('Pause'), findsOneWidget);
    await tester.tap(_key('solve-play'));
    await tester.pump();
    final half = _view(tester).progress;
    expect(half, inExclusiveRange(0.1, 0.9));
    await _expectStill(tester);
    // Next finishes this turn, it does not skip one.
    await tester.tap(_key('solve-next'));
    await tester.pump();
    expect(_view(tester).progress, greaterThanOrEqualTo(half));
    await _run(tester, 8000);
    expect(find.text('Step 2 of 20'), findsOneWidget);
    // Previous on a half turn goes back to the start of the same step.
    await tester.tap(_key('solve-next'));
    await _run(tester, 700);
    await tester.tap(_key('solve-play'));
    await tester.pump();
    await tester.tap(_key('solve-prev'));
    await _run(tester, 8000);
    expect(find.text('Step 2 of 20'), findsOneWidget);
    expect(_view(tester).progress, 0);
  });

  testWidgets('the side is shown before it turns', (tester) async {
    await _open(tester);
    await tester.tap(_key('solve-next'));
    var turned = false;
    for (var i = 0; i < 100 && !turned; i++) {
      await _run(tester, 50);
      if (_view(tester).progress > 0) {
        turned = true;
        await _run(tester, 50);
        final m = [..._view(tester).camera!.viewMatrix];
        await _run(tester, 300);
        expect(_view(tester).camera!.viewMatrix, m);
      }
    }
    expect(turned, isTrue);
  });

  testWidgets('play carries on after a pause', (tester) async {
    await _open(tester);
    await tester.tap(_key('solve-play'));
    await _run(tester, 700);
    await tester.tap(_key('solve-play'));
    await _run(tester, 500);
    await tester.tap(_key('solve-play'));
    await _run(tester, 9000);
    expect(find.text('Step 1 of 20'), findsNothing);
    expect(find.byTooltip('Pause'), findsOneWidget);
    await tester.tap(_key('solve-play'));
    await tester.pump();
  });

  testWidgets('autoplay leaves time to do each step on the real puzzle',
      (tester) async {
    await _open(tester);
    await tester.tap(_key('solve-play'));
    while (find.text('Step 2 of 20').evaluate().isEmpty) {
      await _run(tester, 50);
    }
    // The view swings calmly, and only then the waiting time starts.
    var last = _view(tester).camera!.viewDirection;
    for (var ms = 0; ms < 3500; ms += 50) {
      await _run(tester, 50);
      final now = _view(tester).camera!.viewDirection;
      expect(math.acos(now.dot(last).clamp(-1.0, 1.0)), lessThan(0.13));
      last = now;
      expect(_view(tester).progress, 0);
    }
    await tester.tap(_key('solve-play'));
    await tester.pump();
  });

  testWidgets('a wrong tap on a step can be taken back', (tester) async {
    await _open(tester);
    for (var i = 0; i < 2; i++) {
      await tester.tap(_key('solve-next'));
      await _run(tester, 8000);
    }
    expect(find.text('Step 3 of 20'), findsOneWidget);
    expect(_key('solve-back-to-step'), findsNothing);
    await tester.tap(_key('solve-chip-4'));
    await _run(tester, 8000);
    await tester.tap(_key('solve-chip-1'));
    await _run(tester, 8000);
    expect(find.text('Step 2 of 20'), findsOneWidget);
    await tester.tap(find.text('Back to step 3'));
    await _run(tester, 8000);
    expect(find.text('Step 3 of 20'), findsOneWidget);
    expect(_key('solve-back-to-step'), findsNothing);
    // Or stay at the new step.
    await tester.tap(_key('solve-chip-4'));
    await _run(tester, 8000);
    await tester.tap(find.byTooltip('Stay here'));
    await _run(tester, 500);
    expect(_key('solve-back-to-step'), findsNothing);
    expect(find.text('Step 5 of 20'), findsOneWidget);
  });

  testWidgets('the strip stays put on a tap and always shows the current step',
      (tester) async {
    await _open(tester);
    await tester.tap(_key('solve-start'));
    await _run(tester, 8000);
    final strip = tester.getRect(find.byType(ListView));
    final spot = tester.getTopLeft(_key('solve-chip-3'));
    await tester.tap(_key('solve-chip-3'));
    await _run(tester, 8000);
    expect(tester.getTopLeft(_key('solve-chip-3')), spot);

    var moved = 0;
    var last = tester.state<ScrollableState>(find.descendant(
        of: find.byType(ListView), matching: find.byType(Scrollable)));
    var offset = last.position.pixels;
    void check(int i) {
      final r = tester.getRect(_key('solve-chip-$i'));
      expect(r.left, greaterThanOrEqualTo(strip.left - 0.5), reason: 'step $i');
      expect(r.right, lessThanOrEqualTo(strip.right + 0.5), reason: 'step $i');
      if (last.position.pixels != offset) moved++;
      offset = last.position.pixels;
    }

    for (var i = 4; i < 20; i++) {
      await tester.tap(_key('solve-next'));
      await _run(tester, 8000);
      check(i);
    }
    expect(moved, lessThanOrEqualTo(5));
    for (var i = 18; i >= 0; i--) {
      await tester.tap(_key('solve-prev'));
      await _run(tester, 8000);
      check(i);
    }
    expect(tester.takeException(), isNull);
  });

  /// Fastest movement of the view (rad/s) while [ms] pass.
  Future<double> fastest(WidgetTester t, int ms) async {
    var top = 0.0;
    var last = [..._view(t).camera!.viewMatrix];
    for (var i = 0; i < ms ~/ 50; i++) {
      await t.pump(const Duration(milliseconds: 50));
      final m = [..._view(t).camera!.viewMatrix];
      var trace = 0.0;
      for (var k = 0; k < 9; k++) {
        trace += m[k] * last[k];
      }
      top = math.max(
          top, math.acos(((trace - 1) / 2).clamp(-1.0, 1.0)) / 0.05);
      last = m;
    }
    return top;
  }

  testWidgets('the view follows the chosen speed, also half way',
      (tester) async {
    await _open(tester);
    // Normal -> Fast -> Slow.
    await tester.tap(_key('solve-speed'));
    await tester.tap(_key('solve-speed'));
    await tester.pump();
    expect(find.text('Slow'), findsOneWidget);
    await tester.tap(_key('solve-play'));
    final slow = await fastest(tester, 40000);
    expect(slow, inInclusiveRange(0.3, 0.55));

    // Into a swing at Normal, then switch to Slow in the middle of it.
    await tester.tap(_key('solve-reset'));
    await tester.tap(_key('solve-speed'));
    await _run(tester, 12000);
    await tester.tap(_key('solve-next'));
    await _run(tester, 1500 + 400);
    final normal = await fastest(tester, 500);
    expect(normal, inInclusiveRange(0.55, 1.0));
    await tester.tap(_key('solve-speed'));
    await tester.tap(_key('solve-speed'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(await fastest(tester, 8000), lessThan(0.55));
  });
}
