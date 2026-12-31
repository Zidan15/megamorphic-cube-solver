// Recognition accuracy harness: realistic renders of random scrambles from
// the 6 cube-axis views (tilt, roll, a layer slightly off, dark cloth, a
// thumb, exposure / white-balance shifts, noise) go through the real
// pipeline (detect -> read -> identify side -> resolve rotations -> merge
// -> PuzzleAssignment.guessFromStickers) and are compared with the truth.
//
//   flutter test test/scanner/recognition_accuracy_test.dart
//   ... --dart-define=SAVE_SYNTH=true   also writes 12 photos + truth JSON
//       to D:\orca\emulator-rig\photos\synthetic
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/engine/assignment.dart';
import 'package:megamorphic_cube_solver/engine/colour_scheme.dart';
import 'package:megamorphic_cube_solver/engine/geometry.dart';
import 'package:megamorphic_cube_solver/engine/morphix_state.dart';
import 'package:megamorphic_cube_solver/engine/move.dart';
import 'package:megamorphic_cube_solver/engine/scramble.dart';
import 'package:megamorphic_cube_solver/scanner/homography.dart';
import 'package:megamorphic_cube_solver/scanner/puzzle_detector.dart';
import 'package:megamorphic_cube_solver/scanner/recognition.dart';
import 'package:megamorphic_cube_solver/scanner/scan_geometry.dart';
import 'package:megamorphic_cube_solver/scanner/side_reader.dart';
import 'package:megamorphic_cube_solver/scanner/view_map.dart';

import 'synthetic_photos.dart';

const _save = bool.fromEnvironment('SAVE_SYNTH');
const _scrambles = int.fromEnvironment('SYNTH_N', defaultValue: 12);
const _oracle = bool.fromEnvironment('ORACLE');
const _mode = String.fromEnvironment('MODE');
const _dumpFails = bool.fromEnvironment('DUMP_FAILS');
const _poseDebug = bool.fromEnvironment('POSE_DEBUG');

class _Stats {
  int slots = 0, slotsRight = 0;
  int oracleSlotsRight = 0;
  int readMs = 0;
  int sides = 0, sidesIdentified = 0, sidesWrong = 0, sidesFinal = 0;
  int stickers = 0, stickersRight = 0, stickersUnknown = 0;
  int oldSlotsRight = 0;
  int puzzles = 0, puzzlesPerfect = 0;
  final failures = <String>[];
}

int _slotScore(List<int> modelStickers, MorphixState truth, _Stats st) {
  final guess = PuzzleAssignment.guessFromStickers(modelStickers);
  final want = PuzzleAssignment.fromState(truth);
  var right = 0;
  for (var s = 0; s < AssignmentSlots.count; s++) {
    final a = guess.optionAtIndex(s).pattern, b = want.optionAtIndex(s).pattern;
    var same = true;
    for (var k = 0; k < a.length; k++) {
      if (a[k] != b[k]) same = false;
    }
    if (same) right++;
  }
  return right;
}

String _diamondDebug(ViewReading r, Side s) {
  final dc = [
    for (var c = 0; c < ViewMap.classes.length; c++)
      if (ViewMap.slotOfClass(c) == s.normal) c
  ];
  return [
    for (var q = 0; q < 4; q++)
      () {
        final f = r.fit(s, q);
        final h = [0, 0, 0, 0];
        for (final c in dc) {
          for (var k = 0; k < 4; k++) {
            h[k] += f.votes[c][k];
          }
        }
        return '${s.name}$q ${f.purity.toStringAsFixed(2)} $h';
      }()
  ].join(' ');
}

