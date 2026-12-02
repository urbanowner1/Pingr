import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/data/calls.dart';
import 'package:pingr/data/cloud_store.dart';
import 'package:pingr/data/session.dart';
import 'package:pingr/data/store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Missing signaling never opens a call surface or native media',
    () async {
      sqfliteFfiInit();
      final root = await Directory.systemTemp.createTemp('pingr-call-check-');
      final local = await Store.initialize(databaseFactoryFfi, root);
      final api = <String>[];
      CloudReply response(Object body, {int status = 200}) =>
          CloudReply(status, utf8.encode(jsonEncode(body)));
      final store = CloudStore(
        const CloudConfig(
          'https://example.supabase.co',
          'sb_publishable_example',
        ),
        root,
        transport: (method, url, headers, bytes) async {
          api.add(url.path);
          if (url.path == '/auth/v1/token')
            return response({
              'access_token': 'test',
              'refresh_token': 'test-refresh',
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
          if (url.path.endsWith('/pingr_calls'))
            return response({'code': 'PGRST202'}, status: 404);
          throw StateError('Unexpected API: ${url.path}');
        },
      );
      final session = Session(local)..store = store;
      session.active = await store.login('a@x.org', 'password');
      final calls = CallController(session), states = <String>[];
      calls.addListener(() => states.add(calls.state));
      await expectLater(calls.start(3), throwsA(isA<CloudFailure>()));
      expect(states, everyElement('idle'));
      expect(calls.active, isFalse);
      expect(calls.busy, isFalse);
      expect(calls.error, isEmpty);
      expect(api.last, '/rest/v1/rpc/pingr_calls');
      expect(api.any((p) => p.endsWith('/pingr_call_start')), isFalse);
      calls.dispose();
      session.dispose();
      await local.db.close();
      await root.delete(recursive: true);
    },
  );
}
