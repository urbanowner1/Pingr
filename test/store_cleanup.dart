import 'dart:io';

/// Closes the sqflite database and removes the temp directory.
///
/// sqflite_common_ffi runs queries in a worker isolate: after `close()` the
/// file handle may survive for a few milliseconds, so a single `delete` on
/// Windows fails with PathAccessException (errno 32). Retry with short pauses.
Future<void> closeStoreAndDelete(Object? db, Directory root) async {
  try {
    if (db != null) {
      // ignore: avoid_dynamic_calls
      await (db as dynamic).close();
    }
  } catch (_) {
    // Already closed: nothing to release.
  }
  // Pending writes may still hold the file: give the event loop room first.
  for (var attempt = 0; attempt < 30; attempt++) {
    try {
      if (await root.exists()) await root.delete(recursive: true);
      if (!await root.exists()) return;
    } on FileSystemException {
      // File handle still alive in the sqflite isolate; retry shortly.
    }
    await Future<void>.delayed(Duration(milliseconds: 25 * (attempt + 1)));
  }
}
