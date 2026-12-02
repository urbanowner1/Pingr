import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/data/cloud_store.dart';

void main() {
  test(
    'Bot reply retry never resends the user message or exposes the bot API key',
    () async {
      final root = await Directory.systemTemp.createTemp('pingr-bot-store-');
      final sends = <Map>[], relays = <Map>[];
      var failed = true;
      CloudReply response(Object value, [int status = 200]) =>
          CloudReply(status, utf8.encode(jsonEncode(value)));
      final store = CloudStore(
        const CloudConfig(
          'https://example.supabase.co',
          'sb_publishable_example',
        ),
        root,
        transport: (method, url, headers, bytes) async {
          final body = bytes == null
              ? <String, dynamic>{}
              : jsonDecode(utf8.decode(bytes)) as Map;
          if (url.path == '/auth/v1/token')
            return response({
              'access_token': 'test',
              'refresh_token': 'refresh',
              'expires_in': 3600,
              'user': {
                'id': '00000000-0000-4000-8000-000000000001',
                'email': 'a@x.org',
              },
            });
          if (url.path.endsWith('/pingr_me'))
            return response({
              'id': 1,
              'username': 'alice',
              'display_name': 'Alice',
              'avatar_path': 'preset/0',
              'email': '',
            });
          if (url.path.endsWith('/pingr_chats'))
            return response([
              {
                'id': 2,
                'title': 'Echo',
                'is_self': 0,
                'is_bot': true,
                'peer_id': 3,
                'unread': 0,
              },
              {
                'id': 4,
                'title': 'Human',
                'is_self': 0,
                'is_bot': false,
                'peer_id': 5,
                'unread': 0,
              },
            ]);
          if (url.path.endsWith('/pingr_send')) {
            sends.add(body);
            return response(sends.length + 10);
          }
          if (url.path == '/functions/v1/pingr-bot') {
            relays.add(body);
            return failed
                ? response({'error': 'unavailable'}, 502)
                : response({'ok': true});
          }
          throw StateError('Unexpected URL: $url');
        },
      );
      await store.login('a@x.org', 'password');
      await store.chats(1, '');
      await store.send(2, 1, 'hello');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(sends.length, 1);
      expect(relays.single, {'message_id': 11});
      expect(store.botError(2), isNotNull);
      failed = false;
      await store.retryBotReply(2);
      expect(sends.length, 1);
      expect(relays.length, 2);
      expect(store.botError(2), isNull);
      await store.send(4, 1, 'human hello');
      expect(sends.length, 2);
      expect(relays.length, 2);
      store.suspend();
      await root.delete(recursive: true);
    },
  );
}
