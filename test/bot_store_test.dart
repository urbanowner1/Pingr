import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/data/cloud_store.dart';

void main() {
  test(
    'Polling bot messages use ordinary chat storage without a client relay',
    () async {
      final root = await Directory.systemTemp.createTemp('pingr-bot-store-');
      final sends = <Map>[];
      final paths = <String>[];

      CloudReply response(Object value, [int status = 200]) =>
          CloudReply(status, utf8.encode(jsonEncode(value)));
      final store = CloudStore(
        const CloudConfig(
          'https://example.supabase.co',
          'sb_publishable_example',
        ),
        root,
        transport: (method, url, headers, bytes) async {
          paths.add(url.path);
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
          throw StateError('Unexpected URL: $url');
        },
      );
      await store.login('a@x.org', 'password');
      await store.chats(1, '');
      await store.send(2, 1, 'hello');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(sends.length, 1);
      expect(paths.where((path) => path.startsWith('/functions/')), isEmpty);
      await store.send(4, 1, 'human hello');
      expect(sends.length, 2);
      expect(paths.where((path) => path.startsWith('/functions/')), isEmpty);
      store.suspend();
      await root.delete(recursive: true);
    },
  );
}
