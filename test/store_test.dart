import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pingr/data/store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test(
    'Два профиля, личные заметки, непрочитанные, файл, цитата и реакция',
    () async {
      sqfliteFfiInit();
      final root = await Directory.systemTemp.createTemp('pingr-test-');
      var db = await Store.initialize(databaseFactoryFfi, root);
      addTearDown(() async {
        await db.db.close();
        await root.delete(recursive: true);
      });
      final alice = await db.register(
        'a@x.org',
        'example123',
        '@alice',
        'Анна',
        0,
      );
      final bob = await db.register('b@x.org', 'example123', 'bob', 'Борис', 2);
      expect((await db.login('A@X.ORG', 'example123')).id, alice.id);
      await expectLater(
        db.login('a@x.org', 'incorrect'),
        throwsFormatException,
      );
      await expectLater(
        db.register('c@x.org', 'example123', 'Alice', 'А', 0),
        throwsFormatException,
      );
      final saved = (await db.chats(alice.id, '')).single;
      expect(saved.isSelf, isTrue);
      await db.send(saved.id, alice.id, 'Личное');
      expect(await db.chats(bob.id, 'личное'), isEmpty);
      await expectLater(db.messages(saved.id, bob.id), throwsStateError);
      final id = await db.direct(alice.id, bob.id);
      expect(await db.direct(bob.id, alice.id), id);
      final file = File(p.join(root.path, 'sample.txt'));
      await file.writeAsString('вложение');
      await db.send(id, alice.id, 'Привет 😊', source: file.path);
      await file.delete();
      expect((await db.chats(bob.id, 'ПРИВЕТ')).single.unread, 1);
      final msg = (await db.messages(id, bob.id)).single;
      expect(
        await File(p.join(root.path, msg.mediaPath!)).readAsString(),
        'вложение',
      );
      expect((await db.chats(bob.id, 'Привет')).single.unread, 0);
      await db.send(id, bob.id, 'Привет!', reply: msg.id);
      await db.react(id, bob.id, msg.id, '😊');
      final history = await db.messages(id, alice.id);
      expect(history.first.quote, msg.text);
      expect(history.last.isRead, isTrue);
      expect(history.last.reactions, ['😊']);
      await db.react(id, bob.id, msg.id, '😊');
      await db.savePreferences(bob.id, {'mode': 'black', 'bubble': 24});
      await db.db.close();
      db = await Store.initialize(databaseFactoryFfi, root);
      expect((await db.preferences(bob.id))['mode'], 'black');
      expect((await db.messages(id, bob.id)).last.reactions, isEmpty);
      expect((await db.chats(alice.id, '')).first.id, saved.id);
    },
  );
}
