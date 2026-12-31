import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/data/cloud_store.dart';
import 'package:pingr/data/models.dart';
import 'package:pingr/data/profile_badges.dart';
import 'package:pingr/data/session.dart';
import 'package:pingr/data/store.dart';
import 'package:pingr/ui/home.dart';
import 'package:pingr/ui/profile_badge.dart';

class _LocalStore extends Fake implements Store {}

Map<String, Object?> person(int id, {String badge = 'none'}) => {
  'id': id,
  'email': '',
  'display_name': 'Person $id',
  'username': 'person$id',
  'avatar_path': 'preset/0',
  'badge': badge,
};

void main() {
  testWidgets('large profile renders only trusted status and fits narrow widths', (t) async {
    final raw = {...person(9, badge: 'verified'), 'display_name': 'Extremely Long Test Profile With A Long Display Name', 'is_admin_label': true, 'premium': true};
    final user = User.fromServer(raw);
    for (final width in [260.0, 320.0, 520.0]) {
      await t.pumpWidget(MaterialApp(home: Center(child: SizedBox(width: width,
        child: ProfileIdentityCard(user: user, identity: user.identity)))));
      expect(find.text('Админ'), findsOneWidget);
      expect(find.text('Premium'), findsOneWidget);
      expect(find.byIcon(Icons.verified_rounded), findsOneWidget);
      expect(find.text('@person9'), findsOneWidget);
      expect(t.takeException(), isNull);
    }
    final local = User.from(raw);
    await t.pumpWidget(MaterialApp(home: ProfileIdentityCard(user: local, identity: local.identity)));
    expect(find.text('Админ'), findsNothing);
    expect(find.text('Premium'), findsNothing);
    final scam = User.fromServer({...raw, 'badge':'scam'});
    await t.pumpWidget(MaterialApp(home: ProfileIdentityCard(user: scam, identity: scam.identity)));
    expect(find.text('SCAM'), findsOneWidget);
    expect(find.text('Админ'), findsNothing);
    expect(find.byIcon(Icons.verified_rounded), findsNothing);
  });

  test(
    'only authenticated profile rows or requested batch IDs assert a badge',
    () {
      final raw = person(9, badge: 'verified');
      expect(User.from(raw).badge, ProfileBadge.none);
      expect(User.fromServer(raw).badge, ProfileBadge.verified);
      expect(
        User.fromServer(person(9, badge: 'admin')).badge,
        ProfileBadge.none,
      );
      expect(
        parseProfileBadges(
          [9, 10, 11],
          [
            {'user_id': 9, 'badge': 'verified'},
            {'user_id': 9, 'badge': 'scam'},
            {'user_id': 300, 'badge': 'verified'},
          ],
        ),
        {9: ProfileBadge.none},
      );
    },
  );

  testWidgets(
    'screen marks batch, clear on error/removal and ignore old responses',
    (t) async {
      final first = Completer<Object?>();
      var requests = <List<int>>[], calls = 0;
      final directory = ProfileBadgeDirectory((ids) async {
        requests.add([...ids]);
        switch (++calls) {
          case 1:
            return first.future;
          case 2:
            return [
              {'user_id': 2, 'badge': 'scam'},
            ];
          case 3:
            return [];
          default:
            throw StateError('offline');
        }
      }, interval: const Duration(seconds: 10));
      Widget app(List<int> ids) => MaterialApp(
        home: Column(
          children: [
            for (final id in ids)
              ProfileBadgeSlot(directory: directory, id: id),
          ],
        ),
      );
      await t.pumpWidget(app([1, 1, 3]));
      await t.pump();
      expect(requests, [
        [1, 3],
      ]);
      await t.pumpWidget(app([2]));
      first.complete([
        {'user_id': 1, 'badge': 'verified'},
      ]);
      await t.pump();
      await t.pump();
      expect(find.byIcon(Icons.verified_rounded), findsNothing);
      expect(find.text('SCAM'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('SCAM: предупреждение о мошенничестве')),
        findsWidgets,
      );
      expect(requests, [
        [1, 3],
        [2],
      ]);
      await t.pump(const Duration(seconds: 10));
      await t.pump();
      expect(find.text('SCAM'), findsNothing);
      await t.pump(const Duration(seconds: 10));
      await t.pump();
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(minutes: 5));
      expect(calls, 4);
    },
  );

  testWidgets(
    'a signed-in chat list queries only displayed IDs and shows independent marks',
    (t) async {
      final calls = <String>[], batches = <List<int>>[];
      CloudReply reply(Object? v) =>
          CloudReply(200, utf8.encode(jsonEncode(v)));
      final cloud = CloudStore(
        const CloudConfig('https://example.supabase.co', 'example'),
        Directory('.'),
        transport: (method, uri, headers, bytes) async {
          calls.add(uri.path);
          if (uri.path == '/auth/v1/token')
            return reply({
              'access_token': 'fixture',
              'refresh_token': 'test',
              'expires_in': 3600,
              'user': {
                'id': '00000000-0000-4000-8000-000000000001',
                'email': 'fixture@example.invalid',
              },
            });
          if (uri.path.endsWith('/pingr_me')) return reply(person(1));
          if (uri.path.endsWith('/pingr_people'))
            return reply([
              person(2, badge: 'verified'),
              person(3, badge: 'scam'),
            ]);
          if (uri.path.endsWith('/pingr_chats'))
            return reply([
              for (final id in [2, 3])
                {
                  'id': 100 + id,
                  'title': 'Person $id',
                  'peer_id': id,
                  'is_self': 0,
                  'unread': 0,
                },
            ]);
          if (uri.path.endsWith('/pingr_profile_badges')) {
            expect(headers['Authorization'], 'Bearer fixture');
            final body = jsonDecode(utf8.decode(bytes!)) as Map;
            expect(body.keys, ['p_user_ids']);
            final ids = (body['p_user_ids'] as List).cast<int>();
            batches.add([...ids]);
            return reply([
              for (final id in ids)
                {
                  'user_id': id,
                  'badge': id == 2
                      ? 'verified'
                      : id == 3
                      ? 'scam'
                      : 'none',
                },
            ]);
          }
          throw StateError('Unexpected fixture request: ${uri.path}');
        },
      );
      final user = await cloud.login('fixture@example.invalid', 'fixture');
      final session = Session(_LocalStore())
        ..store = cloud
        ..active = user;
      await t.pumpWidget(
        Scope(
          session: session,
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      await t.pump();
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      await t.pump();
      expect(find.text('Person 2'), findsOneWidget);
      expect(find.text('Person 3'), findsOneWidget);
      expect(find.byIcon(Icons.verified_rounded), findsOneWidget);
      expect(find.text('SCAM'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('Подтверждённый аккаунт Pingr')),
        findsWidgets,
      );
      expect(batches.expand((ids) => ids).toSet().containsAll([2, 3]), isTrue);
      expect(calls.where((path) => path.contains('admin_')), isEmpty);
      await t.pumpWidget(const SizedBox());
      session.dispose();
    },
  );
}
