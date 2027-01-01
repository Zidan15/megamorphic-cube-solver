import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/main.dart';

void main() {
  testWidgets('home screen shows main actions', (tester) async {
    await tester.pumpWidget(const MegamorphicApp());
    await tester.pump();
    expect(find.text('Scan my puzzle'), findsOneWidget);
    expect(find.text('See an example solve'), findsOneWidget);
    expect(find.text('Set up pieces in 3D'), findsOneWidget);
    expect(find.text('How to solve it'), findsOneWidget);
  });

  // Android starts an app before it knows how big the window is.
  testWidgets('home survives a first frame without any size', (tester) async {
    tester.view.physicalSize = Size.zero;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MegamorphicApp());
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.6;
    await tester.pump();
    expect(find.text('Scan my puzzle').hitTestable(), findsOneWidget);
    expect(find.text('How to solve it').hitTestable(), findsOneWidget);
  });

  testWidgets('home in landscape keeps every action reachable',
      (tester) async {
    tester.view.physicalSize = const Size(2340, 1080);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MegamorphicApp());
    await tester.pump();
    for (final label in [
      'Scan my puzzle',
      'Set up pieces in 3D',
      'How to solve it',
      'See an example solve',
    ]) {
      final finder = find.text(label);
      expect(finder, findsOneWidget, reason: '$label missing in landscape');
      // Visible without scrolling: the preview sits beside the actions.
      expect(finder.hitTestable(), findsOneWidget,
          reason: '$label must be reachable in landscape');
    }
  });
}
