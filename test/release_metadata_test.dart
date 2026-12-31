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
    'Rebrand retains the Windows data root, executable and installer identity',
    () {
      final metadata = File('windows/runner/Runner.rc').readAsStringSync();
      expect(metadata, contains('"CompanyName", "dev.pingr"'));
      expect(metadata, contains('"ProductName", "Pingr"'));
      expect(metadata, contains('"OriginalFilename", "pingr.exe"'));
      final installer = File('packaging/windows.iss').readAsStringSync();
      expect(installer, contains('AppId=Pingr.LocalMessenger'));
      expect(
        installer,
        contains(r'DefaultDirName={localappdata}\Programs\Pingr'),
      );
      expect(installer, contains('AppName=Pingr'));
      expect(installer, contains('DefaultGroupName=Pingr'));
      expect(installer, contains('UsePreviousGroup=no'));
      expect(installer, contains('UninstallDisplayName=Pingr'));
      expect(metadata, contains('"FileDescription", "Pingr"'));
    },
  );
  test(
    'Android application ID, namespace and launch activity use the requested package',
    () {
      final manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();
      expect(manifest, contains('android:label="Pingr"'));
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
