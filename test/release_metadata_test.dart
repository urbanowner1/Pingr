import 'dart:io';
import 'dart:convert';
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
    'Rebrand retains the Windows data root, executable and installer identity',
    () {
      final metadata = File('windows/runner/Runner.rc').readAsStringSync();
      expect(metadata, contains('"CompanyName", "dev.pingr"'));
      expect(metadata, contains('"ProductName", "pingr"'));
      expect(metadata, contains('"OriginalFilename", "pingr.exe"'));
      final installer = File('packaging/windows.iss').readAsStringSync();
      expect(installer, contains('AppId=Pingr.LocalMessenger'));
      expect(
        installer,
        contains(r'DefaultDirName={localappdata}\Programs\Pingr'),
      );
      expect(installer, contains('AppName=Pingr'));
    },
  );
  test('Visible app metadata uses the single Pingr name', () {
    expect(pingrName, 'Pingr');
    final android = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(android, contains('android:label="Pingr"'));
    final manifest = jsonDecode(File('web/manifest.json').readAsStringSync()) as Map;
    expect(manifest['name'], 'Pingr');
    expect(manifest['short_name'], 'Pingr');
    expect(File('web/index.html').readAsStringSync(), contains('<title>Pingr</title>'));
    expect(File('windows/runner/main.cpp').readAsStringSync(), contains('L"Pingr"'));
    expect(File('docs/index.html').readAsStringSync(), contains('<title>Pingr —'));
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
