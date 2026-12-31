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

void main() {
  testWidgets('the model is lined up with the photo (pose and piece shapes)',
      (tester) async {
    final truth =
        MorphixState.solved().applyAll(Move.parseSequence("R U' F2 L D'"));
    final photo = await tester
        .runAsync(() => renderPhoto(truth, Side.B, const PhotoSpec()));
    final det = detectPuzzle(photo!.image, workSize: 240)!;
    final reading = ViewReading.read(photo.image, det.quad,
            scheme: ColourScheme.standard);
    final guess = PuzzleAssignment.guessFromStickers(ColourScheme.standard
            .listToModel(assembleStickers([PlacedView(reading, Side.B, 0)])))
        .toMorphixState();
    final fitter = PhotoFitter(reading, Side.B, 0);
    final start = reading.fit(Side.B, 0).pose;
    final (state, pose) = fitter.fit(guess, anyPiece: true);
    // The true camera: centred, painter scale, no tilt.
    final s = painterScale(const Size(480, 640));
    expect((pose.cx - 240).abs(), lessThan(8));
    expect((pose.cy - 320).abs(), lessThan(8));
    expect((pose.scale / s - 1).abs(), lessThan(0.05));
    expect(fitter.score(state, pose), greaterThan(fitter.score(guess, start)));
    // About as good as the true puzzle seen with the true camera.
    final ideal = fitter.score(truth, Pose(240, 320, s, 0, 0, 0));
    expect(fitter.score(state, pose), greaterThan(ideal - 0.07));
    // Every piece is used exactly once (the renderer relies on it).
    expect({for (final p in state.pieces) p.id}.length, state.pieces.length);
  });
}
