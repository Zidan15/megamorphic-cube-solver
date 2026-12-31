import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/scramble.dart';
import 'package:megamorphic_cube_solver/engine/validation.dart';
import 'package:megamorphic_cube_solver/scanner/color_classifier.dart';
import 'package:megamorphic_cube_solver/scanner/sticker_editor.dart';

class _Harness {
  List<int>? lastChange;
  MorphixState? ready;
  List<int>? validated;
}

Future<_Harness> _pump(WidgetTester tester,
    {StickerValidator? validator, List<int>? initial}) async {
  final h = _Harness();
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.5;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
    home: Scaffold(
      body: StickerEditor(
        initialStickers: initial,
        onChanged: (s) => h.lastChange = s,
        onStateReady: (s) => h.ready = s,
        validator: validator ??
            (s) {
              h.validated = s;
              return ValidationResult(MorphixState.solved(), const []);
            },
      ),
    ),
  ));
  return h;
}

Offset _triangle(WidgetTester tester, Side side, int cell, int tri) {
  final net = find.byKey(StickerEditor.netKey);
  final box = tester.getRect(net);
  return box.topLeft +
      NetLayout(box.size).triangleCentroid(side, cell, tri);
}

void main() {
  testWidgets('load sample scramble, then paint a triangle', (tester) async {
    final h = await _pump(tester);

    await tester.tap(find.text('Load an example'));
    await tester.pump();
    final sample = sampleScrambleState().stickers;
    expect(h.lastChange, sample);

    // Pick a triangle whose colour is not Green, select Green and tap it.
    final i = sample.indexWhere((c) => c != kGreen);
    final side = StickerIndex.sideOf(i);
    final cell = StickerIndex.cellOf(i), tri = StickerIndex.triOf(i);
    await tester.tap(find.byKey(StickerEditor.paletteKey(kGreen)));
    await tester.pump();
    await tester.tapAt(_triangle(tester, side, cell, tri));
    await tester.pump();

    final expected = List.of(sample)..[i] = kGreen;
    expect(h.lastChange, expected);

    // Undo restores the sample.
    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(h.lastChange, sample);
  });

  testWidgets('long-press paints a whole cell', (tester) async {
    final h = await _pump(tester);
    await tester.tap(find.byKey(StickerEditor.paletteKey(kBlue)));
    await tester.pump();
    await tester.longPressAt(_triangle(tester, Side.U, 0, 0));
    await tester.pump();
    for (var t = 0; t < 4; t++) {
      expect(h.lastChange![StickerIndex.of(Side.U, 0, t)], kBlue);
    }
  });

  testWidgets('validate shows issues, or reports the state', (tester) async {
    var fail = true;
    final h = await _pump(tester, validator: (s) {
      if (fail) {
        return const ValidationResult(null, [
          StickerIssue(Side.R, 4, 'Centre piece colours do not exist'),
          StickerIssue(Side.B, null, 'Too many red triangles'),
        ]);
      }
      return ValidationResult(MorphixState.solved(), const []);
    });

    final validate = find.text('Check and solve');
    await tester.ensureVisible(validate);
    await tester.tap(validate);
    await tester.pumpAndSettle();
    expect(find.text('Centre piece colours do not exist'), findsOneWidget);
    expect(find.text('Right · square 5'), findsOneWidget);
    expect(find.text('Too many red triangles'), findsOneWidget);
    expect(h.ready, isNull);

    fail = false;
    await tester.ensureVisible(validate);
    await tester.tap(validate);
    await tester.pumpAndSettle();
    expect(h.ready, isNotNull);
  });

  testWidgets('unknown triangles block validation', (tester) async {
    final initial = List.of(MorphixState.solvedStickers)
      ..[StickerIndex.of(Side.D, 8, 2)] = kUnknownColor;
    final h = await _pump(tester, initial: initial);
    final validate = find.text('Check and solve');
    await tester.ensureVisible(validate);
    await tester.tap(validate);
    await tester.pumpAndSettle();
    expect(h.validated, isNull);
    expect(find.textContaining('1 triangles are not set'), findsOneWidget);
  });

  testWidgets('validator exceptions are shown, not thrown', (tester) async {
    await _pump(tester, validator: (_) => throw UnimplementedError());
    final validate = find.text('Check and solve');
    await tester.ensureVisible(validate);
    await tester.tap(validate);
    await tester.pumpAndSettle();
    expect(find.textContaining('The check stopped with an error'), findsOneWidget);
  });

  test('net hit-test round-trips every triangle centroid', () {
    final layout = NetLayout(const Size(400, 300));
    for (final s in Side.values) {
      for (var c = 0; c < 9; c++) {
        for (var t = 0; t < 4; t++) {
          final h = layout.hitTest(layout.triangleCentroid(s, c, t))!;
          expect((h.side, h.cell, h.tri), (s, c, t));
        }
      }
    }
  });
}
