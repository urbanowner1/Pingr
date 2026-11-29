import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/data/cloud_store.dart';
import 'package:pingr/data/media_filename.dart';

const config = CloudConfig(
  'https://example.supabase.co',
  'sb_publishable_example',
);
CloudReply reply(Object? value, {int status = 200}) =>
    CloudReply(status, utf8.encode(jsonEncode(value)));
Map<String, Object?> me() => {
  'id': 1,
  'username': 'alice',
  'display_name': 'Alice',
  'avatar_path': 'preset/0',
  'email': '',
};
Map<String, Object?> tokens({int expires = 3600}) => {
  'access_token': 'user-token',
  'refresh_token': 'refresh-token',
  'expires_in': expires,
  'user': {
    'id': '00000000-0000-4000-8000-000000000001',
    'email': 'alice@example.org',
  },
};

void main() {
  test(
    'Configuration rejects privileged keys and URLs that could leak credentials',
    () {
      expect(
        CloudConfig.parse('${config.url}/', config.publicKey).url,
        config.url,
      );
      for (final url in [
        'http://example.supabase.co',
        'https://example.supabase.co.evil.org',
        'https://person:pass@example.supabase.co',
        'https://example.supabase.co/rest/v1',
        'https://example.supabase.co?secret=1',
      ]) {
        expect(
          () => CloudConfig.parse(url, config.publicKey),
          throwsFormatException,
        );
      }
      final secretJwt =
          'e30.${base64Url.encode(utf8.encode('{"role":"service_role"}'))}.signature';
      for (final key in ['sb_secret_private', secretJwt, 'garbage']) {
        expect(() => CloudConfig.parse(config.url, key), throwsFormatException);
      }
    },
  );

  test(
    'Refresh, actor isolation and a timed-out send retry without duplicate upload',
    () async {
      final root = await Directory.systemTemp.createTemp('pingr-cloud-');
      addTearDown(() => root.delete(recursive: true));
      var refreshes = 0, uploads = 0, sends = 0, downloads = 0;
      final nonces = <String>[];
      final store = CloudStore(
        config,
        root,
        transport: (method, uri, headers, bytes) async {
          expect(headers['apikey'], config.publicKey);
          final body = bytes == null
              ? null
              : headers['Content-Type'] == 'application/json'
              ? jsonDecode(utf8.decode(bytes))
              : null;
          if (uri.path == '/auth/v1/token') {
            expect(headers.containsKey('Authorization'), isFalse);
            if (uri.queryParameters['grant_type'] == 'refresh_token') {
              refreshes++;
              expect(body['refresh_token'], 'refresh-token');
              return reply(tokens());
            }
            expect(body['email'], 'alice@example.org');
            return reply(tokens(expires: 1));
          }
          expect(headers['Authorization'], 'Bearer user-token');
          if (uri.path.endsWith('/pingr_me')) return reply(me());
          if (uri.path.endsWith('/pingr_people')) return reply([me()]);
          if (uri.path.endsWith('/pingr_chats')) return reply([]);
          if (uri.path.contains('/storage/v1/object/authenticated/')) {
            downloads++;
            return CloudReply(200, utf8.encode('attachment'));
          }
          if (uri.path.contains('/storage/v1/object/')) {
            uploads++;
            expect(
              uri.pathSegments.last,
              storageFilename('Изображение ChatGPT ❤️.png'),
            );
            expect(
              RegExp(r'^[a-zA-Z0-9._-]+$').hasMatch(uri.pathSegments.last),
              isTrue,
            );
            return reply({'Key': 'ok'});
          }
          if (uri.path.endsWith('/pingr_send')) {
            sends++;
            nonces.add(body['p_nonce'] as String);
            expect(body.containsKey('sender_id'), isFalse);
            if (sends == 1) throw TimeoutException('reply lost after commit');
            return reply(7);
          }
          if (uri.path == '/auth/v1/logout') return reply(null);
          fail('Unexpected API call: $uri');
        },
      );
      final user = await store.login(' ALICE@example.org ', 'password');
      expect(user.id, 1);
      expect(user.email, 'alice@example.org');
      await Future.wait([store.users(), store.chats(1, '')]);
      expect(refreshes, 1);
      await expectLater(store.chats(2, ''), throwsFormatException);
      final source = File('${root.path}/Изображение ChatGPT ❤️.png');
      await source.writeAsString('attachment');
      await expectLater(
        store.send(5, 1, 'hello', source: source.path),
        throwsFormatException,
      );
      await store.send(5, 1, 'hello', source: source.path);
      expect(uploads, 1);
      expect(nonces.toSet().length, 1);
      final file = await store.attachment(
        '5/00000000-0000-4000-8000-000000000001/${nonces.first}/${storageFilename(source.path)}',
      );
      expect(await file.readAsString(), 'attachment');
      expect(downloads, 1);
      await expectLater(
        store.attachment('5/../../source.txt'),
        throwsFormatException,
      );
      await store.signOut();
      await expectLater(store.chats(1, ''), throwsFormatException);
      await expectLater(
        store.attachment('5/a/b/source.txt'),
        throwsFormatException,
      );
    },
  );

  test('Email-confirmation signup leaves the client signed out', () async {
    final root = await Directory.systemTemp.createTemp('pingr-confirm-');
    addTearDown(() => root.delete(recursive: true));
    var calls = 0;
    final store = CloudStore(
      config,
      root,
      transport: (method, uri, headers, bytes) async {
        calls++;
        expect(uri.path, '/auth/v1/signup');
        expect(headers.containsKey('Authorization'), isFalse);
        final body = jsonDecode(utf8.decode(bytes!));
        expect(body['data']['username'], 'фыв');
        expect(body['data']['avatar_path'], 'preset/1');
        return reply({
          'user': {'id': 'unconfirmed'},
        });
      },
    );
    await expectLater(
      store.register('user@example.org', 'password123', '@ФЫВ', 'Фыв', 1),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'confirmation',
          contains('Подтвердите email'),
        ),
      ),
    );
    expect(calls, 1);
    await expectLater(store.chats(1, ''), throwsFormatException);
  });
}
