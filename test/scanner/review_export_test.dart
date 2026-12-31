// Exports review-screen renders for visual QA (off by default):
//   flutter test test/scanner/review_export_test.dart --dart-define=EXPORT_REVIEW=true
// Writes <photo>_review.png (whole screen) and <photo>_overlay.png (seams on
// the full-resolution photo) to D:\orca\emulator-rig\review_renders\ and
// bumps the version in READY.txt.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/scanner/scan_onboarding.dart';
import 'package:megamorphic_cube_solver/scanner/scan_review.dart';
import 'package:megamorphic_cube_solver/scanner/scan_screen.dart';

const _export = bool.fromEnvironment('EXPORT_REVIEW');
const _outDir = r'D:\orca\emulator-rig\review_renders';
const _photoDir = r'D:\orca\emulator-rig\photos';
const _shotKey = Key('export-shot');

Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    var any = false;
    for (final f in files) {
      final file = File(f);
      if (!file.existsSync()) continue;
      final bytes = file.readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
      any = true;
    }
    if (any) await loader.load();
  }

  const mf = r'D:\flutter\bin\cache\artifacts\material_fonts';
  await load('Roboto', [
    '$mf\\roboto-regular.ttf',
    '$mf\\roboto-medium.ttf',
    '$mf\\roboto-bold.ttf',
    r'C:\Windows\Fonts\segoeui.ttf',
  ]);
  await load('MaterialIcons', ['$mf\\materialicons-regular.otf']);
}

Future<void> _savePng(ui.Image img, String path) async {
  final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
  File(path)
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(bytes!.buffer.asUint8List());
}

List<(String, File)> _photos() {
  final out = <(String, File)>[];
  final syn = Directory('$_photoDir\\synthetic');
  if (syn.existsSync()) {
    final files = syn.listSync().whereType<File>().where((f) => f.path.endsWith('.png')).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final f in files) {
      out.add((f.uri.pathSegments.last.replaceAll('.png', ''), f));
    }
  }
  for (final n in ['f01', 'f05', 'f10']) {
    final f = File('$_photoDir\\$n.jpg');
    if (f.existsSync()) out.add((n, f));
  }
  return out;
}

void main() {
  testWidgets('export review renders', (tester) async {
    await tester.runAsync(_loadFonts);
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    addTearDown(() => ScanScreen.debugPickImage = null);
    final log = StringBuffer();
    for (final (name, file) in _photos()) {
      ScanOnboarding.seen = true;
      final bytes = file.readAsBytesSync();
      ScanScreen.debugPickImage = () async => bytes;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(RepaintBoundary(
          key: _shotKey,
          child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData.dark(),
              home: ScanScreen(onStickersReady: (_) {}))));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.runAsync(() async {
        await tester.tap(find.byKey(ScanScreen.importKey));
        for (var i = 0;
            i < 600 && find.byKey(ScanScreen.seamsKey).evaluate().isEmpty;
            i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await tester.pump();
        }
      });
      await tester.pump(const Duration(milliseconds: 300));
      final seams = find.byType(ReadComparison);
      if (seams.evaluate().isEmpty) {
        log.writeln('$name: no review (puzzle not found)');
        continue;
      }
      final w = tester.widget<ReadComparison>(seams);
      log.writeln('$name: side ${w.side.name} q${w.quarter} '
          'match ${ScanScreen.debugLastMatch?.toStringAsFixed(3)} '
          'notDiamond ${find.byKey(ScanScreen.notDiamondKey).evaluate().isNotEmpty} '
          'fitted ${find.byKey(ScanScreen.seamsKey).evaluate().isNotEmpty}');
      await tester.runAsync(() async {
        final b = tester.renderObject<RenderRepaintBoundary>(find.byKey(_shotKey));
        await _savePng(await b.toImage(pixelRatio: 2.75), '$_outDir\\${name}_review.png');
        // Seams on the full-resolution photo.
        final rec = ui.PictureRecorder();
        final c = Canvas(rec);
        final im = w.image;
        final r = Rect.fromLTWH(0, 0, im.width.toDouble(), im.height.toDouble());
        c.drawImage(im, Offset.zero, Paint());
        paintSeams(c, r, w.state, w.side, w.quarter, w.pose,
            (p) => Offset(p.x, p.y),
            width: im.width / 360);
        await _savePng(await rec.endRecording().toImage(im.width, im.height),
            '$_outDir\\${name}_overlay.png');
      });
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
    final ready = File('$_outDir\\READY.txt');
    var v = 0;
    if (ready.existsSync()) {
      v = int.tryParse(RegExp(r'\d+').stringMatch(ready.readAsStringSync()) ?? '') ?? 0;
    }
    ready.writeAsStringSync('version ${v + 1}\n$log');
    // ignore: avoid_print
    print('v${v + 1}\n$log');
  }, skip: !_export);
}
