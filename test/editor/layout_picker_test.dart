import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/editor/layout_picker.dart';
import 'package:megamorphic_cube_solver/engine/colour_scheme.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';

void main() {
  test('faces around the no-Yellow tip, clockwise from outside', () {
    // Tip (1,1,1) is opposite model face 0 (Yellow). Its faces are Red
    // (-1,1,1), Blue (1,-1,1), Green (1,1,-1). Seen from outside (from +tip),
    // a -> b is counter-clockwise when (a x b) . tip > 0:
    // Red x Blue = (2,2,0), . (1,1,1) = 4 > 0, so Red -> Blue is CCW and the
    // clockwise order is Red -> Green -> Blue.
    final cw = clockwiseFacesAroundTip(tipCorners[0]);
    final r = cw.indexOf(1);
    expect([for (var k = 0; k < 3; k++) cw[(r + k) % 3]], [1, 3, 2]);
  });

  test('every tip gives a consistent clockwise cycle', () {
    for (final tip in tipCorners) {
      final cw = clockwiseFacesAroundTip(tip);
      expect(cw.toSet().length, 3);
      for (var k = 0; k < 3; k++) {
        final a = faceNormals[cw[k]], b = faceNormals[cw[(k + 1) % 3]];
        final cross = Vec3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z,
            a.x * b.y - a.y * b.x);
        expect(cross.dot(tip), lessThan(0));
      }
    }
  });

  test('answers map to the two mirror layouts', () {
    expect(noYellowTipClockwise(ColourScheme.standard), [1, 3, 2]); // R->G->B
    expect(noYellowTipClockwise(ColourScheme.mirrored), [1, 2, 3]); // R->B->G
    expect(schemeForNoYellowTip([1, 3, 2]), ColourScheme.standard);
    expect(schemeForNoYellowTip([1, 2, 3]), ColourScheme.mirrored);
  });

  testWidgets('layout picker prose lists layouts in the same order as the cards',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: LayoutPickerSheet()),
    ));
    expect(
      find.textContaining('is it red, green, blue or red, blue, green?'),
      findsOneWidget,
    );
    final aX = tester.getCenter(find.byKey(const ValueKey('layout-A'))).dx;
    final bX = tester.getCenter(find.byKey(const ValueKey('layout-B'))).dx;
    expect(aX, lessThan(bX));
  });
}
