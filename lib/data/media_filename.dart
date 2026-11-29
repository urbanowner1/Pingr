import 'dart:convert';
import 'package:path/path.dart' as p;

/// Storage object keys and Windows cache filenames must be bounded ASCII.
/// Encode Unicode names reversibly so the UI can still show the original name.
String storageFilename(String source) {
  var name = p.basename(source);
  final extension = p.extension(name).replaceAll(RegExp(r'[^a-zA-Z0-9.]'), '');
  final ext = extension.length <= 12 ? extension : '';
  if (RegExp(r'^[a-zA-Z0-9._-]+$').hasMatch(name) &&
      !name.startsWith('u-') &&
      !RegExp(
        r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\.|$)',
        caseSensitive: false,
      ).hasMatch(name)) {
    return name.length <= 120 ? name : '${name.substring(0, 100)}$ext';
  }
  while (utf8.encode(name).length > 140) {
    final runes = name.runes.toList();
    name = String.fromCharCodes(runes.take(runes.length - 1));
  }
  return 'u-${base64Url.encode(utf8.encode(name)).replaceAll('=', '')}$ext';
}

String attachmentName(String path) {
  final name = p.basename(path);
  if (!name.startsWith('u-')) return name;
  final encoded = name.substring(2).split('.').first;
  try {
    return utf8.decode(base64Url.decode(base64Url.normalize(encoded)));
  } on FormatException {
    return name;
  }
}