void main() {
  testWidgets('recognition accuracy on realistic renders', (tester) async {
    final st = _Stats();
    final rng = Random(20261218);
    final saveDir = Directory(r'D:\orca\emulator-rig\photos\synthetic');
    final manifest = <Map<String, Object?>>[];
    await tester.runAsync(() async {
      for (var n = 0; n < _scrambles; n++) {
        final moves = randomScramble(rng);
        final truth = MorphixState.solved().applyAll(moves);
        final truthPhys = truth.stickers; // layout A: physical == model
        final views = <PlacedView>[];
        final oldSides = List<int>.filled(216, -1);
        for (final side in kScanOrder) {
          final rs = PhotoSpec.random(rng, diamondUp: (truth, side));
          final spec = switch (_mode) {
            'clean' => PhotoSpec(seed: rs.seed),
            'tilt' => PhotoSpec(seed: rs.seed, yaw: rs.yaw, pitch: rs.pitch),
            'roll' => PhotoSpec(seed: rs.seed, roll: rs.roll),
            'move' => PhotoSpec(seed: rs.seed, move: rs.move, progress: rs.progress),
            'light' => PhotoSpec(seed: rs.seed, brightness: rs.brightness, gains: rs.gains),
            'skin' => PhotoSpec(seed: rs.seed, skin: rs.skin, zoom: rs.zoom),
            _ => rs,
          };
          final saving = _save && n < 2;
          final photo = await renderPhoto(truth, side, spec,
              wantPng: saving || _dumpFails);
          if (saving) {
            saveDir.createSync(recursive: true);
            final name = 'scramble${n + 1}_${side.longName.toLowerCase()}.png';
            File('${saveDir.path}/$name').writeAsBytesSync(photo.png);
            manifest.add({
              'file': name,
              'scramble': Move.format(moves),
              'side': side.longName,
              'diamond': diamondName(side),
              'diamondOnTop': diamondName(sideWithNormal(side.netUp)),
              'stickers216': truthPhys.join(),
              'conditions': spec.toJson(),
            });
          }
          final det = detectPuzzle(photo.image, workSize: 240);
          st.sides++;
          if (det == null) st.failures.add('#$n ${side.name}: not detected');
          final detQuad = det?.quad ?? Quad.square(240, 320, 100);
          // Old pipeline (uniform 3x3x4 grid, side + orientation assumed).
          final old = readSide(photo.image, detQuad);
          for (var k = 0; k < 36; k++) {
            oldSides[side.index * 36 + k] = old.colors[k];
          }
          final quad = _oracle ? oracleQuad(side, spec) : detQuad;
          final sw = Stopwatch()..start();
          final reading = ViewReading.read(photo.image, quad,
            scheme: ColourScheme.standard, asGuided: true);
          st.readMs += sw.elapsedMilliseconds;
          final g = reading.identify();
          if (_poseDebug) {
            final trueScale = 240 / (2.25 * 1.95 + 0.6) * spec.zoom;
            final c = quad.centroid;
            var qs = 0.0;
            for (var i = 0; i < 4; i++) {
              qs += quad[i].distanceTo(quad[(i + 1) % 4]);
            }
            final f = reading.fit(side, 0).pose;
            // ignore: avoid_print
            print('pose ${side.name}: init d=${((c - const Point(240.0, 320.0)).magnitude / trueScale).toStringAsFixed(2)} '
                's=${(qs / 4 / (2 * 2.13) / trueScale).toStringAsFixed(2)}  fit d=${((Point(f.cx, f.cy) - const Point(240.0, 320.0)).magnitude / trueScale).toStringAsFixed(2)} '
                's=${(f.scale / trueScale).toStringAsFixed(2)} yaw ${f.yaw.toStringAsFixed(2)}/${spec.yaw.toStringAsFixed(2)} pitch ${f.pitch.toStringAsFixed(2)}/${spec.pitch.toStringAsFixed(2)} pur ${reading.fit(side, 0).purity.toStringAsFixed(2)}');
          }
          if (g.isSure && g.side == side) {
            st.sidesIdentified++;
          } else if (g.isSure) {
            st.sidesWrong++;
            if (_dumpFails) {
              File('build/diag/fail_${n}_${side.name}.png')
                ..parent.createSync(recursive: true)
                ..writeAsBytesSync(photo.png);
            }
            st.failures.add('#$n ${side.name}: identified as ${g.side?.name} $g '
                '${_diamondDebug(reading, side)} vs ${_diamondDebug(reading, g.side!)} gains ${reading.gains.map((g) => g.toStringAsFixed(2))}');
          } else {
            st.failures.add('#$n ${side.name}: unsure $g');
          }
          // Unsure -> the app asks; the user picks the right side.
          // The app trusts a sure identification, otherwise keeps the side the
          // guide asked for (the user can correct it).
          views.add(PlacedView(reading, g.isSure ? g.side! : side, 0));
        }
        final resolved = resolvePlacement(views);
        for (var i = 0; i < resolved.length; i++) {
          if (resolved[i].side == kScanOrder[i]) st.sidesFinal++;
        }
        // Oracle placement: true side, best quarter against the truth.
        final oracleViews = <PlacedView>[];
        for (var i = 0; i < views.length; i++) {
          final side = kScanOrder[i];
          var bq = 0, bBad = 1 << 30;
          for (var q = 0; q < 4; q++) {
            final f = views[i].reading.fit(side, q);
            var bad = 0;
            for (var c = 0; c < f.votes.length; c++) {
              final want = truthPhys[ViewMap.classes[c].first];
              for (var k = 0; k < 4; k++) {
                if (k != want) bad += f.votes[c][k];
              }
            }
            if (bad < bBad) {
              bBad = bad;
              bq = q;
            }
          }
          oracleViews.add(PlacedView(views[i].reading, side, bq));
          if (resolved[i].side == side && resolved[i].quarter != bq) {
            final costs = [
              for (var q = 0; q < 4; q++)
                consistencyCost(List.of(resolved)..[i] = resolved[i].withQuarter(q))
                    .toStringAsFixed(1)
            ];
            final objs = [
              for (var q = 0; q < 4; q++)
                views[i].reading.fit(side, q).objective.toStringAsFixed(2)
            ];
            st.failures.add('#$n ${side.name}: quarter ${resolved[i].quarter} should be $bq; costs $costs obj $objs');
          }
        }
        st.oracleSlotsRight += _slotScore(
            ColourScheme.standard.listToModel(assembleStickers(oracleViews)),
            truth,
            st);
        final phys = assembleStickers(resolved);
        for (var i = 0; i < 216; i++) {
          st.stickers++;
          if (phys[i] < 0) {
            st.stickersUnknown++;
          } else if (phys[i] == truthPhys[i]) {
            st.stickersRight++;
          }
        }
        final model = ColourScheme.standard.listToModel(phys);
        final right = _slotScore(model, truth, st);
        st.slots += AssignmentSlots.count;
        st.slotsRight += right;
        st.oldSlotsRight += _slotScore(oldSides, truth, st);
        st.puzzles++;
        if (right == AssignmentSlots.count) {
          st.puzzlesPerfect++;
        } else {
          st.failures.add('#$n: $right/26 slots; quarters '
              '${resolved.map((v) => '${v.side.name}${v.quarter}').join(' ')}');
        }
      }
    });
    if (_save) {
      File('${saveDir.path}/truth.json').writeAsStringSync(
          const JsonEncoder.withIndent('  ').convert({
        'note': 'Synthetic renders (MorphixPainter, layout A colours). Each '
            'photo looks straight at one diamond centre; the "top" of the '
            'photo is that side\'s net-up diamond unless rollDeg says '
            'otherwise. Scramble from solved, standard notation.',
        'photos': manifest,
      }));
    }
    String pct(int a, int b) => b == 0 ? '-' : '${(100 * a / b).toStringAsFixed(1)}%';
    // ignore: avoid_print
    print('RECOGNITION: slots ${pct(st.slotsRight, st.slots)} '
        '(old pipeline ${pct(st.oldSlotsRight, st.slots)}, '
        'with true placement ${pct(st.oracleSlotsRight, st.slots)}), '
        'stickers right ${pct(st.stickersRight, st.stickers)} '
        'unknown ${pct(st.stickersUnknown, st.stickers)}, '
        'sides identified ${pct(st.sidesIdentified, st.sides)} '
        '(wrong ${st.sidesWrong}; after global check ${pct(st.sidesFinal, st.sides)}), '
        'perfect puzzles ${st.puzzlesPerfect}/${st.puzzles}; '
        'read ${st.sides == 0 ? 0 : st.readMs ~/ st.sides} ms/photo (JIT)');
    for (final f in st.failures.take(30)) {
      // ignore: avoid_print
      print('  $f');
    }
    // Floors (measured: ~92% slots, ~99% sides after the global check).
    expect(st.slotsRight / st.slots, greaterThanOrEqualTo(0.88));
    expect(st.sidesFinal / st.sides, greaterThanOrEqualTo(0.95));
    expect(st.sidesWrong / st.sides, lessThanOrEqualTo(0.06));
    expect(st.oldSlotsRight, lessThan(st.slotsRight));
  }, timeout: const Timeout(Duration(minutes: 10)));
}
