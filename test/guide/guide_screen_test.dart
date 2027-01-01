import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/editor/piece_editor_screen.dart';
import 'package:megamorphic_cube_solver/engine/colour_scheme.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/guide/guide_screen.dart';
import 'package:megamorphic_cube_solver/guide/guide_text.dart';
import 'package:megamorphic_cube_solver/guide/guide_turns.dart';
import 'package:megamorphic_cube_solver/main.dart';
import 'package:megamorphic_cube_solver/scanner/scan_screen.dart';
import 'package:megamorphic_cube_solver/solve/solve_screen.dart';
import 'package:megamorphic_cube_solver/ui/puzzle_palette.dart';
import 'package:megamorphic_cube_solver/ui/settings.dart';
import 'package:megamorphic_cube_solver/visualizer/morphix_painter.dart';
import 'package:shared_preferences/shared_preferences.dart';

const GuidePlace _start = (part: '', picture: 0, turn: 0, scroll: 0);

Finder _key(String k) => find.byKey(ValueKey(k));

MorphixView _view(WidgetTester t) =>
    t.widget<MorphixView>(find.byType(MorphixView));

/// The words next to the puzzle.
String _caption(WidgetTester t) =>
    t.widget<Text>(_key('guide-caption')).textSpan!.toPlainText();

