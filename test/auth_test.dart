import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/main.dart';
import 'package:pingr/data/session.dart';
import 'package:pingr/data/store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  for (final size in [
    const Size(320, 740),
    const Size(360, 740),
    const Size(1100, 800),
  ]) {
    testWidgets('Регистрация с кириллицей и ошибкой пароля на ${size.width}', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      late Store store;
      late Directory root;
      await tester.runAsync(() async {
        sqfliteFfiInit();
        root = await Directory.systemTemp.createTemp('pingr-auth-');
        store = await Store.initialize(databaseFactoryFfi, root);
      });
      addTearDown(() async {
        await store.db.close();
        await root.delete(recursive: true);
      });
      final session = Session(store);
      session.appearance.mode = 'dark';
      await tester.pumpWidget(Pingr(session: session));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Регистрация'));
      await tester.pumpAndSettle();
      final fields = find.byType(TextFormField);
      expect(fields, findsNWidgets(4));
      for (final item in [
        (0, 'фыв@gmail.com'),
        (1, 'фыв'),
        (2, 'Фыв'),
        (3, 'фыв'),
      ]) {
        await tester.ensureVisible(fields.at(item.$1));
        await tester.enterText(fields.at(item.$1), item.$2);
        await tester.pumpAndSettle();
      }
      // A focused password field may schedule a delayed show-on-screen scroll
      // on narrow layouts. Finish that animation before scrolling to submit.
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      final submit = find.byKey(const ValueKey('auth-submit'));
      await tester.ensureVisible(submit);
      await tester.pumpAndSettle();
      expect(submit.hitTestable(), findsOneWidget);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      final passwordError = find.text('Пароль должен содержать минимум 8 символов');
      expect(passwordError, findsOneWidget);
      await tester.ensureVisible(passwordError);
      await tester.pumpAndSettle();
      expect(passwordError.hitTestable(), findsOneWidget);
      expect(
        find.text('От 3 до 24 букв, цифр или _. Кириллица поддерживается.'),
        findsNothing,
      );
      expect(session.active, isNull);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.byTooltip('Показать пароль'));
      await tester.tap(find.byTooltip('Показать пароль'));
      await tester.pump();
      final password = tester.widget<TextField>(
        find.descendant(of: fields.last, matching: find.byType(TextField)),
      );
      expect(password.obscureText, isFalse);
    });
  }
  test(
    'Кириллическое имя уникально без учёта регистра и сохраняется в базе',
    () async {
      sqfliteFfiInit();
      final root = await Directory.systemTemp.createTemp('pingr-cyrillic-');
      final store = await Store.initialize(databaseFactoryFfi, root);
      addTearDown(() async {
        await store.db.close();
        await root.delete(recursive: true);
      });
      final user = await store.register(
        'test@example.com',
        'password123',
        '@ФЫВ',
        'Фыв',
        0,
      );
      expect(user.username, 'фыв');
      expect((await store.chats(user.id, '')).single.isSelf, isTrue);
      await expectLater(
        store.register('two@example.com', 'password123', 'фыв', 'Другой', 1),
        throwsFormatException,
      );
      await expectLater(
        store.register('three@example.com', 'фыв', 'тест', 'Тест', 1),
        throwsFormatException,
      );
      expect((await store.users()).length, 1);
    },
  );
}
