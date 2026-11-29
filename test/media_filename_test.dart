import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/data/media_filename.dart';

void main() {
  test('Unicode uploads use ASCII object keys and show original names', () {
    for (final original in [
      'Изображение ChatGPT 29 нояб. 2026 г., 08_20_51.png',
      'Фото ❤️👍🏽.jpg',
      '你好.pdf',
      'u-data.txt',
      'CON.txt',
    ]) {
      final key = storageFilename(original);
      expect(RegExp(r'^[a-zA-Z0-9._-]+$').hasMatch(key), isTrue);
      expect(attachmentName('3/auth/nonce/$key'), original);
      expect(
        key.endsWith(original.substring(original.lastIndexOf('.'))),
        isTrue,
      );
      expect(utf8.encode(key).length, lessThan(240));
    }
    expect(storageFilename('source.txt'), 'source.txt');
    expect(storageFilename('pingr-voice-123.wav'), 'pingr-voice-123.wav');
    expect(
      storageFilename('${List.filled(100, '🦊').join()}.png').length,
      lessThan(240),
    );
  });
}
