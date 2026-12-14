import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:path/path.dart' as p;

/// Atomic per-account preferences and an outbox that survives process exits.
class PreferenceCache {
  final Directory? root;
  final _memory = <String, Map<String, dynamic>>{};
  Future<void> _writes = Future.value();
  PreferenceCache(this.root);
  File _file(String id) {
    if (!RegExp(r'^[a-zA-Z0-9-]+$').hasMatch(id))
      throw const FormatException('Invalid account id');
    return File(p.join(root!.path, 'preferences-$id.json'));
  }

  Future<Map<String, dynamic>?> _read(String id) async {
    if (root == null) return _memory[id];
    try {
      final d =
          jsonDecode(await _file(id).readAsString()) as Map<String, dynamic>;
      return d['value'] is Map && d['revision'] is int && d['pending'] is bool
          ? d
          : null;
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  Future<Map<String, dynamic>?> read(String id) async {
    await _writes;
    return _read(id);
  }

  Future<void> _change(
    String id,
    Future<Map<String, dynamic>?> Function(Map<String, dynamic>?) work,
  ) {
    final next = _writes.catchError((Object _) {}).then((_) async {
      final d = await work(await _read(id));
      if (d == null) return;
      if (root == null) {
        _memory[id] = d;
        return;
      }
      await root!.create(recursive: true);
      final file = _file(id),
          tmp = File(
            '${_file(id).path}.${Random.secure().nextInt(1 << 32)}.tmp',
          );
      try {
        await tmp.writeAsString(jsonEncode(d), flush: true);
        await tmp.rename(file.path);
      } finally {
        if (await tmp.exists()) await tmp.delete();
      }
    });
    _writes = next;
    return next;
  }

  Future<void> edit(String id, Map<String, dynamic> value) => _change(
    id,
    (old) async => {
      'value': value,
      'pending': true,
      'revision': max(
        DateTime.now().microsecondsSinceEpoch,
        ((old?['revision'] as int?) ?? 0) + 1,
      ),
    },
  );
  Future<void> synced(String id, int revision) => _change(
    id,
    (old) async => old == null || old['revision'] != revision
        ? null
        : {...old, 'pending': false},
  );
  Future<void> acceptRemote(String id, Map<String, dynamic> value) => _change(
    id,
    (old) async => old?['pending'] == true
        ? null
        : {
            'value': value,
            'pending': false,
            'revision': DateTime.now().microsecondsSinceEpoch,
          },
  );
}
