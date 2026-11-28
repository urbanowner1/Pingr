import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/data/session.dart';
import 'package:pingr/ui/preference_catalog.dart';
import 'package:pingr/ui/shared.dart';

void main() {
  test(
    'Old accounts gain defaults; malformed preferences cannot break the interface',
    () {
      final a = Appearance({
        'mode': 'black',
        'palette': 'neon',
        'font': 19,
        'bubble': 24,
        'card': 16,
      });
      expect(a.font, 19);
      expect(a.mode, 'black');
      expect(a.wallpaper, 'glow');
      expect(a.showTime, isTrue);
      expect(a.sendOnEnter, isTrue);
      expect(Appearance({'sendOnEnter': false}).sendOnEnter, isTrue);
      expect(
        Appearance({'composerVersion': 1, 'sendOnEnter': false}).sendOnEnter,
        isFalse,
      );
      final bad = Appearance({
        'font': 'large',
        'bubble': 999,
        'card': double.nan,
        'avatarSize': -1,
        'showTime': 'false',
        'mode': 'unrecognized',
        'previewLines': 999,
      });
      expect(bad.font, 16);
      expect(bad.bubble, 28);
      expect(bad.card, 22);
      expect(bad.avatarSize, 32);
      expect(bad.showTime, isTrue);
      expect(bad.mode, 'system');
      expect(bad.previewLines, 2);
    },
  );
  test(
    'Every visible preference persists within the server document budget',
    () {
      final json = Appearance({}).json();
      expect(preferenceSpecs.length, greaterThanOrEqualTo(35));
      expect(
        preferenceSpecs.map((s) => s.key).toSet().length,
        preferenceSpecs.length,
      );
      expect(
        json.keys.where((k) => k != 'composerVersion').toSet(),
        preferenceSpecs.map((s) => s.key).toSet(),
      );
      expect(utf8.encode(jsonEncode(json)).length, lessThanOrEqualTo(2048));
      expect(Appearance(jsonDecode(jsonEncode(json))).json(), json);
    },
  );
  test('12-hour and 24-hour time are independent of the Russian locale', () {
    expect(messageTime(DateTime(2026, 1, 1, 0, 5), false), '12:05 AM');
    expect(messageTime(DateTime(2026, 1, 1, 23, 5), false), '11:05 PM');
    expect(messageTime(DateTime(2026, 1, 1, 23, 5), true), '23:05');
  });
}
