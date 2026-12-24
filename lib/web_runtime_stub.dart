import 'dart:typed_data';
import 'data/cloud_store.dart';

String currentScreen() => '/';
String webDestination() => '/chat/';
void showScreen(String path, {String? next, String? pack}) {}
const CloudTransport browserTransport = cloudHttp;

Future<Uint8List> recordingBytes(String url) => throw UnsupportedError('web only');
void downloadAttachment(String name, Uint8List bytes) => throw UnsupportedError('web only');
