import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/main.dart';

/// Web addresses, file names and the package keep the old name. People should
/// read the new one everywhere.
void main() {
  String read(String file) => File(file).readAsStringSync();

  test('the app has the same name everywhere', () {
    for (final (file, text) in const [
      ('android/app/src/main/AndroidManifest.xml', 'android:label="$appName"'),
      // Names on the iPhone's home screen are cut off when they are longer.
      ('ios/Runner/Info.plist', '<string>Mastermorphix</string>'),
      ('web/manifest.json', '"name": "$appName"'),
      ('web/index.html', '<h1>$appName</h1>'),
      ('web/how-to-solve-a-mastermorphix/index.html', '<span>$appName</span>'),
      ('README.md', '# $appName'),
    ]) {
      expect(read(file), contains(text), reason: file);
    }
  });

  test('the old name is only there for people who look for it', () {
    int count(String file) =>
        'Megamorphic Cube'.allMatches(read(file)).length;
    expect(count('README.md'), 1);
    expect(count('web/index.html'), 1);
    for (final file in [
      'android/app/src/main/AndroidManifest.xml',
      'ios/Runner/Info.plist',
      'web/manifest.json',
      'web/how-to-solve-a-mastermorphix/index.html',
      for (final f in Directory('lib').listSync(recursive: true))
        if (f.path.endsWith('.dart')) f.path,
    ]) {
      expect(count(file), 0, reason: file);
    }
  });

  test('phones see an update and not another app', () {
    expect(read('android/app/build.gradle.kts'),
        contains('applicationId = "com.zidan.megamorphic_cube_solver"'));
  });
}
