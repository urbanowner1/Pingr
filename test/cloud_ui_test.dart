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
    'Cloud setup keeps a privileged key off the network and shows the error',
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
        root = await Directory.systemTemp.createTemp('pingr-cloud-setup-');
        local = await Store.initialize(databaseFactoryFfi, root);
      });
      final session = Session(local, cloudConfig: config);
      addTearDown(() async {
        session.dispose();
        await local.db.close();
        await root.delete(recursive: true);
      });
      await tester.pumpWidget(Pingr(session: session));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Онлайн'));
      await tester.pumpAndSettle();
      expect(find.text('Подключить облако'), findsOneWidget);
      final fields = find.byType(TextField);
      expect(
        tester.widget<TextField>(fields.first).controller!.text,
        config.url,
      );
      await tester.ensureVisible(fields.last);
      await tester.enterText(fields.last, 'sb_secret_do_not_send');
      final connect = find.text('Проверить и подключить');
      await tester.ensureVisible(connect);
      await tester.tap(connect);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Secret и service_role запрещены'),
        findsOneWidget,
      );
      expect(session.store.isCloud, isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}
