import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/data/chat_store.dart';
import 'package:pingr/data/cloud_store.dart';
import 'package:pingr/data/models.dart';
import 'package:pingr/data/session.dart';
import 'package:pingr/ui/bots.dart';
import 'package:pingr/ui/people_search.dart';
import 'package:pingr/data/store.dart';
import 'package:pingr/main.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'bubbles_layout_test.dart' show settleDb;

class _Session extends ChangeNotifier implements Session {
  @override
  ChatStore store;
  @override
  User? active = User.from({
    'id': 1,
    'email': '',
    'username': 'alice',
    'display_name': 'Alice',
    'avatar_path': 'preset/0',
  });
  _Session(this.store);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('PingrFather stays out of normal chats until search is opened', (
    tester,
  ) async {
    late Store store;
    late Session session;
    late Directory root;
    await tester.runAsync(() async {
      sqfliteFfiInit();
      root = await Directory.systemTemp.createTemp('pingr-father-search-');
      store = await Store.initialize(databaseFactoryFfi, root);
      final user = await store.register(
        'owner@test.org',
        'password123',
        'owner',
        'Owner',
        0,
      );
      session = Session(store);
      await session.activate(user);
    });
    await tester.pumpWidget(Pingr(session: session));
    await settleDb(tester);
    await tester.pumpAndSettle();
    expect(find.text('PingrFather'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('chat-search')));
    await tester.pump();
    expect(find.text('PingrFather'), findsOneWidget);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    expect(find.text('PingrFather'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    session.dispose();
    await tester.runAsync(() async {
      await store.db.close();
      await root.delete(recursive: true);
    });
  });
  test('Bot API URL is generated from the current project', () {
    expect(
      botApiUrl('https://example.supabase.co/'),
      'https://example.supabase.co/functions/v1/pingr-bot-api',
    );
  });
  testWidgets(
    'PingrFather is the first search result and bot creation requires no URL',
    (tester) async {
      final session = _Session(
        CloudStore(
          const CloudConfig(
            'https://example.supabase.co',
            'sb_publishable_example',
          ),
          Directory('.'),
        ),
      );
      await tester.pumpWidget(
        Scope(
          session: session,
          child: const MaterialApp(home: PeopleSearch()),
        ),
      );
      await tester.pumpAndSettle();
      final first = tester.widget<ListTile>(find.byType(ListTile).first);
      expect(first.key, const ValueKey('father-search-result'));
      await tester.tap(find.text('PingrFather'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Создать бота'));
      await tester.pumpAndSettle();
      expect(find.byType(TextFormField), findsNWidgets(2));
      expect(
        find.textContaining('Вставлять URL своего сервера не нужно'),
        findsOneWidget,
      );
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    },
  );
}
