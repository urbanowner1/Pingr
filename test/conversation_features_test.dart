import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/data/store.dart';
import 'package:pingr/data/session.dart';
import 'package:pingr/ui/media.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Edits, own reactions, hide-for-me, pins and tombstones enforce membership',
    () async {
      sqfliteFfiInit();
      final root = await Directory.systemTemp.createTemp('pingr-controls-');
      final store = await Store.initialize(databaseFactoryFfi, root);
      addTearDown(() async {
        await store.db.close();
        await root.delete(recursive: true);
      });
      final a = await store.register(
        'alice@test.org',
        'example123',
        'alice',
        'Alice',
        0,
      );
      final b = await store.register(
        'bob@test.org',
        'example123',
        'bob',
        'Bob',
        1,
      );
      final eve = await store.register(
        'eve@test.org',
        'example123',
        'eve',
        'Eve',
        2,
      );
      final chat = await store.direct(a.id, b.id);
      await store.send(chat, a.id, 'Original');
      final id = (await store.messages(chat, a.id)).single.id;
      await store.react(chat, a.id, id, '❤️');
      expect((await store.messages(chat, b.id)).single.reactions, ['❤️']);
      await store.react(chat, a.id, id, '❤️');
      expect((await store.messages(chat, a.id)).single.reactions, isEmpty);
      await store.editMessage(chat, a.id, id, 'Changed');
      final updated = (await store.messages(chat, b.id)).single;
      expect(updated.text, 'Changed');
      expect(updated.editedAt, isNotNull);
      await expectLater(
        store.editMessage(chat, b.id, id, 'Hijack'),
        throwsFormatException,
      );
      await expectLater(
        store.deleteMessage(chat, b.id, id, everyone: true),
        throwsFormatException,
      );
      await expectLater(
        store.pinMessage(chat, eve.id, id, true),
        throwsStateError,
      );
      await store.pinMessage(chat, b.id, id, true);
      expect((await store.pinnedMessages(chat, a.id)).single.id, id);
      await store.deleteMessage(chat, b.id, id);
      expect((await store.messages(chat, b.id)).single.hidden, isTrue);
      expect(await store.pinnedMessages(chat, b.id), isEmpty);
      expect(await store.chats(b.id, 'Changed'), isEmpty);
      expect((await store.messages(chat, a.id)).single.hidden, isFalse);
      await store.send(chat, a.id, 'Reply', reply: id);
      await store.deleteMessage(chat, a.id, id, everyone: true);
      final rows = await store.messages(chat, b.id);
      expect(rows.first.quote, isNull);
      expect(rows.last.deleted, isTrue);
      expect(rows.last.text, isEmpty);
      expect(await store.pinnedMessages(chat, a.id), isEmpty);
    },
  );
  test(
    'Drafts and folders survive restart and remain isolated by account',
    () async {
      sqfliteFfiInit();
      final root = await Directory.systemTemp.createTemp('pingr-drafts-');
      final store = await Store.initialize(databaseFactoryFfi, root);
      addTearDown(() async {
        await store.db.close();
        await root.delete(recursive: true);
      });
      final a = await store.register(
        'a@test.org',
        'example123',
        'alice',
        'Alice',
        0,
      );
      final b = await store.register(
        'b@test.org',
        'example123',
        'bob',
        'Bob',
        1,
      );
      var session = Session(store);
      await session.activate(a);
      session.edit(a.id, 42, 'unsent');
      await session.setFolder(42, 'work');
      session.dispose();
      session = Session(store);
      await session.activate(b);
      expect(session.draft(b.id, 42), '');
      expect(session.folder(42), '');
      await session.activate(a);
      expect(session.draft(a.id, 42), 'unsent');
      expect(session.folder(42), 'work');
      session.edit(a.id, 42, '');
      await session.setFolder(42, 'personal');
      session.dispose();
      session = Session(store);
      await session.activate(a);
      expect(session.draft(a.id, 42), '');
      expect(session.folder(42), 'personal');
      session.dispose();
    },
  );
  test(
    'Waveform uses actual PCM samples, duration and validates WAV chunks',
    () {
      final data = ByteData(44 + 32000);
      void chars(int offset, String s) {
        for (var i = 0; i < s.length; i++) {
          data.setUint8(offset + i, s.codeUnitAt(i));
        }
      }

      chars(0, 'RIFF');
      data.setUint32(4, data.lengthInBytes - 8, Endian.little);
      chars(8, 'WAVE');
      chars(12, 'fmt ');
      data.setUint32(16, 16, Endian.little);
      data.setUint16(20, 1, Endian.little);
      data.setUint16(22, 1, Endian.little);
      data.setUint32(24, 16000, Endian.little);
      data.setUint32(28, 32000, Endian.little);
      data.setUint16(32, 2, Endian.little);
      data.setUint16(34, 16, Endian.little);
      chars(36, 'data');
      data.setUint32(40, 32000, Endian.little);
      for (var i = 44; i < data.lengthInBytes; i += 2) {
        data.setInt16(i, i < 16044 ? 0 : 16000, Endian.little);
      }
      final wave = VoiceWave.parse(data.buffer.asUint8List());
      expect(wave.duration, const Duration(seconds: 1));
      expect(wave.bars.length, 48);
      expect(wave.bars.first, lessThan(wave.bars.last));
      expect(() => VoiceWave.parse(Uint8List(10)), throwsFormatException);
    },
  );
}
