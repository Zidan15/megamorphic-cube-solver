import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:megamorphic_cube_solver/main.dart';

void main() {
  test('the version on the first screen is the one that is built', () {
    expect(File('pubspec.yaml').readAsStringSync(),
        contains(RegExp('^version: $appVersion\\+', multiLine: true)));
  });
}
