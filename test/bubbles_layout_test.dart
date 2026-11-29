import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/main.dart';
import 'package:pingr/data/session.dart';
import 'package:pingr/data/store.dart';
import 'package:pingr/ui/chat_surface.dart';
import 'package:pingr/ui/dialog.dart';
import 'package:pingr/ui/emoji.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Future<void> settleDb(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump(const Duration(milliseconds: 25));
  }
}

void main() {
  test(
    'Trim accidental outer blank lines without changing code indentation or paragraphs',
    () {
      expect(visibleMessageText('\n\n  code\n\nnext\n  \n'), '  code\n\nnext');
      expect(visibleMessageText('  code\n  block'), '  code\n  block');
    },
  );
  test(
    'Emoji lookup handles variation selectors and never splits skin tones or ZWJ',
    () {
      expect(emojiTile('🤫'), isNotNull);
      expect(emojiTile('👍'), isNotNull);
      expect(emojiTile('❤️'), emojiTile('❤'));
      expect(emojiTile('❤\uFE0E'), isNull);
      expect(emojiTile('👍🏽'), isNotNull);
      expect(emojiTile('👨‍👩‍👧‍👦'), isNotNull);
      expect(emojiOnly('😊😂'), isTrue);
      expect(emojiOnly('hello😊'), isFalse);
    },
  );
  for (final width in [390.0, 1600.0]) {
    testWidgets(
      'Messages and composer reach the dialog edges at $width; compact text, grouped tails',
      (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        late Directory root;
        late Store store;
        late Session session;
        late int actor, chat;
        late List<int> ids;
        await tester.runAsync(() async {
          sqfliteFfiInit();
          root = await Directory.systemTemp.createTemp('pingr-bubbles-');
          store = await Store.initialize(databaseFactoryFfi, root);
          session = Session(store);
          final user = await store.register(
            'bubble@example.org',
            'password123',
            'alice',
            'Алиса',
            0,
          );
          final peer = await store.register(
            'peer@example.org',
            'password123',
            'maria',
            'Мария',
            1,
          );
          actor = user.id;
          chat = await store.direct(actor, peer.id);
          await store.send(chat, peer.id, 'Привет!');
          await store.send(chat, actor, '\n\n\nв\n\n\n');
          await store.send(chat, actor, 'Привет 😊');
          await session.activate(user);
          ids = (await store.messages(chat, actor)).map((m) => m.id).toList();
        });
        addTearDown(() async {
          session.dispose();
          await store.db.close();
          await root.delete(recursive: true);
        });
        await tester.pumpWidget(Pingr(session: session));
        await settleDb(tester);
        await tester.tap(find.text('Мария'));
        await settleDb(tester);
        await tester.pumpAndSettle();
        final dialog = tester.getRect(find.byType(DialogScreen));
        expect(dialog.right, width);
        expect(
          find.descendant(
            of: find.descendant(
              of: find.byType(DialogScreen),
              matching: find.byType(EmojiGlyph),
            ),
            matching: find.byType(CustomPaint),
          ),
          findsOneWidget,
        );
        final newest = find.byKey(ValueKey('bubble-${ids[0]}'));
        final previous = find.byKey(ValueKey('bubble-${ids[1]}'));
        final incoming = find.byKey(ValueKey('bubble-${ids[2]}'));
        expect(dialog.right - tester.getRect(newest).right, closeTo(10, .1));
        expect(tester.getRect(incoming).left - dialog.left, closeTo(10, .1));
        expect(tester.getSize(previous).height, lessThan(100));
        final lastShape =
            (tester.widget<Container>(newest).decoration as ShapeDecoration)
                    .shape
                as MessageBubbleShape;
        final previousShape =
            (tester.widget<Container>(previous).decoration as ShapeDecoration)
                    .shape
                as MessageBubbleShape;
        expect(lastShape.tail, isTrue);
        expect(previousShape.tail, isFalse);
        expect(
          dialog.right - tester.getRect(find.byTooltip('Отправить')).right,
          lessThanOrEqualTo(12),
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
