import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/editor/piece_editor_screen.dart';
import 'package:megamorphic_cube_solver/engine/assignment.dart';
import 'package:megamorphic_cube_solver/engine/colour_scheme.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/scramble.dart';
import 'package:megamorphic_cube_solver/ui/puzzle_palette.dart';

Future<PieceEditorScreenState> pumpEditor(
    WidgetTester tester, List<int> stickers, List<MorphixState> solved,
    {bool fromScan = false}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.6;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: ElevatedButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => PieceEditorScreen(
                initialModelStickers: stickers,
                fromScan: fromScan,
                onSolve: solved.add,
              ),
            )),
            child: const Text('open editor'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open editor'));
  await tester.pumpAndSettle();
  return tester.state<PieceEditorScreenState>(find.byType(PieceEditorScreen));
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

bool sameStickers(MorphixState a, List<int> b) {
  final s = a.stickers;
  for (var i = 0; i < s.length; i++) {
    if (s[i] != b[i]) return false;
  }
  return true;
}

void main() {
  tearDown(() => currentScheme.value = ColourScheme.standard);

  testWidgets('valid scanned scramble solves straight away', (tester) async {
    final solved = <MorphixState>[];
    final sample = sampleScrambleState().stickers;
    await pumpEditor(tester, sample, solved);
    expect(find.textContaining('Tap each piece that looks different'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('solve')));
    await settle(tester);
    expect(solved, hasLength(1));
    expect(sameStickers(solved.single, sample), true);
  });

  testWidgets('select a slot, apply an option, invalid shows issues, undo fixes',
      (tester) async {
    final solved = <MorphixState>[];
    final st = await pumpEditor(tester, MorphixState.solvedStickers, solved);
    const slot = Vec3(1, -1, -1);
    st.selectSlot(slot);
    await settle(tester);
    expect(find.byKey(const ValueKey('selected-title')), findsOneWidget);
    expect(find.textContaining('Bottom-Back-Right tip/face centre'), findsOneWidget);

    // Pick the option showing the (1,1,1) tip: creates a duplicate.
    final dup = PuzzleAssignment.candidatesFor(slot)
        .firstWhere((o) => o.pieceId == MorphixState.homes.indexOf(const Vec3(1, 1, 1)));
    await tester.ensureVisible(find.byKey(ValueKey('option-${dup.index}')));
    await tester.tap(find.byKey(ValueKey('option-${dup.index}')));
    await settle(tester);
    expect(st.assignment.optionAt(slot), dup);
    expect(find.text('Not a real puzzle yet: look at 2 pieces'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('solve')));
    await settle(tester);
    expect(solved, isEmpty);
    expect(find.byKey(const ValueKey('issue-list')), findsOneWidget);
    expect(find.textContaining('exists only once'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('undo')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('solve')));
    await settle(tester);
    expect(solved, hasLength(1));
    expect(solved.single.isVisuallySolved, true);
  });

  testWidgets('unknown triangles are flagged and Next visits them', (tester) async {
    final solved = <MorphixState>[];
    final stickers = List.of(sampleScrambleState().stickers);
    // Blank out the whole Up side.
    for (var i = 0; i < 36; i++) {
      stickers[i] = -1;
    }
    final st = await pumpEditor(tester, stickers, solved);
    final n = st.attentionSlots.length;
    expect(n, greaterThan(0));
    final u = st.unscannedSlots.length;
    expect(u, greaterThan(0));
    expect(
        find.text(
            u == 1 ? '1 piece was not scanned' : '$u pieces were not scanned'),
        findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('next-issue')));
    await settle(tester);
    expect(st.selectedSlot, st.attentionSlots.first);
    expect(find.byKey(const ValueKey('selected-title')), findsOneWidget);
    // Confirming a guess removes it from the list.
    final first = st.selectedSlot!;
    if (st.assignment.confidenceAt(first) < PuzzleAssignment.checkThreshold) {
      await tester.tap(find.byKey(const ValueKey('confirm')));
      await settle(tester);
      expect(st.attentionSlots, isNot(contains(first)));
    }
  });

  testWidgets('menu: load sample scramble and reset to solved', (tester) async {
    final solved = <MorphixState>[];
    final st = await pumpEditor(tester, MorphixState.solvedStickers, solved);
    await tester.tap(find.byKey(const ValueKey('editor-menu')));
    await settle(tester);
    await tester.tap(find.text('Fill in an example'));
    await settle(tester);
    expect(sameStickers(st.assignment.toMorphixState(), sampleScrambleState().stickers), true);
    await tester.tap(find.byKey(const ValueKey('editor-menu')));
    await settle(tester);
    await tester.tap(find.text('Reset to solved'));
    await settle(tester);
    expect(st.assignment.toMorphixState().isVisuallySolved, true);
  });

  testWidgets('layout chip opens the picker and sets the scheme', (tester) async {
    await pumpEditor(tester, MorphixState.solvedStickers, []);
    expect(find.descendant(of: find.byKey(const ValueKey('layout-chip')), matching: find.text('Layout A')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('layout-chip')));
    await settle(tester);
    expect(find.text('Which matches your puzzle?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('layout-B')));
    await settle(tester);
    expect(currentScheme.value, ColourScheme.mirrored);
    expect(find.descendant(of: find.byKey(const ValueKey('layout-chip')), matching: find.text('Layout B')), findsOneWidget);
  });

  testWidgets('switching layout asks first once pieces were set',
      (tester) async {
    final st = await pumpEditor(tester, MorphixState.solvedStickers, []);
    final slot = MorphixState.homes.firstWhere((h) => h.nonZero == 2);
    st.selectSlot(slot);
    await settle(tester);
    st.flipSelected();
    await settle(tester);
    Future<void> pickB() async {
      await tester.tap(find.byKey(const ValueKey('layout-chip')));
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('layout-B')));
      await settle(tester);
    }

    await pickB();
    expect(find.text('Switch to Layout B?'), findsOneWidget);
    await tester.tap(find.text('Keep Layout A'));
    await settle(tester);
    expect(currentScheme.value, ColourScheme.standard);
    await pickB();
    await tester.tap(find.byKey(const ValueKey('editor-layout-switch')));
    await settle(tester);
    expect(currentScheme.value, ColourScheme.mirrored);
  });

  testWidgets('marking guessed pieces as checked can be undone',
      (tester) async {
    final stickers = List.of(sampleScrambleState().stickers);
    for (var i = 0; i < 36; i++) {
      stickers[i] = -1;
    }
    final st = await pumpEditor(tester, stickers, [], fromScan: true);
    final before = st.unscannedSlots;
    expect(before, isNotEmpty);
    await tester.tap(find.byKey(const ValueKey('check-all')));
    await settle(tester);
    final sure = find.byKey(const ValueKey('check-all-confirm'));
    if (sure.evaluate().isNotEmpty) await tester.tap(sure);
    await settle(tester);
    expect(st.unscannedSlots, isEmpty);
    await tester.tap(find.byKey(const ValueKey('undo')));
    await settle(tester);
    expect(st.unscannedSlots, before);
  });

  testWidgets('sideways, the model keeps the full height', (tester) async {
    await pumpEditor(tester, MorphixState.solvedStickers, []);
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1;
    await settle(tester);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byKey(const ValueKey('editor-view'))).height,
        greaterThan(300));
  });

  testWidgets('Flip button flips edge wedges; one flip is an issue, two solve',
      (tester) async {
    final solved = <MorphixState>[];
    final st = await pumpEditor(tester, MorphixState.solvedStickers, solved);
    expect(find.byKey(const ValueKey('edge-hint')), findsOneWidget);
    const e1 = Vec3(1, 1, 0), e2 = Vec3(-1, 0, 1);
    st.selectSlot(e1);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('flip-edge')));
    await settle(tester);
    expect(st.assignment.optionAt(e1).edgeFlip, 1);
    expect(find.text('Not a real puzzle yet: look at 1 piece'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('solve')));
    await settle(tester);
    expect(solved, isEmpty);
    expect(find.textContaining('wedge'), findsWidgets);

    st.selectSlot(e2);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('flip-edge')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('solve')));
    await settle(tester);
    expect(solved, hasLength(1));
    final s = solved.single;
    expect(edgeFlipCount(s), 2);
    for (final p in [e1, e2]) {
      final piece = s.pieceAt(p)!;
      expect(edgeFlipOf(MorphixState.homes.indexOf(p), piece.id, piece.rot), 1);
    }
  });

  testWidgets('Back asks before discarding a scan', (tester) async {
    await pumpEditor(tester, sampleScrambleState().stickers, [],
        fromScan: true);
    await tester.pageBack();
    await settle(tester);
    expect(find.byKey(const ValueKey('discard-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('discard-keep')));
    await settle(tester);
    expect(find.byType(PieceEditorScreen), findsOneWidget);

    await tester.pageBack();
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('discard-confirm')));
    await settle(tester);
    expect(find.byType(PieceEditorScreen), findsNothing);
    expect(find.text('open editor'), findsOneWidget);
  });

  testWidgets('Back asks after an edit', (tester) async {
    final st = await pumpEditor(tester, MorphixState.solvedStickers, []);
    const slot = Vec3(1, -1, -1);
    st.selectSlot(slot);
    await settle(tester);
    final current = st.assignment.optionAt(slot);
    final other = PuzzleAssignment.candidatesFor(slot)
        .firstWhere((o) => o.index != current.index);
    await tester.ensureVisible(find.byKey(ValueKey('option-${other.index}')));
    await tester.tap(find.byKey(ValueKey('option-${other.index}')));
    await settle(tester);
    await tester.pageBack();
    await settle(tester);
    expect(find.byKey(const ValueKey('discard-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('discard-keep')));
    await settle(tester);
    expect(find.byType(PieceEditorScreen), findsOneWidget);
  });

  testWidgets('Back leaves at once when nothing would be lost',
      (tester) async {
    await pumpEditor(tester, MorphixState.solvedStickers, []);
    await tester.pageBack();
    await settle(tester);
    expect(find.byKey(const ValueKey('discard-dialog')), findsNothing);
    expect(find.byType(PieceEditorScreen), findsNothing);
  });

  testWidgets('never-scanned pieces block Solve until checked one by one',
      (tester) async {
    final solved = <MorphixState>[];
    final stickers = List.of(sampleScrambleState().stickers);
    const slot = Vec3(1, 1, 1);
    for (final i
        in AssignmentSlots.stickerIndices[AssignmentSlots.indexOf(slot)]) {
      stickers[i] = -1;
    }
    final st = await pumpEditor(tester, stickers, solved);
    expect(st.unscannedSlots, {slot});
    expect(find.text('1 piece was not scanned'), findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('solve')))
            .onPressed,
        isNull);

    st.selectSlot(slot);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('confirm')));
    await settle(tester);
    expect(st.unscannedSlots, isEmpty);
    expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('solve')))
            .onPressed,
        isNotNull);
  });

  testWidgets('"I checked them all" clears every never-scanned piece',
      (tester) async {
    final solved = <MorphixState>[];
    final st = await pumpEditor(
        tester, List.filled(MorphixState.solvedStickers.length, -1), solved);
    expect(st.unscannedSlots, hasLength(26));
    expect(find.text('26 pieces were not scanned'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('check-all')));
    await settle(tester);
    // >6 unscanned pieces asks for confirmation first.
    expect(find.byKey(const ValueKey('check-all-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('check-all-confirm')));
    await settle(tester);
    expect(st.unscannedSlots, isEmpty);
    expect(find.byKey(const ValueKey('check-all')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('solve')));
    await settle(tester);
    expect(solved, hasLength(1));
  });

  testWidgets('impossible puzzle switches main button to Show problems and returns to Solve when valid',
      (tester) async {
    final solved = <MorphixState>[];
    final st = await pumpEditor(tester, MorphixState.solvedStickers, solved);
    final btn = find.byKey(const ValueKey('solve'));
    expect(find.descendant(of: btn, matching: find.text('Solve')), findsOneWidget);

    const e1 = Vec3(1, 1, 0);
    st.selectSlot(e1);
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('flip-edge')));
    await settle(tester);

    // Invalid (red): button must say "Show problems", not bright "Solve".
    expect(find.descendant(of: btn, matching: find.text('Show problems')), findsOneWidget);
    expect(find.descendant(of: btn, matching: find.text('Solve')), findsNothing);
    final scheme =
        Theme.of(tester.element(find.byType(PieceEditorScreen))).colorScheme;
    final filled = tester.widget<FilledButton>(btn);
    expect(
      filled.style?.backgroundColor?.resolve({}),
      scheme.errorContainer,
    );

    st.selectSlot(null);
    await settle(tester);
    await tester.tap(btn);
    await settle(tester);
    expect(solved, isEmpty);
    expect(find.byKey(const ValueKey('issue-list')), findsOneWidget);
    expect(st.selectedSlot, st.report.slots.first);

    // Undo restores validity and returns the button to "Solve".
    await tester.tap(find.byKey(const ValueKey('undo')));
    await settle(tester);
    expect(find.descendant(of: btn, matching: find.text('Solve')), findsOneWidget);
    expect(find.descendant(of: btn, matching: find.text('Show problems')), findsNothing);
  });

  testWidgets('hold legend matches diamondName order in Layout B and tip options are numbered',
      (tester) async {
    currentScheme.value = ColourScheme.mirrored;
    final st = await pumpEditor(tester, MorphixState.solvedStickers, []);
    await tester.tap(find.byKey(const ValueKey('side-legend')));
    await settle(tester);
    expect(find.text('Right: Blue/Green'), findsOneWidget);
    expect(find.text('Right: Green/Blue'), findsNothing);

    // Select a tip slot and verify identical rotations are numbered "1 of 3" etc.
    st.selectSlot(const Vec3(1, 1, 1));
    await settle(tester);
    final semantics = tester.widgetList<Semantics>(find.byType(Semantics))
        .map((s) => s.properties.label ?? '')
        .where((l) => l.contains(' of 3)'))
        .toList();
    expect(semantics, contains(contains('(1 of 3)')));
    expect(semantics, contains(contains('(2 of 3)')));
    expect(semantics, contains(contains('(3 of 3)')));
  });

  testWidgets('discard dialog makes Keep checking filled and Discard text button; wedge hint hidden on unscanned',
      (tester) async {
    final stickers = List.of(sampleScrambleState().stickers);
    for (var i = 0; i < 36; i++) {
      stickers[i] = -1;
    }
    await pumpEditor(tester, stickers, [], fromScan: true);
    expect(find.byKey(const ValueKey('edge-hint')), findsNothing);

    await tester.pageBack();
    await settle(tester);
    expect(find.widgetWithText(FilledButton, 'Keep checking'), findsOneWidget);
    expect(find.widgetWithText(TextButton, 'Discard'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('discard-keep')));
    await settle(tester);
  });

  testWidgets('"I checked them all" asks confirmation only when >6 unscanned pieces',
      (tester) async {
    // 26 unscanned -> cancel keeps them unscanned.
    final stMany = await pumpEditor(
        tester, List.filled(MorphixState.solvedStickers.length, -1), []);
    await tester.tap(find.byKey(const ValueKey('check-all')));
    await settle(tester);
    expect(find.byKey(const ValueKey('check-all-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('check-all-cancel')));
    await settle(tester);
    expect(stMany.unscannedSlots, hasLength(26));
  });

  testWidgets('"I checked them all" does not ask for a few unscanned pieces',
      (tester) async {
    final stickers = List.of(sampleScrambleState().stickers);
    for (var s = 0; s < 6; s++) {
      for (final i in AssignmentSlots.stickerIndices[s]) {
        stickers[i] = -1;
      }
    }
    final st = await pumpEditor(tester, stickers, []);
    expect(st.unscannedSlots, hasLength(6));
    await tester.tap(find.byKey(const ValueKey('check-all')));
    await settle(tester);
    expect(find.byKey(const ValueKey('check-all-dialog')), findsNothing);
    expect(st.unscannedSlots, isEmpty);
  });

  testWidgets('unsure pieces stay please-check but do not block Solve',
      (tester) async {
    final solved = <MorphixState>[];
    final stickers = List.of(sampleScrambleState().stickers);
    // The scanner saw one triangle of this piece only: a guess, not a blank.
    const slot = Vec3(1, 1, 1);
    final idx = AssignmentSlots.stickerIndices[AssignmentSlots.indexOf(slot)];
    for (var k = 1; k < idx.length; k++) {
      stickers[idx[k]] = -1;
    }
    final st = await pumpEditor(tester, stickers, solved);
    expect(st.unscannedSlots, isEmpty);
    expect(st.unsureSlots, contains(slot));
    expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('solve')))
            .onPressed,
        isNotNull);
    // Amber "please check", not the red error style.
    final scheme =
        Theme.of(tester.element(find.byType(PieceEditorScreen))).colorScheme;
    final bar =
        tester.widget<Container>(find.byKey(const ValueKey('status-bar')));
    expect(bar.color, isNot(scheme.errorContainer));
  });

  testWidgets('red status only when the puzzle cannot exist',
      (tester) async {
    final st = await pumpEditor(tester, MorphixState.solvedStickers, []);
    const slot = Vec3(1, -1, -1);
    st.selectSlot(slot);
    await settle(tester);
    final dup = PuzzleAssignment.candidatesFor(slot).firstWhere(
        (o) => o.pieceId == MorphixState.homes.indexOf(const Vec3(1, 1, 1)));
    await tester.ensureVisible(find.byKey(ValueKey('option-${dup.index}')));
    await tester.tap(find.byKey(ValueKey('option-${dup.index}')));
    await settle(tester);
    final scheme =
        Theme.of(tester.element(find.byType(PieceEditorScreen))).colorScheme;
    final bar =
        tester.widget<Container>(find.byKey(const ValueKey('status-bar')));
    expect(bar.color, scheme.errorContainer);
  });
}
