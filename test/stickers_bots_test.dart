import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/data/models.dart';
import 'package:pingr/data/stickers.dart';
import 'package:pingr/ui/shared.dart';
import 'package:pingr/ui/stickers.dart';
import 'package:pingr/ui/bots.dart';

void main() {
  test(
    'Bot markers are explicit server metadata; ordinary users stay human',
    () {
      final row = <String, Object?>{
        'id': 1,
        'email': '',
        'username': 'somebot',
        'display_name': 'Bot',
        'avatar_path': 'preset/0',
      };
      expect(User.from(row).isBot, isFalse);
      expect(User.from({...row, 'is_bot': true}).isBot, isTrue);
      expect(newBotKey().length, 48);
      expect(newBotKey(), isNot(newBotKey()));
    },
  );
  test('Sticker protocol is exact and unknown text stays readable', () {
    expect(starterStickers.map((s) => s.id).toSet().length, 6);
    for (final s in starterStickers)
      expect(stickerFromText(s.message)?.id, s.id);
    expect(stickerFromText('[pingr-sticker:v1:unknown]'), isNull);
    expect(stickerFromText('hello [pingr-sticker:v1:cats_hello]'), isNull);
    expect(stickerLabel(starterStickers.first.message), contains('Стикер'));
  });
  testWidgets('Starter pack has six selectable stickers and the BOT badge', (
    tester,
  ) async {
    PingrSticker? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                const BotBadge(),
                TextButton(
                  onPressed: () async {
                    selected = await showModalBottomSheet<PingrSticker>(
                      context: context,
                      builder: (_) => const StickerPicker(),
                    );
                  },
                  child: const Text('Open'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byType(StickerImage), findsNWidgets(6));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byType(StickerImage).first);
    await tester.pumpAndSettle();
    expect(selected?.id, 'cats_hello');
    expect(find.text('БОТ'), findsOneWidget);
  });
}
