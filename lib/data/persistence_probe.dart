import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'models.dart';
import 'saved_sessions.dart';
import 'preference_cache.dart';

/// Native installer smoke test. Uses only a separate synthetic account/key and
/// never contacts the server or reads actual account credentials.
Future<void> persistenceProbe(String mode) async {
  final result = Platform.environment['PINGR_PERSISTENCE_PROBE_RESULT'];
  if (result == null || !['write', 'read'].contains(mode))
    throw const FormatException('Invalid persistence probe');
  final root = Directory(
    p.join((await getApplicationSupportDirectory()).path, 'persistence-probe'),
  );
  final sessions = SavedSessions(
    const SystemCredentialVault(),
    'https://persistence-check.invalid',
  );
  final cache = PreferenceCache(root);
  const id = '00000000-0000-4000-8000-000000000099';
  if (mode == 'write') {
    await sessions.remember(
      id,
      'synthetic-upgrade-marker-not-a-real-token',
      User.from({
        'id': 99999,
        'email': 'probe@example.invalid',
        'username': 'probe',
        'display_name': 'Probe',
        'avatar_path': 'preset/0',
      }),
    );
    await cache.edit(id, {'mode': 'black', 'font': 23});
  } else {
    final account = await sessions.current();
    final doc = await cache.read(id);
    if (account?.user.id != 99999 ||
        account?.refreshToken != 'synthetic-upgrade-marker-not-a-real-token' ||
        doc?['value']['font'] != 23 ||
        doc?['value']['mode'] != 'black')
      throw StateError(
        'Native account/settings storage did not survive reinstall',
      );
    await sessions.forget(id);
    if (await root.exists()) await root.delete(recursive: true);
  }
  await File(
    result,
  ).writeAsString(jsonEncode({'ok': true, 'mode': mode}), flush: true);
}
