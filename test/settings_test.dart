import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/colour_scheme.dart';
import 'package:megamorphic_cube_solver/engine/scramble.dart';
import 'package:megamorphic_cube_solver/engine/solver.dart';
import 'package:megamorphic_cube_solver/main.dart';
import 'package:megamorphic_cube_solver/scanner/scan_onboarding.dart';
import 'package:megamorphic_cube_solver/scanner/scan_screen.dart';
import 'package:megamorphic_cube_solver/ui/puzzle_palette.dart';
import 'package:megamorphic_cube_solver/ui/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  tearDown(() {
    currentScheme.value = ColourScheme.standard;
    colourLetters.value = false;
    layoutChosen = false;
    ScanOnboarding.seen = false;
  });

  test('tables built in slices solve the same', () async {
    await MorphixSolver.warmUpInSlices();
    expect(MorphixSolver.isWarm, isTrue);
    final start = sampleScrambleState();
    expect(start.applyAll(MorphixSolver.solve(start).moves).isPhysicallySolved,
        isTrue);
  });

  test('choices survive a restart', () async {
    SharedPreferences.setMockInitialValues({});
    await loadSettings();
    expect(layoutChosen, isFalse);
    setLayout(ColourScheme.mirrored);
    setColourLetters(true);
    currentScheme.value = ColourScheme.standard;
    colourLetters.value = layoutChosen = false;
    await loadSettings();
    expect(currentScheme.value, ColourScheme.mirrored);
    expect(colourLetters.value, isTrue);
    expect(layoutChosen, isTrue);
  });

  test('the scan explainer is shown once, also after a restart', () async {
    SharedPreferences.setMockInitialValues({});
    await loadSettings();
    expect(ScanOnboarding.seen, isFalse);
    setScanIntroSeen();
    ScanOnboarding.seen = false;
    await loadSettings();
    expect(ScanOnboarding.seen, isTrue);
  });

  testWidgets('setting pieces by hand before any photo opens a clean editor',
      (tester) async {
    SharedPreferences.setMockInitialValues(
        {'layout': 'A', 'scanIntroSeen': true});
    await loadSettings();
    await tester.pumpWidget(const MegamorphicApp());
    await tester.tap(find.text('Scan my puzzle'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.byKey(ScanScreen.menuKey));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.byKey(ScanScreen.skipToManualKey));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.textContaining('Check 26'), findsNothing);
    expect(find.text('Check pieces'), findsNothing);
    // Nothing was scanned, so going back doesn't ask about throwing it away.
    await tester.tap(find.byType(BackButton));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Scan my puzzle'), findsOneWidget);
  });

  test('a broken saved layout is asked again', () async {
    SharedPreferences.setMockInitialValues({'layout': 'Z'});
    await loadSettings();
    expect(layoutChosen, isFalse);
  });

  testWidgets('settings open from the first screen and switch the letters',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await loadSettings();
    await tester.pumpWidget(const MegamorphicApp());
    await tester.tap(find.byKey(const ValueKey('open-settings')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('setting-letters')));
    await tester.pumpAndSettle();
    expect(colourLetters.value, isTrue);
    await tester.tap(find.byKey(const ValueKey('setting-layout')));
    await tester.pumpAndSettle();
    // Layout A is already the default underneath, the row must still change.
    await tester.tap(find.byKey(const ValueKey('layout-A')));
    await tester.pumpAndSettle();
    expect(find.text('Layout A. Tap to change it.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('setting-layout')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('layout-B')));
    await tester.pumpAndSettle();
    expect(find.text('Layout B. Tap to change it.'), findsOneWidget);
  });
}
