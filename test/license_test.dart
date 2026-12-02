import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'MIT identifies the project owner and preserves third-party boundaries',
    () async {
      final text = await rootBundle.loadString('LICENSE');
      expect(text, startsWith('MIT License'));
      expect(text, contains('urbanowner1'));
      expect(text, contains('THE SOFTWARE IS PROVIDED "AS IS"'));
      expect(
        File('LICENSES.md').readAsStringSync(),
        contains('исключены из MIT'),
      );
      expect(
        File('assets/emoji/NOTICE-apple.txt').readAsStringSync(),
        contains('Copyright © Apple Inc.'),
      );
    },
  );
}
