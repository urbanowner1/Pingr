import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/data/app_lock.dart';
import 'package:pingr/data/saved_sessions.dart';
import 'package:pingr/data/cloud_store.dart';
import 'package:pingr/data/media_cache.dart';
import 'package:pingr/data/session.dart';
import 'package:pingr/data/store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class Vault implements CredentialVault {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'PIN is salted, restored locked and persistent rate limiting blocks guesses',
    () async {
      final vault = Vault(), lock = AppLock(Vault());
      await lock.load();
      expect(lock.enabled, isFalse);
      final secured = AppLock(vault);
      await secured.load();
      await secured.configure('134679');
      expect(vault.values.values.single, isNot(contains('134679')));
      final restored = AppLock(vault);
      await restored.load();
      expect(restored.locked, isTrue);
      expect(await restored.verify('000000'), isFalse);
      expect(await restored.verify('134679'), isTrue);
      expect(restored.locked, isFalse);
      restored.lock();
      for (var i = 0; i < 5; i++) {
        expect(await restored.verify('000000'), isFalse);
      }
      expect(restored.delaySeconds, greaterThan(0));
      final afterRestart = AppLock(vault);
      await afterRestart.load();
      expect(afterRestart.delaySeconds, greaterThan(0));
      expect(await afterRestart.verify('134679'), isFalse);
      await expectLater(
        afterRestart.configure('123456'),
        throwsFormatException,
      );
      lock.dispose();
      secured.dispose();
      restored.dispose();
      afterRestart.dispose();
    },
  );
  test(
    'Cache cleanup touches only downloaded actor files, not accounts, original files or backgrounds',
    () async {
      final root = await Directory.systemTemp.createTemp('pingr-cache-');
      addTearDown(() => root.delete(recursive: true));
      final downloaded = File('${root.path}/1/3/auth/file.png');
      await downloaded.parent.create(recursive: true);
      await downloaded.writeAsBytes(List.filled(100, 1));
      final sensitive = File('${root.path}/preferences-profile.json');
      await sensitive.writeAsString('settings');
      final bg = File('${root.path}/wallpapers/1/a.png');
      await bg.parent.create(recursive: true);
      await bg.writeAsString('background');
      final store = CloudStore(
        const CloudConfig('https://test.supabase.co', 'sb_publishable_test'),
        root,
      );
      final cache = MediaCache(store, 1);
      expect((await cache.info()).bytes, 100);
      expect(await cache.clear(), 1);
      expect(await downloaded.exists(), isFalse);
      expect(await sensitive.exists(), isTrue);
      expect(await bg.exists(), isTrue);
    },
  );
  test(
    'Voice drafts and manual unread survive restart without crossing account boundaries',
    () async {
      sqfliteFfiInit();
      final root = await Directory.systemTemp.createTemp('pingr-device-state-');
      final store = await Store.initialize(databaseFactoryFfi, root);
      addTearDown(() async {
        await store.db.close();
        await root.delete(recursive: true);
      });
      final a = await store.register(
            'a@x.org',
            'password123',
            'alice',
            'Alice',
            0,
          ),
          b = await store.register('b@x.org', 'password123', 'bob', 'Bob', 1);
      final session = Session(store);
      await session.activate(a);
      await session.markUnread(42, true);
      await session.setOption('autoCellular', false);
      await session.activate(b);
      await session.saveVoiceDraft(a.id, 42, 'voice.wav', store);
      expect(session.option('voiceDraft-42', ''), '');
      await session.activate(a);
      expect(session.option('voiceDraft-42', ''), 'voice.wav');
      expect(session.manualUnread(42), isTrue);
      session.dispose();
      final restored = Session(store);
      await restored.activate(a);
      expect(restored.option('voiceDraft-42', ''), 'voice.wav');
      expect(restored.manualUnread(42), isTrue);
      restored.dispose();
    },
  );
}
