import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/main.dart';
import 'package:pingr/ui/shared.dart';
import 'package:pingr/data/session.dart';
import 'package:pingr/data/store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  for (final width in [800.0, 1100.0]) {
    testWidgets('Избранное, отправка и смена темы на $width', (tester) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      sqfliteFfiInit();
      late Store store;
      late Session session;
      late Directory root;
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('pingr-ui-');
        store = await Store.initialize(databaseFactoryFfi, root);
        session = Session(store);
        final user = await store.register(
          'user@test.org',
          'abcdefgh',
          'tester',
          'Тест',
          1,
        );
        await session.activate(user);
      });
      addTearDown(() async {
        await store.db.close();
        await root.delete(recursive: true);
      });
      Future<void> settleDb() async {
        for (var i = 0; i < 30; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 30));
        }
      }

      await tester.pumpWidget(Pingr(session: session));
      await settleDb();
      await tester.tap(find.text('Избранное'));
      await settleDb();
      await tester.enterText(find.byType(TextField).last, 'Первая заметка 😊');
      await tester.pump();
      await tester.tap(find.byTooltip('Отправить'));
      await settleDb();
      expect(
        find.byType(TextField).last.evaluate().single.widget,
        isA<TextField>().having((w) => w.controller!.text, 'поле', ''),
      );
      if (width < 860) await tester.tap(find.byTooltip('Назад'));
      await settleDb();
      expect(
        find.byWidgetPredicate(
          (w) => w is EmojiText && w.value == 'Первая заметка 😊',
        ),
        width < 860 ? findsOneWidget : findsNWidgets(2),
      );
      await tester.tap(find.byTooltip('Настройки'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Темы и оформление'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('AMOLED'));
      await settleDb();
      expect(session.appearance.mode, 'black');
      final surface = Theme.of(
        tester.element(find.text('AMOLED')),
      ).colorScheme.surface;
      expect(surface, Colors.black);
    });
  }
}
