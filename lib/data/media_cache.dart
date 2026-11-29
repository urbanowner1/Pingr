import 'dart:io';
import 'package:path/path.dart' as p;
import 'chat_store.dart';

class CacheInfo {
  final int bytes, files;
  const CacheInfo(this.bytes, this.files);
}

class MediaCache {
  final ChatStore store;
  final int actor;
  MediaCache(this.store, this.actor);
  Directory? get directory =>
      store.isCloud ? Directory(p.join(store.root.path, '$actor')) : null;
  Future<List<File>> _files() async {
    final dir = directory;
    if (dir == null || !await dir.exists()) return [];
    return [
      await for (final entry in dir.list(recursive: true, followLinks: false))
        if (entry is File) entry,
    ];
  }

  Future<CacheInfo> info() async {
    final files = await _files();
    var bytes = 0;
    for (final f in files) {
      try {
        bytes += await f.length();
      } on FileSystemException {}
    }
    return CacheInfo(bytes, files.length);
  }

  Future<int> clear({int? limitBytes}) async {
    final files = await _files();
    final stats = <File, FileStat>{};
    var bytes = 0, removed = 0;
    for (final f in files) {
      try {
        final st = await f.stat();
        stats[f] = st;
        bytes += st.size;
      } on FileSystemException {}
    }
    files.sort(
      (a, b) => (stats[a]?.modified ?? DateTime.now()).compareTo(
        stats[b]?.modified ?? DateTime.now(),
      ),
    );
    for (final file in files) {
      if (limitBytes != null && bytes <= limitBytes) break;
      try {
        await file.delete();
        bytes -= stats[file]?.size ?? 0;
        removed++;
      } on FileSystemException {}
    }
    return removed;
  }
}
