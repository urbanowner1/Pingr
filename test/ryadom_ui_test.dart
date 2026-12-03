import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/app_info.dart';
import 'package:pingr/data/models.dart';
import 'package:pingr/data/session.dart';
import 'package:pingr/data/store.dart';
import 'package:pingr/ui/dialog.dart';
import 'package:pingr/ui/bot_buttons.dart';
import 'package:pingr/ui/settings.dart';
import 'package:pingr/ui/theme.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'bubbles_layout_test.dart' show settleDb;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Bot Start sends one real /start and stays started after reopening',
    (tester) async {
      sqfliteFfiInit();
      late Directory root;
      late Store store;
      late Session session;
      late Chat chat;
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('ryadom-start-');
        store = await Store.initialize(databaseFactoryFfi, root);
        final owner = await store.register(
          'owner@test.org',
          'password123',
          'owner',
          'Owner',
          0,
        );
        final bot = await store.register(
          'bot@test.org',
          'password123',
          'samplebot',
          'Sample',
          1,
        );
        session = Session(store);
        await session.activate(owner);
        final id = await store.direct(owner.id, bot.id);
        chat = Chat.from({
          'id': id,
          'title': 'Sample',
          'is_bot': true,
          'is_self': 0,
          'unread': 0,
        });
      });
      Widget screen() => Scope(
        session: session,
        child: MaterialApp(
          theme: pingrTheme(Appearance({}), Brightness.dark, null),
          home: DialogScreen(chat: chat),
        ),
      );
      await tester.pumpWidget(screen());
      await settleDb(tester);
      final start = find.byKey(const ValueKey('bot-start'));
      expect(start, findsOneWidget);
      await tester.tap(find.text('Старт'));
      await tester.tap(find.text('Старт'));
      await settleDb(tester);
      await tester.pumpAndSettle();
      final messages = await tester.runAsync(
        () => store.messages(chat.id, session.active!.id),
      );
      expect(messages!.map((m) => m.text), ['/start']);
      expect(start, findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(screen());
      await settleDb(tester);
      expect(start, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
      await tester.runAsync(() async {
        await store.db.close();
        await root.delete(recursive: true);
      });
    },
  );

  testWidgets(
    'Settings have a small source link and owner copyright at the bottom',
    (tester) async {
      sqfliteFfiInit();
      late Directory root;
      late Store store;
      late Session session;
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('ryadom-footer-');
        store = await Store.initialize(databaseFactoryFfi, root);
        session = Session(store);
        await session.activate(
          await store.register(
            'owner@test.org',
            'password123',
            'owner',
            'Owner',
            0,
          ),
        );
      });
      await tester.pumpWidget(
        Scope(
          session: session,
          child: MaterialApp(
            theme: pingrTheme(Appearance({}), Brightness.dark, null),
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('source-link')),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(ryadomCopyright), findsOneWidget);
      final link = tester.widget<TextButton>(
        find.byKey(const ValueKey('source-link')),
      );
      expect(link.onPressed, isNotNull);
      expect(link.style!.textStyle!.resolve({})!.fontSize, 10);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
      await tester.runAsync(() async {
        await store.db.close();
        await root.delete(recursive: true);
      });
    },
  );

  testWidgets(
    'Inline actions are full-width, wrap on a narrow screen and remain clickable with motion disabled',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      var clicked = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    BotInlineButton(
                      label: '← Назад',
                      onPressed: () => clicked++,
                    ),
                    BotInlineButton(
                      label:
                          'Длинная подпись кнопки, которая должна переноситься',
                      onPressed: () {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.getSize(find.text('← Назад')).width, greaterThan(250));
      await tester.tap(find.text('← Назад'));
      await tester.pumpAndSettle();
      expect(clicked, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
