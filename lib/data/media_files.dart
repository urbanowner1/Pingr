import 'dart:io';
import 'package:file/memory.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

// Browser files live only for this tab, including unsent voice drafts.
final _memory = MemoryFileSystem();

File mediaFile(String path) => kIsWeb ? _memory.file(path) : File(path);

Directory mediaDirectory(String path) =>
    kIsWeb ? _memory.directory(path) : Directory(path);

Future<File> stageMedia(String name, List<int> bytes) async {
  final safeName = p.basename(name.replaceAll('\\', '/'));
  if (safeName.isEmpty || safeName == '.' || safeName == '..') {
    throw const FormatException('Некорректное имя файла');
  }
  final folder = await _memory.systemTempDirectory.createTemp('pingr-');
  return folder.childFile(safeName).writeAsBytes(bytes);
}

ImageProvider mediaImage(File file) =>
    kIsWeb ? MemoryImage(file.readAsBytesSync()) : FileImage(file);