Future<void> _run(WidgetTester t, int ms) async {
  for (var i = 0; i < ms ~/ 50; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _tap(WidgetTester t, Finder what, {int wait = 600}) async {
  await t.ensureVisible(what);
  await t.pump();
  await t.tap(what);
  await _run(t, wait);
}

void _screen(WidgetTester t, Size size, [double text = 1]) {
  t.view.physicalSize = size * 2;
  t.view.devicePixelRatio = 2;
  t.platformDispatcher.textScaleFactorTestValue = text;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<void> _open(WidgetTester t, String? part,
    {Size size = const Size(360, 740)}) async {
  _screen(t, size);
  await t.pumpWidget(MaterialApp(
    key: UniqueKey(),
    theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
    home: Builder(
      builder: (context) => TextButton(
        onPressed: () => openGuide(context, part: part),
        child: const Text('open'),
      ),
    ),
  ));
  await t.tap(find.text('open'));
  await _run(t, 600);
}

/// The first row of turns in a part.
GuideScene _scene(String part) => GuideScene(loadedGuide!
    .firstWhere((p) => p.id == part)
    .blocks
    .whereType<GuideRow>()
    .first
    .picture!);

bool _same(MorphixState a, MorphixState b) =>
    a.stickers.join() == b.stickers.join();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadGuide);
  tearDown(() {
    currentScheme.value = ColourScheme.standard;
    colourLetters.value = layoutChosen = false;
    guidePlace = _start;
  });

  testWidgets('every part fits on every screen, also with big letters',
      (tester) async {
    for (final (size, text) in const [
      (Size(320, 568), 1.0),
      (Size(360, 740), 1.0),
      (Size(360, 740), 2.0),
      (Size(740, 360), 1.3),
      (Size(1280, 800), 1.0),
    ]) {
      guidePlace = _start;
      await _open(tester, null, size: size);
      _screen(tester, size, text);
      await _run(tester, 200);
      final guide = loadedGuide!;
      for (final (i, part) in guide.indexed) {
        expect(find.text('${i + 1} of ${guide.length}'), findsOneWidget);
        expect(find.text(part.title), findsOneWidget);
        // Play buttons only where there is something to play.
        expect(
            _key('guide-play'),
            part.blocks.any((b) => b is GuideRow)
                ? findsOneWidget
                : findsNothing);
        if (i + 1 < guide.length) {
          expect(_key('guide-onward').hitTestable(), findsOneWidget,
              reason: 'the way on is in sight, $size, ${part.id}');
          await _tap(tester, _key('guide-onward'), wait: 50);
        }
      }
      expect(_key('guide-onward'), findsNothing);
      await _tap(tester, _key('guide-previous'));
      expect(find.text(guide[guide.length - 2].title), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '$size, text $text');
    }
  });

  testWidgets('the puzzle gets smaller if all words fit in sight then',
      (tester) async {
    await _open(tester, 'start', size: const Size(412, 740));
    double puzzle() => tester.getSize(find.byType(MorphixView)).height;
    double hidden() => tester
        .widget<SingleChildScrollView>(find.byType(SingleChildScrollView))
        .controller!
        .position
        .maxScrollExtent;
    final small = puzzle();
    expect(hidden(), 0);
    await _tap(tester, _key('guide-onward'));
    expect(hidden(), greaterThan(0), reason: 'far too many words');
    expect(puzzle(), greaterThan(small));
  });

  testWidgets('play shows the turns of a row, one after another',
      (tester) async {
    await _open(tester, 'middle-wedges');
    final scene = _scene('middle-wedges');
    // The picture that belongs to this part's first row.
    expect(_same(_view(tester).state, scene.states.first), isTrue);
    expect(_view(tester).activeMove!.notation, scene.steps.first.turn.notation);
    expect(_caption(tester), 'Top: front goes left\nU, turn 1 of 8');
    await tester.tap(_key('guide-play'));
    await _run(tester, 500);
    expect(_view(tester).progress, inExclusiveRange(0.1, 0.9));
    expect(find.byTooltip('Pause'), findsWidgets);
    await _run(tester, 1900 * 8);
    expect(_same(_view(tester).state, scene.states.last), isTrue);
    expect(_view(tester).progress, 0);
    expect(_caption(tester), 'Done\nPress play to see it again');
    expect(tester.widget<IconButton>(_key('guide-next')).onPressed, isNull);
    // Once more from the start.
    await tester.tap(_key('guide-play'));
    await tester.pump();
    expect(_same(_view(tester).state, scene.states.first), isTrue);
    await tester.tap(_key('guide-play'));
    await _run(tester, 3000);
    expect(_same(_view(tester).state, scene.states.first), isTrue);
  });

  testWidgets('steps go forward and back, and a turn in the row can be tapped',
      (tester) async {
    await _open(tester, 'middle-wedges');
    final states = _scene('middle-wedges').states;
    expect(tester.widget<IconButton>(_key('guide-prev')).onPressed, isNull);
    await tester.tap(_key('guide-next'));
    await _run(tester, 1200);
    expect(_same(_view(tester).state, states[1]), isTrue);
    // Fast taps lose nothing.
    for (var i = 0; i < 3; i++) {
      await tester.tap(_key('guide-next'));
      await tester.pump(const Duration(milliseconds: 60));
    }
    await _run(tester, 1200);
    expect(_same(_view(tester).state, states[4]), isTrue);
    await tester.tap(_key('guide-prev'));
    await _run(tester, 500);
    expect(_view(tester).activeMove!.notation, "R");
    await _run(tester, 800);
    expect(_same(_view(tester).state, states[3]), isTrue);
    // The last turn of U R U' R' U' F' U F.
    await _tap(
        tester,
        find.descendant(
            of: _key('guide-row-0'), matching: find.text('F')));
    expect(_same(_view(tester).state, states[7]), isTrue);
    expect(_caption(tester), endsWith('F, turn 8 of 8'));
    await tester.tap(_key('guide-reset'));
    await _run(tester, 600);
    expect(_same(_view(tester).state, states[0]), isTrue);
    for (final name in ['Fast', 'Slow', 'Normal']) {
      await tester.tap(_key('guide-speed'));
      await tester.pump();
      expect(find.text(name), findsOneWidget);
    }
  });

  testWidgets('rounds and brackets are counted', (tester) async {
    await _open(tester, 'tips');
    expect(_caption(tester), endsWith("R', round 1 of 2"));
    for (var i = 0; i < 4; i++) {
      await tester.tap(_key('guide-next'));
      await _run(tester, 1100);
    }
    expect(_caption(tester), endsWith("R', round 2 of 2"));
    final last = _scene('tips').states.last;
    for (var i = 0; i < 4; i++) {
      await tester.tap(_key('guide-next'));
      await _run(tester, 1100);
    }
    expect(_same(_view(tester).state, last), isTrue);
    // The last thing in the brackets is done twice: the nearest one is shown.
    await _tap(tester, _key('guide-contents'));
    await _tap(tester, _key('guide-to-diamonds'));
    await _tap(tester, _key('guide-row-2'));
    await tester.tap(_key('guide-play'));
    await _run(tester, 1000);
    expect(_caption(tester), contains('round 1 of 2'));
  });

  testWidgets('pictures and letters in the text are shown on the puzzle',
      (tester) async {
    await _open(tester, 'belongs');
    final pictures = [
      for (final b in loadedGuide!.firstWhere((p) => p.id == 'belongs').blocks)
        ?b.picture,
    ];
    expect(_caption(tester), pictures.first.say.join('\n'));
    for (final p in pictures) {
      await _tap(
          tester,
          find.ancestor(
              of: find.textContaining(_words(p), findRichText: true),
              matching: find.byType(InkWell)));
      expect(_caption(tester), p.say.join('\n'));
      expect(_view(tester).highlightSlots, isNotEmpty);
    }
    await _tap(tester, _key('guide-onward'));
    await _tap(tester, _key("guide-key-R'"));
    expect(_caption(tester), startsWith('Right side: front goes down'));
    await _run(tester, 2500);
    expect(_same(_view(tester).state, MorphixState.solved().apply(Move.parse("R'"))),
        isTrue);
    await _tap(tester, _key('guide-key-M'));
    await _run(tester, 2500);
    expect(
        _same(_view(tester).state, MorphixState.solved().apply(parseTurn('M'))),
        isTrue);
  });

  testWidgets('a link leads to its part and back again', (tester) async {
    await _open(tester, 'places');
    await tester.tap(_key('guide-next'));
    await _run(tester, 1200);
    final link = find.textRange.ofSubstring('Two corners look swapped');
    await tester.ensureVisible(
        find.textContaining('the other two have to swap', findRichText: true));
    await tester.pump();
    double scroll() => tester
        .widget<SingleChildScrollView>(find.byType(SingleChildScrollView))
        .controller!
        .offset;
    final before = scroll();
    expect(before, greaterThan(0));
    await tester.tapOnText(link);
    await _run(tester, 600);
    expect(find.text('Two corners look swapped'), findsOneWidget);
    expect(scroll(), 0);
    // This part links to where we came from: that is the way back.
    final home = find.textRange.ofSubstring('The top corners, in their places');
    await tester.ensureVisible(
        find.textContaining('three corners are left', findRichText: true));
    await tester.pump();
    await tester.tapOnText(home.last);
    await _run(tester, 600);
    expect(scroll(), before);
    expect(_same(_view(tester).state, _scene('places').states[1]), isTrue);
    expect(_key('guide-back'), findsNothing);

    // The phone's own back button does the same, and only then leaves.
    await tester.tapOnText(link);
    await _run(tester, 600);
    expect(find.text('Back to: The top corners, in their places'),
        findsOneWidget);
    await tester.binding.handlePopRoute();
    await _run(tester, 600);
    expect(find.text('The top corners, in their places'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await _run(tester, 600);
    expect(find.byType(GuideScreen), findsNothing);
  });

  testWidgets('the guide opens where it was left, also after a restart',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await loadSettings();
    await _open(tester, null);
    expect(find.text(loadedGuide!.first.title), findsOneWidget);
    await _tap(tester, _key('guide-contents'));
    await _tap(tester, _key('guide-to-diamonds'));
    // The list opens where the reader is.
    await _tap(tester, _key('guide-contents'));
    expect(_key('guide-to-diamonds').hitTestable(), findsOneWidget);
    await _tap(tester, _key('guide-to-diamonds'));
    await _tap(tester, _key('guide-row-1'));
    await tester.tap(_key('guide-play'));
    await tester.tap(_key('guide-next'));
    await _run(tester, 1200);
    final was = _caption(tester), state = _view(tester).state;
    await tester.tap(find.byType(BackButton));
    await _run(tester, 600);
    guidePlace = _start;
    await loadSettings();
    await _open(tester, null);
    expect(find.text('A diamond is turned'), findsOneWidget);
    expect(_caption(tester), was);
    expect(_same(_view(tester).state, state), isTrue);
    // A quick look from another screen goes to its own part and leaves the
    // bookmark alone.
    await _open(tester, 'broken');
    expect(find.text("What turning can't cause"), findsOneWidget);
    await _open(tester, null);
    expect(_caption(tester), was);
  });

  testWidgets('on the mirrored puzzle blue and green change places',
      (tester) async {
    const yellowAndBlue = 'Yellow and blue at the bottom';
    await _open(tester, 'solve');
    expect(_caption(tester), yellowAndBlue);
    currentScheme.value = ColourScheme.mirrored;
    await _open(tester, 'solve');
    expect(_caption(tester), 'Yellow and green at the bottom');
  });

  testWidgets('the first screen leads to the guide', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await loadSettings();
    _screen(tester, const Size(360, 740));
    await tester.pumpWidget(const MegamorphicApp());
    await tester.tap(find.text('How to solve it'));
    await _run(tester, 600);
    // Which colours the puzzle has is asked once, like before a scan.
    await tester.tap(_key('layout-B'));
    await _run(tester, 800);
    expect(find.byType(GuideScreen), findsOneWidget);
    expect(currentScheme.value, ColourScheme.mirrored);
    await tester.tap(find.byType(BackButton));
    await _run(tester, 600);
    await tester.tap(find.text('How to solve it'));
    await _run(tester, 800);
    expect(find.byType(GuideScreen), findsOneWidget);
  });

  testWidgets('both menus lead to the guide and back', (tester) async {
    SharedPreferences.setMockInitialValues(
        {'layout': 'A', 'scanIntroSeen': true});
    await loadSettings();
    _screen(tester, const Size(360, 740));
    await tester.pumpWidget(const MegamorphicApp());
    await tester.tap(find.text('Scan my puzzle'));
    await _run(tester, 1000);
    for (final menu in [find.byKey(ScanScreen.menuKey), _key('editor-menu')]) {
      await tester.tap(menu);
      await _run(tester, 600);
      await tester.tap(find.text('How to solve it'));
      await _run(tester, 800);
      expect(find.byType(GuideScreen), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await _run(tester, 800);
      expect(menu, findsOneWidget);
      if (menu != _key('editor-menu') && find.byType(ScanScreen).evaluate().isNotEmpty) {
        await tester.tap(menu);
        await _run(tester, 600);
        await tester.tap(find.byKey(ScanScreen.skipToManualKey));
        await _run(tester, 1000);
      }
    }
  });

  testWidgets('a puzzle that no turns can lead to gets an explanation',
      (tester) async {
    _screen(tester, const Size(360, 740));
    await tester.pumpWidget(MaterialApp(
      home: PieceEditorScreen(
        initialModelStickers: MorphixState.solvedStickers,
        onSolve: (_) {},
      ),
    ));
    final editor = tester
        .state<PieceEditorScreenState>(find.byType(PieceEditorScreen));
    editor.selectSlot(placeOf('UF'));
    await _run(tester, 600);
    await _tap(tester, _key('flip-edge'));
    await _tap(tester, _key('solve'));
    expect(editor.report.issues.single.parity, isTrue);
    await _tap(tester, _key('issue-guide'), wait: 800);
    expect(find.text("What turning can't cause"), findsOneWidget);
  });

  testWidgets('the letters in a solution can be tried out in the guide',
      (tester) async {
    _screen(tester, const Size(360, 740));
    final moves = Move.parseSequence("R U F2");
    await tester.pumpWidget(MaterialApp(
      home: SolveScreen(
        start: MorphixState.solved()
            .applyAll(moves.reversed.map((m) => m.inverse)),
        moves: moves,
      ),
    ));
    await _tap(tester, _key('solve-start'));
    await _run(tester, 3000);
    await tester.tap(_key('solve-notation'));
    await _run(tester, 600);
    await tester.tap(_key('letters-guide'));
    await _run(tester, 800);
    expect(find.text('Read the turns'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await _run(tester, 800);
    expect(_key('solve-notation'), findsOneWidget);
  });
}

/// The first words of the text a picture belongs to.
String _words(GuidePicture picture) => loadedGuide!
    .expand((p) => p.blocks)
    .whereType<GuideText>()
    .firstWhere((b) => b.picture == picture)
    .spans
    .first
    .text
    .substring(0, 24);
