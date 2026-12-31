// Offline regression for the real consumer model and batching lifecycle.
import 'dart:async';
import '../lib/data/models.dart';
import '../lib/data/profile_badges.dart';

void check(bool value, String test) {
  if (!value) throw StateError(test);
}

Future<void> main() async {
  final raw = {
    'id': 42,
    'username': 'demo',
    'email': '',
    'display_name': 'Verified',
    'avatar_path': '',
    'badge': 'verified',
  };
  check(User.from(raw).badge == ProfileBadge.none, 'local claims rejected');
  check(
    User.fromServer(raw).badge == ProfileBadge.verified,
    'server claims parsed',
  );
  check(
    parseProfileBadges(
          [1, 2],
          [
            {'user_id': 1, 'badge': 'verified'},
            {'user_id': 1, 'badge': 'scam'},
          ],
        )[1] ==
        ProfileBadge.none,
    'ambiguous claims rejected',
  );

  final staff = {...raw, 'is_admin_label': true, 'premium': true};
  check(User.from(staff).identity == emptyProfileIdentity, 'local staff and premium are ignored');
  check(User.fromServer(staff).identity.isAdmin && User.fromServer(staff).identity.premium, 'server fields strictly parsed');
  check(!parseProfileIdentity({...staff, 'badge': 'scam'}).isAdmin, 'SCAM suppresses staff');
  check(!parseProfileIdentity({'is_admin_label': 'true', 'premium': 1}).isAdmin && !parseProfileIdentity({'premium': 1}).premium, 'non-booleans ignored');
  check(parseProfileIdentities([42], [{'user_id':42, 'badge':'verified','is_admin_label':true,'premium':true}])[42]?.isAdmin == true, 'bounded response includes staff');
  final calls = <List<int>>[], observed = <int, ProfileIdentity>{};
  final listeners = <int, void Function(ProfileIdentity)>{};
  final first = Completer<Object?>();
  final d = ProfileBadgeDirectory((ids) async {
    calls.add([...ids]);
    if (calls.length == 1) return first.future;
    return [
      for (final id in ids)
        {'user_id': id, 'badge': id.isOdd ? 'scam' : 'verified'},
    ];
  });
  for (int id = 1; id <= 201; id++) {
    final listener = listeners[id] = (badge) => observed[id] = badge;
    check(
      d.watch(id, listener) == emptyProfileIdentity,
      'no mark before response',
    );
  }
  await Future<void>.delayed(Duration.zero);
  check(calls.single.length == 100, 'first batch bounded');
  d.release(1, listeners[1]!);
  first.complete([
    for (final id in calls.first) {'user_id': id, 'badge': 'verified'},
  ]);
  await Future<void>.delayed(Duration.zero);
  check(
    calls.map((x) => x.length).join(',') == '100,100,1',
    'three bounded batches',
  );
  check(
    !observed.containsKey(1) &&
        observed[2]?.badge == ProfileBadge.verified &&
        observed[201]?.badge == ProfileBadge.scam,
    'late response scoped per mounted id',
  );
  for (final entry in listeners.entries) {
    d.release(entry.key, entry.value);
  }

  int n = 0;
  final at = <ProfileIdentity>[], changes = Completer<void>();
  final d2 = ProfileBadgeDirectory((ids) async {
    n++;
    if (n == 1)
      return [
        {'user_id': 42, 'badge': 'scam'},
      ];
    if (n == 2) throw StateError('offline');
    return [];
  }, interval: const Duration(milliseconds: 5));
  void listener(ProfileIdentity b) {
    at.add(b);
    if (at.length == 2) changes.complete();
  }

  d2.watch(42, listener);
  await changes.future.timeout(const Duration(seconds: 2));
  check(
    at.first.badge == ProfileBadge.scam && at.last == emptyProfileIdentity,
    'failure clears previous mark',
  );
  d2.release(42, listener);
  print(
    'PASS: source trust, strict parsing, batching, delayed replies, error clearing & unsubscribe',
  );
}
