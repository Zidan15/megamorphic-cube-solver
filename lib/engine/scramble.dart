import 'dart:math';

import 'morphix_state.dart';
import 'move.dart';

/// Random scramble of [length] moves with no two consecutive moves on the
/// same side.
List<Move> randomScramble(Random rng, {int length = 25}) {
  final out = <Move>[];
  while (out.length < length) {
    final m = Move.all[rng.nextInt(Move.all.length)];
    if (out.isNotEmpty && out.last.side == m.side) continue;
    out.add(m);
  }
  return out;
}

/// Fixed demo scramble used by the "Load Sample Scramble" button.
const String sampleScrambleNotation =
    "R U2 F' L D B2 R' U F2 D' L2 B U' R2 F D2 L' B' U R F' D L2";

MorphixState sampleScrambleState() =>
    MorphixState.solved().applyAll(Move.parseSequence(sampleScrambleNotation));
