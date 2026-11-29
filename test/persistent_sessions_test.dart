import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/data/cloud_store.dart';
import 'package:pingr/data/saved_sessions.dart';
import 'package:pingr/data/session.dart';
import 'package:pingr/data/store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class MemoryVault implements CredentialVault {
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

const config = CloudConfig(
  'https://example.supabase.co',
  'sb_publishable_example',
);

class Server {
  bool offline = false, revoked = false;
  int sequence = 0;
  final prefs = <int, Map<String, dynamic>>{};
  Completer<void>? saveGate, saveStarted;
  final refreshes = <String>[];
  Future<CloudReply> call(
    String method,
    Uri uri,
    Map<String, String> headers,
    List<int>? bytes,
  ) async {
    if (offline) throw const SocketException('offline fixture');
    final body = bytes == null ? null : jsonDecode(utf8.decode(bytes));
    CloudReply reply(Object? value, [int status = 200]) =>
        CloudReply(status, utf8.encode(jsonEncode(value)));
    if (uri.path == '/auth/v1/token') {
      final refresh = uri.queryParameters['grant_type'] == 'refresh_token';
      if (refresh && revoked)
        return reply({
          'error_code': 'refresh_token_not_found',
          'message': 'Expired session',
        }, 400);
      final id = refresh
          ? int.parse((body['refresh_token'] as String).split('-')[1])
          : body['email'] == 'two@example.org'
          ? 2
          : 1;
      if (refresh) refreshes.add(body['refresh_token'] as String);
      return reply({
        'access_token': 'access-$id',
        'refresh_token': 'refresh-$id-${++sequence}',
        'expires_in': 3600,
        'user': {
          'id': '00000000-0000-4000-8000-00000000000$id',
          'email': id == 1 ? 'one@example.org' : 'two@example.org',
        },
      });
    }
    final id = int.parse(headers['Authorization']!.split('-').last);
    if (uri.path.endsWith('pingr_me'))
      return reply({
        'id': id,
        'username': 'person$id',
        'display_name': 'Person $id',
        'avatar_path': 'preset/0',
      });
    if (uri.path.endsWith('pingr_preferences')) return reply(prefs[id] ?? {});
    if (uri.path.endsWith('pingr_save_preferences')) {
      saveStarted?.complete();
      saveStarted = null;
      final gate = saveGate;
      saveGate = null;
      if (gate != null) await gate.future;
      prefs[id] = Map<String, dynamic>.from(body['p_value'] as Map);
      return reply(null);
    }
    if (uri.path.endsWith('pingr_presence')) return reply([]);
    if (uri.path == '/auth/v1/logout') return reply(null);
    throw StateError('Unexpected fixture endpoint ${uri.path}');
  }
}

