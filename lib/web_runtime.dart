// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter
import 'dart:html' as html;
import 'dart:typed_data';

import 'data/cloud_store.dart';

String currentScreen() {
  final path = html.window.location.pathname ?? '/';
  return path.endsWith('/') ? path : '$path/';
}

void showScreen(String path) {
  final location = html.window.location;
  if (location.pathname == path && (location.hash ?? '').isEmpty && (location.search ?? '').isEmpty) return;
  html.window.history.replaceState(null, '', path);
}

Future<CloudReply> browserTransport(
  String method, Uri uri, Map<String, String> headers, List<int>? body,
) async {
  final xhr = html.HttpRequest()..open(method, uri.toString());
  xhr.responseType = 'arraybuffer';
  xhr.timeout = 30000;
  headers.forEach(xhr.setRequestHeader);
  final result = Future.any([
    xhr.onLoad.first.then((_) {
      final buffer = xhr.response as ByteBuffer?;
      final bytes = buffer?.asUint8List() ?? Uint8List(0);
      if (bytes.length > 12 * 1024 * 1024) {
        throw const FormatException('Ответ сервера слишком большой');
      }
      return CloudReply(xhr.status ?? 0, bytes);
    }),
    xhr.onError.first.then<CloudReply>((_) => throw const FormatException('Сервер недоступен')),
    xhr.onTimeout.first.then<CloudReply>((_) => throw const FormatException('Сервер не ответил вовремя')),
  ]);
  xhr.send(body == null ? null : Uint8List.fromList(body));
  return result;
}
