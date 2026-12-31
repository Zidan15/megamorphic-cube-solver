import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/editor/piece_icon.dart';
import 'package:megamorphic_cube_solver/engine/colour_scheme.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/solve/solve_screen.dart';
import 'package:megamorphic_cube_solver/ui/diamond_painter.dart';
import 'package:megamorphic_cube_solver/ui/puzzle_palette.dart';
import 'package:megamorphic_cube_solver/ui/settings.dart';

void main() {
  tearDown(() {
    currentScheme.value = ColourScheme.standard;
    colourLetters.value = false;
  });

  test('piece icons redraw when letters or the layout change', () {
    var redraws = 0;
    final painter = PieceIconPainter(0, Mat3.identity, null)
      ..addListener(() => redraws++);
    colourLetters.value = true;
    expect(redraws, 1);
    currentScheme.value = ColourScheme.mirrored;
    expect(redraws, 2);
    expect(painter.pieceId, 0);
  });

  test('diamonds redraw when letters are switched on', () {
    var redraws = 0;
    DiamondPainter(Colors.red, Colors.blue).addListener(() => redraws++);
    colourLetters.value = true;
    expect(redraws, 1);
  });

  testWidgets('the Solved banner shows when the puzzle changes to a solved one',
      (tester) async {
    final start = MorphixState.solved().apply(Move.parse('R'));
    await tester.pumpWidget(MaterialApp(
        home: SolveScreen(start: start, moves: [Move.parse("R'")])));
    await tester.pump();
    await tester.pumpWidget(MaterialApp(
        home: SolveScreen(start: MorphixState.solved(), moves: const [])));
    await tester.pump();
    final banner = tester.widget<ScaleTransition>(find.ancestor(
        of: find.text('Solved!'), matching: find.byType(ScaleTransition)));
    expect(banner.scale.value, 1);
  });
}
