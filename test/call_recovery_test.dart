import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:pingr/data/calls.dart';
import 'package:pingr/data/cloud_store.dart';
import 'package:pingr/data/session.dart';
import 'package:pingr/data/store.dart';
import 'package:pingr/ui/call_overlay.dart';
import 'package:pingr/ui/theme.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'store_cleanup.dart' show closeStoreAndDelete;

class _Stream implements MediaStream {
  bool released = false;
  @override
  List<MediaStreamTrack> getTracks() => [];
  @override
  Future<void> dispose() async {
    released = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Session implements Session {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Call controls above Navigator have a usable Overlay and fit a small window',
    (tester) async {
      tester.view.physicalSize = const Size(390, 520);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final call = CallController(_Session())..state = 'preparing';
      await tester.pumpWidget(
        MaterialApp(
          theme: pingrTheme(Appearance({}), Brightness.dark, null),
          home: const SizedBox(),
          builder: (context, child) => CallOverlay(call: call),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Подготовка микрофона…'), findsOneWidget);
      final cancel = find.byTooltip('Завершить звонок');
      expect(cancel, findsOneWidget);
      await tester.ensureVisible(cancel);
      final tooltip = tester.widget<Tooltip>(
        find.ancestor(of: cancel, matching: find.byType(Tooltip)),
      );
      expect(tooltip.message, 'Завершить звонок');
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      call.dispose();
    },
  );

  Future<(Directory, Store, Session, List<String>)> setup() async {
    sqfliteFfiInit();
    final root = await Directory.systemTemp.createTemp('pingr-call-recovery-');
    final local = await Store.initialize(databaseFactoryFfi, root);
    final api = <String>[];
    CloudReply response(Object body) =>
        CloudReply(200, utf8.encode(jsonEncode(body)));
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
        if (url.path.endsWith('/pingr_calls')) return response([]);
        throw StateError('Unexpected API: ${url.path}');
      },
    );
    final session = Session(local)..store = store;
    session.active = await store.login('a@x.org', 'password');
    return (root, local, session, api);
  }

  test(
    'A stuck microphone times out and releases a late native stream',
    () async {
      final (root, local, session, api) = await setup();
      final pending = Completer<MediaStream>();
      var peerOpened = false;
      final call = CallController(
        session,
        mediaTimeout: const Duration(milliseconds: 25),
        openMicrophone: (_) => pending.future,
        openPeer: (_) async {
          peerOpened = true;
          throw StateError('Not expected');
        },
      );
      await expectLater(
        call.start(3),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Микрофон не ответил'),
          ),
        ),
      );
      expect(call.state, 'idle');
      expect(call.busy, isFalse);
      final stream = _Stream();
      pending.complete(stream);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(stream.released, isTrue);
      expect(peerOpened, isFalse);
      expect(api.any((p) => p.endsWith('/pingr_call_start')), isFalse);
      call.dispose();
      session.dispose();
      await local.db.close();
      await root.delete(recursive: true);
    },
  );

  test(
    'Cancelling preparation prevents a late microphone from starting a call',
    () async {
      final (root, local, session, api) = await setup();
      final pending = Completer<MediaStream>(), opened = Completer<void>();
      final call = CallController(
        session,
        openMicrophone: (_) {
          opened.complete();
          return pending.future;
        },
      );
      final starting = call.start(3);
      await opened.future;
      expect(call.state, 'preparing');
      await call.end();
      expect(call.state, 'idle');
      expect(call.busy, isFalse);
      final stream = _Stream();
      pending.complete(stream);
      await starting;
      expect(stream.released, isTrue);
      expect(call.state, 'idle');
      expect(api.any((p) => p.endsWith('/pingr_call_start')), isFalse);
      call.dispose();
      session.dispose();
      await closeStoreAndDelete(local.db, root);
    },
  );
}
