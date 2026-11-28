import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/main.dart';
import 'package:pingr/data/session.dart';
import 'package:pingr/data/store.dart';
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
  for (final width in [360.0, 1100.0]) {
    testWidgets(
      'Settings search, automatic persistence and actual chat badges at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 820);
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        late Directory root;
        late Store store;
        late Session session;
        late int actor;
        await tester.runAsync(() async {
          sqfliteFfiInit();
          root = await Directory.systemTemp.createTemp('pingr-settings-');
          store = await Store.initialize(databaseFactoryFfi, root);
          session = Session(store);
          final u = await store.register(
            'one@example.org',
            'password123',
            'alice',
            'Алиса',
            0,
          );
          final peer = await store.register(
            'two@example.org',
            'password123',
            'maria',
            'Мария',
            1,
          );
          actor = u.id;
          final chat = await store.direct(actor, peer.id);
          await store.send(chat, peer.id, 'Новое сообщение');
          await session.activate(u);
        });
        addTearDown(() async {
          session.dispose();
          await store.db.close();
          await root.delete(recursive: true);
        });
        await tester.pumpWidget(Pingr(session: session));
        await settleDb(tester);
        expect(find.text('1'), findsOneWidget);
        await tester.tap(find.byTooltip('Настройки'));
        await tester.pumpAndSettle();
        final search = find.widgetWithText(TextField, 'Найти настройку');
        await tester.tap(search);
        tester.testTextInput.enterText('с');
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<EditableText>(
                find.descendant(
                  of: search,
                  matching: find.byType(EditableText),
                ),
              )
              .focusNode
              .hasFocus,
          isTrue,
        );
        tester.testTextInput.enterText('счётчики');
        await tester.pumpAndSettle();
        final control = find.byKey(const ValueKey('switch-showBadges'));
        await tester.ensureVisible(control);
        await tester.tap(control);
        await settleDb(tester);
        expect(session.appearance.showBadges, isFalse);
        final saved = await tester.runAsync(() => store.preferences(actor));
        expect(saved!['showBadges'], isFalse);
        await tester.tap(find.byTooltip('Назад'));
        await tester.pumpAndSettle();
        expect(find.text('1'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'Enter preference sends a message while preserving multiline composition',
    (tester) async {
      tester.view.physicalSize = const Size(800, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      late Directory root;
      late Store store;
      late Session session;
      await tester.runAsync(() async {
        sqfliteFfiInit();
        root = await Directory.systemTemp.createTemp('pingr-enter-');
        store = await Store.initialize(databaseFactoryFfi, root);
        session = Session(store);
        await session.activate(
          await store.register(
            'enter@example.org',
            'password123',
            'enter',
            'Тест',
            0,
          ),
        );
      });
      addTearDown(() async {
        session.dispose();
        await store.db.close();
        await root.delete(recursive: true);
      });
      await tester.pumpWidget(Pingr(session: session));
      await settleDb(tester);
      await tester.tap(find.byTooltip('Настройки'));
      await tester.pumpAndSettle();
      final search = find.widgetWithText(TextField, 'Найти настройку');
      await tester.enterText(search, 'Отправлять по Enter');
      await tester.pumpAndSettle();
      final control = find.byKey(const ValueKey('switch-sendOnEnter'));
      await tester.ensureVisible(control);
      await tester.tap(control);
      await settleDb(tester);
      await tester.tap(find.byTooltip('Назад'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Избранное'));
      await settleDb(tester);
      final composer = find.byType(TextField).last;
      await tester.enterText(composer, 'Сообщение по Enter');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleDb(tester);
      expect(tester.widget<TextField>(composer).controller!.text, '');
      expect(tester.widget<TextField>(composer).focusNode!.hasFocus, isTrue);
      final chat = (await tester.runAsync(
        () => store.chats(session.active!.id, ''),
      ))!.single;
      final messages = await tester.runAsync(
        () => store.messages(chat.id, session.active!.id),
      );
      expect(messages!.single.text, 'Сообщение по Enter');
      await tester.enterText(composer, 'Первая');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(
        tester.widget<TextField>(composer).controller!.text,
        contains('Первая'),
      );
      final afterShift = await tester.runAsync(
        () => store.messages(chat.id, session.active!.id),
      );
      expect(afterShift!.length, 1);
      session.edit(session.active!.id, chat.id, '');
      expect(tester.takeException(), isNull);
    },
  );
}
