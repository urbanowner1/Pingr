import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/data/store.dart';
import 'package:pingr/data/session.dart';
import 'package:pingr/main.dart';
import 'package:pingr/ui/dialog.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'bubbles_layout_test.dart' show settleDb;

void main() {
  for (final width in [390.0, 1100.0]) {
    testWidgets(
      'Edit, react to own message, pin and hide in actual conversation at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });
        late Store store;
        late Session session;
        late Directory root;
        late int actor, chat, id;
        await tester.runAsync(() async {
          sqfliteFfiInit();
          root = await Directory.systemTemp.createTemp('pingr-control-ui-');
          store = await Store.initialize(databaseFactoryFfi, root);
          final a = await store.register(
            'a@test.org',
            'password123',
            'alice',
            'Alice',
            0,
          );
          actor = a.id;
          chat = (await store.chats(actor, '')).single.id;
          await store.send(chat, actor, 'Original');
          id = (await store.messages(chat, actor)).single.id;
          session = Session(store);
          await session.activate(a);
        });
        addTearDown(() async {
          session.dispose();
          await store.db.close();
          await root.delete(recursive: true);
        });
        await tester.pumpWidget(Pingr(session: session));
        await settleDb(tester);
        await tester.tap(find.text('Избранное').first);
        await settleDb(tester);
        await tester.pumpAndSettle();
        final bubble = find.byKey(ValueKey('bubble-$id'));
        await tester.longPress(bubble);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Редактировать'));
        await tester.pumpAndSettle();
        final field = find.descendant(
          of: find.byType(DialogScreen),
          matching: find.byType(TextField),
        );
        await tester.enterText(field, 'Updated');
        await tester.tap(find.byTooltip('Сохранить изменения'));
        await settleDb(tester);
        await tester.pumpAndSettle();
        expect(find.text('изменено'), findsOneWidget);
        await tester.longPress(bubble);
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('😊'));
        await settleDb(tester);
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          expect((await store.messages(chat, actor)).single.reactions, ['😊']);
        });
        await tester.longPress(bubble);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Закрепить'));
        await settleDb(tester);
        await tester.pumpAndSettle();
        expect(find.text('Закреплено: 1'), findsOneWidget);
        await tester.longPress(bubble);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Удалить'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('У меня'));
        await settleDb(tester);
        await tester.pumpAndSettle();
        expect(bubble, findsNothing);
        expect(find.text('Закреплено: 1'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
