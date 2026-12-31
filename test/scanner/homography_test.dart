import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/scanner/homography.dart';
import 'package:megamorphic_cube_solver/scanner/scan_image.dart';
import 'package:megamorphic_cube_solver/scanner/side_reader.dart';

void main() {
  const unit = [P2(0, 0), P2(1, 0), P2(1, 1), P2(0, 1)];
  const quadPts = [P2(40, 30), P2(210, 50), P2(190, 220), P2(20, 180)];

  test('homography maps the 4 correspondences exactly', () {
    final h = Homography.fromPoints(unit, quadPts)!;
    for (var i = 0; i < 4; i++) {
      final p = h.applyP(unit[i]);
      expect(p.x, closeTo(quadPts[i].x, 1e-6));
      expect(p.y, closeTo(quadPts[i].y, 1e-6));
    }
    // Straight lines stay straight: the midpoint of the unit square's top
    // edge lands on the quad's top edge.
    final m = h.apply(0.5, 0);
    final a = quadPts[0], b = quadPts[1];
    final cross = (b.x - a.x) * (m.y - a.y) - (b.y - a.y) * (m.x - a.x);
    expect(cross.abs(), lessThan(1e-6));
  });

  test('inverse round-trips', () {
    final h = Homography.fromPoints(unit, quadPts)!;
    final inv = h.inverse()!;
    for (final p in const [P2(0.2, 0.7), P2(0.9, 0.1), P2(0.5, 0.5)]) {
      final q = inv.applyP(h.applyP(p));
      expect(q.x, closeTo(p.x, 1e-9));
      expect(q.y, closeTo(p.y, 1e-9));
    }
  });

  test('degenerate points give null', () {
    expect(
        Homography.fromPoints(
            unit, const [P2(0, 0), P2(1, 1), P2(2, 2), P2(3, 3)]),
        isNull);
  });

  test('warpQuad un-distorts a perspective view of a checkerboard', () {
    // Paint a 2x2 checkerboard (red/blue) into the quad via the inverse map.
    const w = 240, h = 240;
    final quad = Quad(quadPts);
    final inv = quad.fromUnitSquare!.inverse()!;
    final img = ScanImage.filled(w, h, 0, 0, 0);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final uv = inv.apply(x + 0.5, y + 0.5);
        if (uv.x < 0 || uv.x >= 1 || uv.y < 0 || uv.y >= 1) continue;
        final red = (uv.x < 0.5) == (uv.y < 0.5);
        img.setPixel(x, y, red ? 200 : 10, 30, red ? 40 : 220);
      }
    }
    final warped = warpQuad(img, quad, 100);
    int r(int x, int y) => warped.rgb[(y * 100 + x) * 3];
    // Away from the boundaries every quadrant has the right colour.
    for (final (x, y, isRed) in const [
      (20, 20, true),
      (80, 20, false),
      (20, 80, false),
      (80, 80, true),
      (45, 45, true),
      (55, 45, false),
    ]) {
      expect(r(x, y), isRed ? 200 : 10, reason: '($x,$y)');
    }
  });

  test('Quad.ordered returns TL, TR, BR, BL for any input order', () {
    final q = Quad.ordered(const [
      P2(190, 220),
      P2(40, 30),
      P2(20, 180),
      P2(210, 50),
    ]);
    expect(q.corners, quadPts);
    expect(q.isConvex, isTrue);
    // A diamond (45° rotated square) still gets a deterministic order.
    final d = Quad.ordered(
        const [P2(50, 0), P2(100, 50), P2(50, 100), P2(0, 50)]);
    expect(d.isConvex, isTrue);
    expect(d.signedArea, greaterThan(0)); // clockwise on screen
  });

  test('rotated() cycles the corners (BL becomes TL)', () {
    final q = Quad(quadPts).rotated();
    expect(q[0], quadPts[3]);
    expect(q[1], quadPts[0]);
    expect(q.rotated().rotated().rotated().corners, quadPts);
  });
}
