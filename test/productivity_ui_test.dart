import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/data/store.dart';
import 'package:pingr/data/session.dart';
import 'package:pingr/data/app_lock.dart';
import 'package:pingr/main.dart';
import 'package:pingr/ui/device_settings.dart';
import 'package:pingr/ui/message_selection.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'bubbles_layout_test.dart' show settleDb;
import 'device_features_test.dart' show Vault;

void main() {
  testWidgets(
    'The lock gate hides chat content until the valid PIN is entered',
    (tester) async {
      final vault = Vault();
      late AppLock lock;
      await tester.runAsync(() async {
        lock = AppLock(vault);
        await lock.configure('134679');
        await lock.load();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: AppLockGate(
            lock: lock,
            child: const Scaffold(body: Text('PRIVATE CHAT CONTENT')),
          ),
        ),
      );
      expect(find.text('PRIVATE CHAT CONTENT'), findsNothing);
      for (final d in '134679'.split('')) {
        await tester.tap(find.text(d).last);
        await tester.pump();
      }
      await settleDb(tester);
      await tester.pumpAndSettle();
      expect(find.text('PRIVATE CHAT CONTENT'), findsOneWidget);
      lock.lock();
      await tester.pump();
      expect(find.text('PRIVATE CHAT CONTENT'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      lock.dispose();
    },
  );
  testWidgets(
    'Two messages can be selected together and hidden without remaining ghost bubbles',
    (tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      late Store store;
      late Session session;
      late Directory root;
      late List<int> ids;
      await tester.runAsync(() async {
        sqfliteFfiInit();
        root = await Directory.systemTemp.createTemp('pingr-multi-ui-');
        store = await Store.initialize(databaseFactoryFfi, root);
        final user = await store.register(
              'a@x.org',
              'password123',
              'alice',
              'Alice',
              0,
            ),
            chat = (await store.chats(1, '')).single;
        await store.send(chat.id, user.id, 'One');
        await store.send(chat.id, user.id, 'Two');
        ids = (await store.messages(
          chat.id,
          user.id,
        )).map((m) => m.id).toList();
        session = Session(store);
        await session.activate(user);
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
      await tester.longPress(find.byKey(ValueKey('bubble-${ids[0]}')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Выбрать'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('bubble-${ids[1]}')));
      await tester.pumpAndSettle();
      expect(find.text('Выбрано: 2'), findsOneWidget);
      expect(find.byType(MessageSelectionRow), findsNWidgets(2));
      for (final id in ids) {
        expect(
          tester
              .widget<Container>(find.byKey(ValueKey('bubble-$id')))
              .foregroundDecoration,
          isNull,
        );
      }
      for (final id in ids) {
        await tester.tap(find.byKey(ValueKey('bubble-$id')));
        await tester.pumpAndSettle();
      }
      expect(find.text('Выбрано: 0'), findsOneWidget);
      expect(find.byType(MessageSelectionRow), findsNWidgets(2));
      for (final id in ids) {
        await tester.tap(find.byKey(ValueKey('bubble-$id')));
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byTooltip('Удалить выбранные'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('У меня'));
      await settleDb(tester);
      await tester.pumpAndSettle();
      for (final id in ids) {
        expect(find.byKey(ValueKey('bubble-$id')), findsNothing);
      }
      expect(tester.takeException(), isNull);
    },
  );
}
