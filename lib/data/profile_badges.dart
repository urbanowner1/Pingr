import 'dart:async';
import 'models.dart';

/// Badges are server assertions, not profile fields or saved client preferences.
Map<int, ProfileIdentity> parseProfileIdentities(List<int> requested, Object? result) {
  final ids = requested.toSet(), badges = <int, ProfileIdentity>{};
  if (result is! List || result.length > ids.length) return badges;
  for (final row in result) {
    if (row is! Map) continue;
    final id = row['user_id'];
    if (id is! int || !ids.contains(id)) continue;
    if (badges.containsKey(id)) {
      badges[id] = emptyProfileIdentity;
      continue;
    }
    badges[id] = parseProfileIdentity(row);
  }
  return badges;
}

Map<int, ProfileBadge> parseProfileBadges(List<int> requested, Object? result) =>
    parseProfileIdentities(requested, result).map((id, status) => MapEntry(id, status.badge));

class _Watch {
  ProfileIdentity value = emptyProfileIdentity;
  final listeners = <void Function(ProfileIdentity)>{};
}

/// Only mounted identities are queried. One batch per 100 distinct ids across
/// chat rows, profiles and search. Forget each id when its last view closes.
class ProfileBadgeDirectory {
  final Future<Object?> Function(List<int>) load;
  final Duration interval;
  ProfileBadgeDirectory(
    this.load, {
    this.interval = const Duration(minutes: 1),
  });

  final _watched = <int, _Watch>{};
  final _pending = <int>{};
  Timer? _timer;
  bool _scheduled = false, _loading = false;

  ProfileIdentity watch(int id, void Function(ProfileIdentity) listener) {
    final entry = _watched.putIfAbsent(id, _Watch.new);
    entry.listeners.add(listener);
    if (entry.listeners.length == 1) {
      _pending.add(id);
      _schedule();
    }
    _timer ??= Timer.periodic(interval, (_) {
      _pending.addAll(_watched.keys);
      _schedule();
    });
    return entry.value;
  }

  void release(int id, void Function(ProfileIdentity) listener) {
    final entry = _watched[id];
    if (entry == null ||
        !entry.listeners.remove(listener) ||
        entry.listeners.isNotEmpty)
      return;
    _watched.remove(id);
    _pending.remove(id);
    if (_watched.isEmpty) {
      _timer?.cancel();
      _timer = null;
    }
  }

  void _schedule() {
    if (_scheduled || _loading || _pending.isEmpty) return;
    _scheduled = true;
    scheduleMicrotask(() async {
      _scheduled = false;
      _loading = true;
      try {
        while (_pending.isNotEmpty) {
          final ids = _pending.take(100).toList();
          _pending.removeAll(ids);
          final entries = {for (final id in ids) id: _watched[id]};
          var badges = <int, ProfileIdentity>{};
          try {
            badges = parseProfileIdentities(ids, await load(ids));
          } catch (_) {
            // Unavailable/older server: do not infer identity or block chats.
          }
          for (final id in ids) {
            final entry = entries[id];
            if (entry != null && identical(_watched[id], entry)) {
              final next = badges[id] ?? emptyProfileIdentity;
              if (entry.value != next) {
                entry.value = next;
                for (final notify in entry.listeners.toList()) {
                  notify(next);
                }
              }
            }
          }
        }
      } finally {
        _loading = false;
        _schedule();
      }
    });
  }
}
