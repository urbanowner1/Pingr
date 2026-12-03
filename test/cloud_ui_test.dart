import 'package:pingr/app_info.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/data/cloud_store.dart';
import 'package:pingr/data/session.dart';
import 'package:pingr/data/store.dart';
import 'package:pingr/main.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  const config = CloudConfig(
    'https://example.supabase.co',
    'sb_publishable_example',
  );
  test(
    'Changing storage modes clears drafts even when numeric IDs collide',
    () async {
      sqfliteFfiInit();
      final root = await Directory.systemTemp.createTemp('pingr-modes-');
      final local = await Store.initialize(databaseFactoryFfi, root);
      final session = Session(local);
      addTearDown(() async {
        session.dispose();
        await local.db.close();
        await root.delete(recursive: true);
      });
      session.edit(1, 1, 'local private draft');
      session.edit(2, 1, 'another local draft');
      await session.useCloud(config);
      expect(session.draft(1, 1), '');
      expect(session.draft(2, 1), '');
      expect(session.store.isCloud, isTrue);
      session.edit(1, 1, 'cloud draft');
      await session.useLocal();
      expect(session.draft(1, 1), '');
      expect(session.store, local);
      expect((await CloudConfig.load(root))!.url, config.url);
    },
  );

  testWidgets(
    'Connected startup has no mode selector and shows the installed version',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      late Directory root;
      late Store local;
      await tester.runAsync(() async {
        sqfliteFfiInit();
        root = await Directory.systemTemp.createTemp('pingr-connected-');
        local = await Store.initialize(databaseFactoryFfi, root);
      });
      final session = Session.connected(local, config);
      addTearDown(() async {
        session.dispose();
        await local.db.close();
        await root.delete(recursive: true);
      });
      expect(session.store, isA<CloudStore>());
      expect(session.cloudConfig!.url, config.url);
      expect(session.active, isNull);
      await tester.pumpWidget(Pingr(session: session));
      await tester.pumpAndSettle();
      expect(find.text('Локально'), findsNothing);
      expect(find.text('Онлайн'), findsNothing);
      expect(find.textContaining('supabase.co'), findsNothing);
      expect(find.text('Ryadom $pingrVersion'), findsOneWidget);
      expect(find.byType(TextFormField), findsNWidgets(2));
      await tester.tap(find.text('Регистрация'));
      await tester.pumpAndSettle();
      expect(find.byType(TextFormField), findsNWidgets(4));
      expect(tester.takeException(), isNull);
    },
  );
}
