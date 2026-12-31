// Numeric check that the review's seam overlay sits on the real seams.
//
// Synthetic photos are rendered from the app's own mesh with a known puzzle
// and camera, so the TRUE seams are known exactly. Each photo goes through
// the review pipeline (detect, read, pick the diamond, line the model up)
// and the drawn seams are compared with the true ones: the symmetric mean
// distance (px) between the two seam drawings.
//
//   --dart-define=ALIGN_N=12  scrambles (x 6 photos each)
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/assignment.dart';
import 'package:megamorphic_cube_solver/engine/colour_scheme.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/scanner/photo_fit.dart';
import 'package:megamorphic_cube_solver/scanner/puzzle_detector.dart';
import 'package:megamorphic_cube_solver/scanner/recognition.dart';
import 'package:megamorphic_cube_solver/scanner/scan_review.dart';

import 'synthetic_photos.dart';

const _n = int.fromEnvironment('ALIGN_N', defaultValue: 12);
const _w = 480, _h = 640;

/// Seam pixels of [state] seen with [pose] (photo resolution).
Future<List<int>> _seamPixels(
    MorphixState state, Side side, int quarter, Pose pose) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  const r = Rect.fromLTWH(0, 0, _w * 1.0, _h * 1.0);
  paintSeams(c, r, state, side, quarter, pose, (p) => Offset(p.x, p.y),
      color: const Color(0xFFFFFFFF), width: 1);
  final img = await rec.endRecording().toImage(_w, _h);
  final data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  img.dispose();
  final px = data.buffer.asUint8List();
  return [
    for (var i = 0; i < _w * _h; i++)
      if (px[i * 4 + 3] > 128) i
  ];
}

/// Mean distance from each pixel of [a] to the nearest pixel of [b].
double _meanNearest(List<int> a, List<int> b) {
  if (a.isEmpty || b.isEmpty) return double.infinity;
  // Distance transform by brute force on a bucket grid.
  const cell = 8;
  final gw = (_w / cell).ceil(), gh = (_h / cell).ceil();
  final buckets = List.generate(gw * gh, (_) => <int>[]);
  for (final p in b) {
    buckets[(p ~/ _w) ~/ cell * gw + (p % _w) ~/ cell].add(p);
  }
  var sum = 0.0;
  for (final p in a) {
    final x = p % _w, y = p ~/ _w;
    final bx = x ~/ cell, by = y ~/ cell;
    var best = double.infinity;
    for (var ring = 0; ring < 40; ring++) {
      for (var j = by - ring; j <= by + ring; j++) {
        for (var i = bx - ring; i <= bx + ring; i++) {
          if (i < 0 || j < 0 || i >= gw || j >= gh) continue;
          if (max((i - bx).abs(), (j - by).abs()) != ring) continue;
          for (final q in buckets[j * gw + i]) {
            final dx = (q % _w) - x, dy = (q ~/ _w) - y;
            final d = (dx * dx + dy * dy).toDouble();
            if (d < best) best = d;
          }
        }
      }
      if (best <= (ring * cell) * (ring * cell)) break;
    }
    sum += sqrt(best).clamp(0, 60);
  }
  return sum / a.length;
}

void main() {
  testWidgets('seam overlay lines up with the real seams', (tester) async {
    final rng = Random(4242);
    final errs = <double>[];
    var sideRight = 0, total = 0, off = 0;
    final scheme = ColourScheme.standard;
    for (var t = 0; t < _n; t++) {
      final truth = MorphixState.solved().applyAll([
        for (var i = 0; i < 25; i++)
          Move(Side.values[rng.nextInt(6)], 1 + rng.nextInt(3))
      ]);
      for (final side in Side.values) {
        final r0 = PhotoSpec.random(rng);
        // No half-turned layer: the true seams must be the model's.
        final spec = PhotoSpec(
            yaw: r0.yaw,
            pitch: r0.pitch,
            roll: r0.roll,
            zoom: r0.zoom,
            brightness: r0.brightness,
            gains: r0.gains,
            skin: r0.skin,
            seed: r0.seed);
        final photo = await tester.runAsync(() => renderPhoto(truth, side, spec));
        final det = detectPuzzle(photo!.image, workSize: 240);
        total++;
        if (det == null) {
          errs.add(60);
          continue;
        }
        final reading = ViewReading.read(photo.image, det.quad,
            scheme: ColourScheme.standard);
        final id = reading.identify(scheme);
        final sides = id.isSure
            ? [id.side!]
            : reading.rankedSides().take(3).toList();
        final cands = [
          for (final s in sides)
            (
              s,
              0,
              PuzzleAssignment.guessFromStickers(scheme.listToModel(
                      assembleStickers([PlacedView(reading, s, 0)])))
                  .toMorphixState()
            )
        ];
        final fit = fitBestSide(reading, cands);
        if (fit.side == side) sideRight++;
        if (fit.looksOff) {
          off++;
          // ignore: avoid_print
          print('flagged: score ${fit.score.toStringAsFixed(3)}');
        }
        final truePose = Pose(_w / 2, _h / 2,
            painterScale(const Size(_w * 1.0, _h * 1.0)) * spec.zoom,
            spec.roll, spec.yaw, spec.pitch);
        final (a, b) = (await tester.runAsync(() async => (
              await _seamPixels(fit.state, fit.side, 0, fit.pose),
              await _seamPixels(truth, side, 0, truePose)
            )))!;
        final e = (_meanNearest(a, b) + _meanNearest(b, a)) / 2;
        errs.add(e);
      }
    }
    errs.sort();
    final mean = errs.reduce((a, b) => a + b) / errs.length;
    final median = errs[errs.length ~/ 2];
    final p90 = errs[(errs.length * 0.9).floor().clamp(0, errs.length - 1)];
    // ignore: avoid_print
    print('seam alignment over $total photos: mean ${mean.toStringAsFixed(2)} '
        'px, median ${median.toStringAsFixed(2)}, p90 ${p90.toStringAsFixed(2)}; '
        'diamond right $sideRight/$total; flagged "doesn\'t line up" $off');
    expect(median, lessThan(3.5));
    expect(p90, lessThan(8));
    expect(sideRight / total, greaterThan(0.9));
  }, timeout: const Timeout(Duration(minutes: 10)));
}

