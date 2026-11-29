import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'models.dart';

abstract class CredentialVault {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class SystemCredentialVault implements CredentialVault {
  final FlutterSecureStorage storage;
  const SystemCredentialVault({this.storage = const FlutterSecureStorage()});
  @override
  Future<String?> read(String key) => storage.read(key: key);
  @override
  Future<void> write(String key, String value) =>
      storage.write(key: key, value: value);
  @override
  Future<void> delete(String key) => storage.delete(key: key);
}

Map<String, Object?> userJson(User u) => {
  'id': u.id,
  'email': u.email,
  'username': u.username,
  'display_name': u.displayName,
  'avatar_path': u.avatarPath,
};

class SavedAccount {
  final String authId, refreshToken;
  final User user;
  SavedAccount(this.authId, this.refreshToken, this.user);
}

/// Only refresh credentials are stored, never passwords or access tokens.
class SavedSessions {
  final CredentialVault vault;
  final String prefix;
  Future<void> _writes = Future.value();
  SavedSessions(this.vault, String url)
    : prefix = 'pingr.sessions.v1.${Uri.parse(url).host}';
  Future<T> _serial<T>(Future<T> Function() work) {
    final next = _writes.catchError((Object _) {}).then((_) => work());
    _writes = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }

  Future<List<String>> _ids() async {
    final text = await vault.read('$prefix.index');
    if (text == null) return [];
    try {
      return (jsonDecode(text) as List).whereType<String>().toList();
    } catch (_) {
      return [];
    }
  }

  Future<SavedAccount?> _entry(String id) async {
    final raw = await vault.read('$prefix.account.$id');
    if (raw == null) return null;
    try {
      final d = jsonDecode(raw) as Map;
      if (d['authId'] != id || (d['refresh'] as String).isEmpty) return null;
      return SavedAccount(
        id,
        d['refresh'] as String,
        User.from(Map<String, Object?>.from(d['profile'] as Map)),
      );
    } catch (_) {
      return null;
    }
  }

  Future<List<SavedAccount>> accounts() async {
    await _writes;
    final result = <SavedAccount>[];
    for (final id in await _ids()) {
      final a = await _entry(id);
      if (a != null) result.add(a);
    }
    return result;
  }

  Future<SavedAccount?> current({int? actor}) async {
    await _writes;
    if (actor != null) {
      for (final a in await accounts()) {
        if (a.user.id == actor) return a;
      }
      return null;
    }
    final id = await vault.read('$prefix.active');
    return id == null ? null : _entry(id);
  }

  Future<void> remember(String id, String refresh, User user) =>
      _serial(() async {
        final ids = await _ids();
        await vault.write(
          '$prefix.account.$id',
          jsonEncode({
            'authId': id,
            'refresh': refresh,
            'profile': userJson(user),
          }),
        );
        if (!ids.contains(id)) ids.add(id);
        await vault.write('$prefix.index', jsonEncode(ids));
        await vault.write('$prefix.active', id);
      });
  Future<void> select(String id) =>
      _serial(() => vault.write('$prefix.active', id));
  Future<void> forget(String id) => _serial(() async {
    await vault.delete('$prefix.account.$id');
    final ids = (await _ids())..remove(id);
    if (ids.isEmpty) {
      await vault.delete('$prefix.index');
    } else {
      await vault.write('$prefix.index', jsonEncode(ids));
    }
    if (await vault.read('$prefix.active') == id)
      await vault.delete('$prefix.active');
  });
}
