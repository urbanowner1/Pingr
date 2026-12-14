import 'data/cloud_store.dart';

String currentScreen() => '/';
String webDestination() => '/chat/';
void showScreen(String path, {String? next, String? pack}) {}
const CloudTransport browserTransport = cloudHttp;
