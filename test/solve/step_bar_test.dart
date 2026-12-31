import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/solve/solve_screen.dart';
import 'package:megamorphic_cube_solver/solve/step_bar.dart';

final _moves =
    Move.parseSequence("R U' F2 L D' B R2 U L' F D2 B' R U2 L F' D R' B2 U'");

const _chip = ValueKey('solve-chip-2');

Future<void> _open(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
      home: SolveScreen(start: MorphixState.solved(), moves: _moves)));
  await tester.pump(const Duration(seconds: 1));
}

int _step(WidgetTester tester) =>
    tester.widget<StepBar>(find.byType(StepBar)).step;

void main() {
  testWidgets('tapping the bar goes to that step', (tester) async {
    await _open(tester);
    final r = tester.getRect(find.byType(StepBar));
    await tester.tapAt(Offset(r.left + r.width * 0.5, r.center.dy));
    await tester.pump(const Duration(seconds: 1));
    expect(_step(tester), 10);
    await tester.tapAt(Offset(r.left + 1, r.center.dy));
    await tester.pump(const Duration(seconds: 1));
    expect(_step(tester), 0);
  });

  testWidgets('dragging along the bar follows the finger', (tester) async {
    await _open(tester);
    final r = tester.getRect(find.byType(StepBar));
    final g = await tester.startGesture(Offset(r.left + 2, r.center.dy));
    for (var i = 1; i <= 10; i++) {
      await g.moveTo(Offset(r.left + r.width * 0.075 * i, r.center.dy));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await g.up();
    await tester.pump(const Duration(seconds: 1));
    expect(_step(tester), 15);
  });

  testWidgets('a mouse can scroll the steps', (tester) async {
    await _open(tester);
    final strip = tester
        .state<ScrollableState>(find
            .ancestor(of: find.byKey(_chip), matching: find.byType(Scrollable))
            .first)
        .position;
    expect(strip.pixels, 0);
    final at = tester.getCenter(find.byKey(_chip));
    final mouse = TestPointer(1, PointerDeviceKind.mouse)..hover(at);
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 120)));
    await tester.pump();
    expect(strip.pixels, 120);
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -500)));
    await tester.pump();
    expect(strip.pixels, 0);
    await tester.dragFrom(at, const Offset(-150, 0),
        kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(seconds: 1));
    expect(strip.pixels, greaterThan(80));
    expect(_step(tester), 0);
  });
}