void main() {
  late Directory root;
  late MemoryVault vault;
  late SavedSessions saved;
  late Server server;
  CloudStore fresh() =>
      CloudStore(config, root, sessions: saved, transport: server.call);
  setUp(() async {
    root = await Directory.systemTemp.createTemp('pingr-session-');
    vault = MemoryVault();
    saved = SavedSessions(vault, config.url);
    server = Server();
  });
  tearDown(() => root.delete(recursive: true));
  test(
    'Restart restores the profile, settings and rotated credential, without storing password/access token',
    () async {
      final first = fresh();
      await first.login('one@example.org', 'never-store-this-password');
      await first.savePreferences(1, {'mode': 'black', 'font': 21});
      expect(
        vault.values.values.join(),
        isNot(contains('never-store-this-password')),
      );
      expect(vault.values.values.join(), isNot(contains('access-1')));
      final before = (await saved.current())!.refreshToken;
      first.suspend();
      final restarted = fresh();
      expect((await restarted.restoreSession())!.id, 1);
      expect((await restarted.cachedPreferences())['font'], 21);
      expect((await restarted.validateSession()).id, 1);
      expect(server.refreshes.single, before);
      final rotated = (await saved.current())!.refreshToken;
      expect(rotated, isNot(before));
      restarted.suspend();
      final again = fresh();
      await again.restoreSession();
      await again.validateSession();
      expect(server.refreshes.last, rotated);
    },
  );
  test(
    'Offline settings survive restart and upload before remote settings are read',
    () async {
      final first = fresh();
      await first.login('one@example.org', 'password');
      await first.savePreferences(1, {'font': 18});
      server.offline = true;
      await first.savePreferences(1, {'font': 25, 'mode': 'dark'});
      final restarted = fresh();
      await restarted.restoreSession();
      await expectLater(restarted.validateSession(), throwsFormatException);
      expect(await saved.current(), isNotNull);
      expect((await restarted.preferences(1))['font'], 25);
      server.offline = false;
      await restarted.validateSession();
      expect((await restarted.preferences(1))['font'], 25);
      expect(server.prefs[1]!['font'], 25);
    },
  );
  test(
    'Accounts keep separate settings, logout forgets only one account and revoked sessions expire',
    () async {
      final first = fresh();
      await first.login('one@example.org', 'password');
      await first.savePreferences(1, {'font': 20});
      final second = fresh();
      await second.login('two@example.org', 'password');
      await second.savePreferences(2, {'font': 14});
      expect((await saved.accounts()).length, 2);
      final back = fresh();
      await back.restoreSession(actor: 1);
      expect((await back.cachedPreferences())['font'], 20);
      await back.validateSession();
      await back.signOut();
      expect((await saved.accounts()).single.user.id, 2);
      final other = fresh();
      await other.restoreSession(actor: 2);
      expect((await other.cachedPreferences())['font'], 14);
      server.revoked = true;
      await expectLater(other.validateSession(), throwsFormatException);
      expect(await saved.accounts(), isEmpty);
      expect(await fresh().restoreSession(actor: 2), isNull);
    },
  );
  test('An old save response never erases a newer local edit', () async {
    final store = fresh();
    await store.login('one@example.org', 'password');
    server.saveGate = Completer<void>();
    final gate = server.saveGate!;
    server.saveStarted = Completer<void>();
    final started = server.saveStarted!.future;
    final first = store.savePreferences(1, {'font': 17});
    await started;
    final newer = store.savePreferences(1, {'font': 26});
    while ((await store.cachedPreferences())['font'] != 26) {
      await Future<void>.delayed(Duration.zero);
    }
    gate.complete();
    await Future.wait([first, newer]);
    expect((await store.cachedPreferences())['font'], 26);
    expect(server.prefs[1]!['font'], 26);
  });
  test(
    'Application startup restores saved accounts and settings without internet; cancelling account addition restores the previous profile',
    () async {
      sqfliteFfiInit();
      var local = await Store.initialize(
        databaseFactoryFfi,
        Directory('${root.path}/local'),
      );
      var session = Session(local, cloudConfig: config, credentialVault: vault)
        ..store = fresh();
      final first = await session.store.login('one@example.org', 'password');
      await session.activate(first);
      session.appearance.font = 23;
      session.update();
      await session.save();
      final secondStore = fresh();
      await secondStore.login('two@example.org', 'password');
      await secondStore.savePreferences(2, {'font': 14});
      session.dispose();
      (session.store as CloudStore).suspend();
      await local.db.close();
      server.offline = true;
      local = await Store.initialize(
        databaseFactoryFfi,
        Directory('${root.path}/local'),
      );
      session = Session(local, cloudConfig: config, credentialVault: vault)
        ..store = fresh();
      try {
        await session.restore();
        expect(session.active!.id, 2);
        expect(session.unlocked.keys.toSet(), {1, 2});
        expect(session.appearance.font, 14);
        await session.activate(session.unlocked[1]!);
        expect(session.appearance.font, 23);
        expect((await saved.current())!.user.id, 1);
        final previous = session.beginAdditionalAccount();
        await session.finishAdditionalAccount(previous, 1);
        expect(session.active!.id, 1);
        expect(session.appearance.font, 23);
        expect((session.store as CloudStore).actor, 1);
      } finally {
        session.dispose();
        await local.db.close();
      }
    },
  );
}
