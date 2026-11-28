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
}
