import 'dart:io';
import 'package:flutter/material.dart';
import 'package:pingr/data/cloud_store.dart';
import 'package:pingr/data/session.dart';
import 'package:pingr/data/store.dart';
import 'package:pingr/ui/bots.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'bubbles_layout_test.dart' show settleDb;
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/data/bot_credentials.dart';
import 'persistent_sessions_test.dart' show MemoryVault;
import 'store_cleanup.dart' show closeStoreAndDelete;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Credentials reopen without exposing tokens in preferences or another account',
    (tester) async {
      sqfliteFfiInit();
      final vault = MemoryVault();
      const config = CloudConfig(
        'https://one.supabase.co',
        'sb_publishable_test',
      );
      late Directory root;
      late Store store;
      late Session session;
      final token = List.filled(64, 'c').join();
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('pingr-bot-credentials-');
        store = await Store.initialize(databaseFactoryFfi, root);
        final user = await store.register(
          'owner@test.org',
          'password123',
          'owner',
          'Owner',
          0,
        );
        session = Session(store, credentialVault: vault);
        await session.activate(user);
        session.store = CloudStore(config, root);
        await session.setOption('fatherConnection', {
          'id': 4,
          'username': 'randombot',
        });
        await BotCredentials(vault, config.url, user.id).save(4, token);
      });
      Widget screen() => Scope(
        session: session,
        child: const MaterialApp(home: BotFatherScreen()),
      );
      await tester.pumpWidget(screen());
      await settleDb(tester);
      await tester.pumpAndSettle();
      expect(find.text('Токен: $token'), findsOneWidget);
      expect(session.chatState.toString(), isNot(contains(token)));
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(screen());
      await settleDb(tester);
      await tester.pumpAndSettle();
      expect(find.text('Токен: $token'), findsOneWidget);
      session.active = null;
      session.update();
      await tester.pumpAndSettle();
      expect(find.text('Токен: $token'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
      await tester.runAsync(() => closeStoreAndDelete(store.db, root));
    },
  );

  test(
    'Bot credentials survive reopening and stay isolated by owner and project',
    () async {
      final vault = MemoryVault();
      final token = List.filled(64, 'a').join();
      await BotCredentials(vault, 'https://one.supabase.co', 1).save(4, token);
      expect(
        await BotCredentials(vault, 'https://one.supabase.co', 1).read(4),
        token,
      );
      expect(
        await BotCredentials(vault, 'https://one.supabase.co', 2).read(4),
        isNull,
      );
      expect(
        await BotCredentials(vault, 'https://two.supabase.co', 1).read(4),
        isNull,
      );
      expect(
        await BotCredentials(vault, 'https://one.supabase.co', 1).read(5),
        isNull,
      );
      await BotCredentials(
        vault,
        'https://one.supabase.co',
        1,
      ).save(4, List.filled(64, 'b').join());
      expect(
        await BotCredentials(vault, 'https://one.supabase.co', 1).read(4),
        isNot(token),
      );
    },
  );
  test('Invalid credentials are not persisted', () async {
    final vault = MemoryVault();
    final credentials = BotCredentials(vault, 'https://one.supabase.co', 1);
    expect(() => credentials.save(4, 'invalid'), throwsFormatException);
    expect(vault.values, isEmpty);
  });
}
