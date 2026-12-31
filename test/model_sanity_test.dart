import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';

void main() {
  test('solved sticker counts are balanced', () {
    final s = MorphixState.solved().stickers;
    final counts = List.filled(4, 0);
    for (final c in s) { counts[c]++; }
    expect(counts, [54, 54, 54, 54]);
    // print U side
    for (final side in Side.values) {
      final row = <String>[];
      for (var c = 0; c < 9; c++) {
        row.add(List.generate(4, (t) => s[StickerIndex.of(side, c, t)]).join());
      }
      // ignore: avoid_print
      print('${side.name}: ${row.join(' ')}');
    }
  });
  test('each move has order 4 and sexy move order 6', () {
    final s0 = MorphixState.solved();
    for (final m in Move.all) {
      var s = s0;
      for (var i = 0; i < 4; i++) { s = s.apply(m); }
      expect(s.isExactlySolved, true);
      expect(s0.apply(m).apply(m.inverse).isExactlySolved, true);
    }
    final seq = Move.parseSequence("R U R' U'");
    var s = s0;
    for (var i = 0; i < 6; i++) { s = s.applyAll(seq); }
    expect(s.isExactlySolved, true);
    expect(s0.applyAll(seq).isVisuallySolved, false);
  });
}
