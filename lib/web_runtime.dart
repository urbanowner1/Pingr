// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter
import 'dart:html' as html;
import 'dart:typed_data';

import 'data/cloud_store.dart';

String currentScreen() {
  final path = html.window.location.pathname ?? '/';
  return path.endsWith('/') ? path : '$path/';
}

String webDestination() {
  const destinations = {'/account/', '/buy/', '/downloads/'};
  final path = currentScreen();
  final next = Uri.base.queryParameters['next'];
  return destinations.contains(path) ? path : destinations.contains(next) ? next! : '/chat/';
}

void showScreen(String path, {String? next, String? pack}) {
  final location = html.window.location;
  final query = <String, String>{
    if (next != null) 'next': next,
    if (pack != null && RegExp(r'^pack_[0-9]+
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
).hasMatch(pack)) 'pack': pack,
  };
  final url = Uri(path: path, queryParameters: query.isEmpty ? null : query).toString();
  if (location.href == Uri.base.resolve(url).toString()) return;
  html.window.history.replaceState(null, '', url);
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
