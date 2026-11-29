import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/app_info.dart';

void main() {
  test('The visible version matches the native builds and installer', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(
      RegExp(r'^version: (.+)$', multiLine: true).firstMatch(pubspec)!.group(1),
      '$pingrVersion+$pingrBuild',
    );
    final installer = File('packaging/windows.iss').readAsStringSync();
    expect(
      RegExp(r'#define PingrVersion "([^"]+)"').firstMatch(installer)!.group(1),
      pingrVersion,
    );
  });
  test(
    'Android application ID, namespace and launch activity use the requested package',
    () {
      final gradle = File('android/app/build.gradle.kts').readAsStringSync();
      expect(gradle, contains('applicationId = "com.teamurban.pingr"'));
      expect(gradle, contains('namespace = "com.teamurban.pingr"'));
      expect(
        File(
          'android/app/src/main/kotlin/com/teamurban/pingr/MainActivity.kt',
        ).readAsStringSync(),
        contains('package com.teamurban.pingr'),
      );
      expect(
        File(
          'android/app/src/main/kotlin/dev/pingr/pingr/MainActivity.kt',
        ).existsSync(),
        isFalse,
      );
    },
  );
}
