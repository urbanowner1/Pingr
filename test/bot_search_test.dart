import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/data/chat_store.dart';
import 'package:pingr/data/cloud_store.dart';
import 'package:pingr/data/models.dart';
import 'package:pingr/data/session.dart';
import 'package:pingr/data/search_target.dart';
import 'package:pingr/ui/bots.dart';
import 'package:pingr/ui/people_search.dart';
import 'package:pingr/ui/search.dart';
import 'package:pingr/data/store.dart';
import 'package:pingr/main.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'bubbles_layout_test.dart' show settleDb;
import 'store_cleanup.dart' show closeStoreAndDelete;

class _DirectOnly extends Fake implements ChatStore {
  int calls = 0;
  @override
  Future<int> direct(int actor, int peer) async {
    calls++;
    return 42;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<(Directory, Store, Session)> setup() async {
    sqfliteFfiInit();
    final root = await Directory.systemTemp.createTemp('pingr-search-');
    final store = await Store.initialize(databaseFactoryFfi, root);
    final user = await store.register(
      'owner@test.org',
      'password123',
      'owner',
      'Owner',
      0,
    );
    final session = Session(store);
    await session.activate(user);
    return (root, store, session);
  }

  testWidgets(
    'Search replaces chat list, opens Father on desktop and restores its conversation',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      late Directory root;
      late Store store;
      late Session session;
      await tester.runAsync(() async {
        (root, store, session) = await setup();
      });
      await tester.pumpWidget(Pingr(session: session));
      await settleDb(tester);
      await tester.pumpAndSettle();
      expect(find.text('Избранное'), findsOneWidget);
      expect(find.byKey(const ValueKey('father-chat-tile')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('chat-search')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('search-pane')), findsOneWidget);
      expect(find.text('Избранное'), findsNothing);
      expect(find.text('Недавние'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('father-search-result')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('father-search-result')));
      await settleDb(tester);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('father-dialog')), findsOneWidget);
      if (find.byKey(const ValueKey('father-start')).evaluate().isNotEmpty) {
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('father-start')),
            matching: find.byType(FilledButton),
          ),
        );
        await settleDb(tester);
        await tester.pumpAndSettle();
      }
      expect(session.option('fatherBotStarted', false), isTrue);
      expect(
        session
            .option<List>('fatherHistory', const [])
            .any((row) => row['text'] == '/start'),
        isTrue,
      );
      await tester.tap(find.byKey(const ValueKey('father-inline-help-')).first);
      await settleDb(tester);
      await tester.pumpAndSettle();
      expect(find.text('/help'), findsOneWidget);
      expect(find.text('Документация'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('close-search')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('search-pane')), findsNothing);
      expect(find.text('Избранное'), findsOneWidget);
      expect(find.byKey(const ValueKey('father-chat-tile')), findsOneWidget);
      await tester.tap(find.byTooltip('Закрыть диалог'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('father-chat-tile')));
      await settleDb(tester);
      await tester.pumpAndSettle();
      expect(find.text('/help'), findsOneWidget);
      expect(recentSearches(session).first.kind, SearchKind.father);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
      await tester.runAsync(() => closeStoreAndDelete(store.db, root));
    },
  );
  test('Bot API URL is generated from the current project', () {
    expect(
      botApiUrl('https://example.supabase.co/'),
      'https://example.supabase.co/functions/v1/pingr-bot-api',
    );
  });
  testWidgets(
    'Standalone search opens the Father chat with inline creation controls',
    (tester) async {
      late Directory root;
      late Store store;
      late Session session;
      await tester.runAsync(() async {
        (root, store, session) = await setup();
        session.store = CloudStore(
          const CloudConfig(
            'https://example.supabase.co',
            'sb_publishable_example',
          ),
          root,
        );
      });
      await tester.pumpWidget(
        Scope(
          session: session,
          child: const MaterialApp(home: PeopleSearch()),
        ),
      );
      await tester.pumpAndSettle();
      final first = tester.widget<ListTile>(find.byType(ListTile).first);
      expect(first.key, const ValueKey('father-search-result'));
      await tester.tap(find.byKey(const ValueKey('father-search-result')));
      await settleDb(tester);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('father-dialog')), findsOneWidget);
      if (find.byKey(const ValueKey('father-start')).evaluate().isNotEmpty) {
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('father-start')),
            matching: find.byType(FilledButton),
          ),
        );
        await settleDb(tester);
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const ValueKey('father-inline-new-')).first);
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
      await tester.runAsync(() => closeStoreAndDelete(store.db, root));
    },
  );
  test(
    'A found bot opens from its direct id without requiring a refreshed chat list',
    () async {
      final store = _DirectOnly();
      final peer = User.from({
        'id': 2,
        'email': '',
        'username': 'testbot',
        'display_name': 'Test Bot',
        'avatar_path': 'preset/0',
        'is_bot': true,
      });
      final chat = await directChat(store, 1, peer);
      expect(chat.id, 42);
      expect(chat.peerId, 2);
      expect(chat.title, 'Test Bot');
      expect(chat.isBot, isTrue);
      expect(store.calls, 1);
    },
  );
  test(
    'Recent searches are persisted per account and can be cleared',
    () async {
      final (root, store, session) = await setup();
      final owner = session.active!;
      final other = await store.register(
        'other@test.org',
        'password123',
        'other',
        'Other',
        1,
      );
      await rememberSearch(session, SearchTarget.user(other));
      await rememberSearch(session, const SearchTarget.father());
      expect(recentSearches(session).length, 2);
      await session.activate(other);
      expect(recentSearches(session), isEmpty);
      await session.activate(owner);
      expect(recentSearches(session).length, 2);
      await session.setOption('recentSearches', <Map<String, dynamic>>[]);
      expect(recentSearches(session), isEmpty);
      session.dispose();
      await closeStoreAndDelete(store.db, root);
    },
  );
}
