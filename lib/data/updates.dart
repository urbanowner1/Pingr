import 'dart:convert';
import 'dart:io';
import 'package:cryptography/cryptography.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../app_info.dart';

class ReleaseUpdate {
  final int build;
  final String notes, url, name, digest;
  ReleaseUpdate(this.build, this.notes, this.url, this.name, this.digest);
  bool get available => build > pingrBuild;
}

class UpdateService {
  static const api =
      'https://api.github.com/repos/urbanowner1/Pingr/releases/latest';
  Future<ReleaseUpdate> check() async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await client.getUrl(Uri.parse(api));
      req.headers.set('User-Agent', 'Pingr/$pingrVersion');
      final reply = await req.close().timeout(const Duration(seconds: 30));
      if (reply.statusCode != 200)
        throw const FormatException('Не удалось проверить обновления');
      final text = await utf8.decoder.bind(reply).join();
      final json = jsonDecode(text) as Map;
      final notes = json['body'] as String? ?? '';
      final build = int.tryParse(
        RegExp(
              r'сборка\s+(\d+)',
              caseSensitive: false,
            ).firstMatch(notes)?.group(1) ??
            '',
      );
      if (build == null)
        throw const FormatException('В выпуске нет номера сборки');
      final name = Platform.isAndroid
          ? 'Pingr-Android-arm64.apk'
          : 'Pingr-Setup.exe';
      final asset = (json['assets'] as List)
          .cast<Map>()
          .where((a) => a['name'] == name && a['state'] == 'uploaded')
          .firstOrNull;
      if (asset == null)
        throw const FormatException(
          'Сборка для этой платформы ещё не опубликована',
        );
      final url = Uri.parse(asset['browser_download_url'] as String);
      if (url.scheme != 'https' ||
          url.host != 'github.com' ||
          !url.path.startsWith('/urbanowner1/Pingr/releases/download/'))
        throw const FormatException('Неверный адрес обновления');
      final digest = asset['digest'] as String? ?? '';
      if (!RegExp(r'^sha256:[a-f0-9]{64}$').hasMatch(digest))
        throw const FormatException('У выпуска нет проверочной суммы SHA-256');
      return ReleaseUpdate(
        build,
        notes,
        url.toString(),
        name,
        digest.substring(7),
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<File> download(
    ReleaseUpdate update,
    void Function(double) progress,
  ) async {
    if (!update.available)
      throw const FormatException('Уже установлена последняя сборка');
    final dir = await getTemporaryDirectory(),
        client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
    final partial = File(p.join(dir.path, 'pingr-update-${update.build}.part'));
    IOSink? sink;
    try {
      final req = await client.getUrl(Uri.parse(update.url));
      req.headers.set('User-Agent', 'Pingr');
      final reply = await req.close().timeout(const Duration(seconds: 40));
      if (reply.statusCode != 200)
        throw const FormatException('Не удалось скачать установщик');
      if (reply.contentLength > 250 * 1024 * 1024)
        throw const FormatException('Установщик превышает допустимый размер');
      sink = partial.openWrite();
      var received = 0;
      await for (final bytes in reply.timeout(const Duration(seconds: 40))) {
        received += bytes.length;
        if (received > 250 * 1024 * 1024)
          throw const FormatException('Установщик превышает допустимый размер');
        sink.add(bytes);
        if (reply.contentLength > 0) progress(received / reply.contentLength);
      }
      await sink.close();
      sink = null;
      final hashSink = Sha256().newHashSink();
      await for (final chunk in partial.openRead()) {
        hashSink.add(chunk);
      }
      hashSink.close();
      final hash = await hashSink.hash();
      final hex = hash.bytes
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      if (hex != update.digest)
        throw const FormatException(
          'Контрольная сумма не совпала. Установка отменена',
        );
      final target = File(
        p.join(dir.path, 'Pingr-${update.build}${p.extension(update.name)}'),
      );
      if (await target.exists()) await target.delete();
      return await partial.rename(target.path);
    } finally {
      await sink?.close();
      if (await partial.exists()) await partial.delete();
      client.close(force: true);
    }
  }

  Future<void> install(File file) async {
    if (Platform.isWindows) {
      await Process.start(file.path, [], mode: ProcessStartMode.detached);
    } else {
      final result = await OpenFilex.open(file.path);
      if (result.type != ResultType.done) throw FormatException(result.message);
    }
  }
}
