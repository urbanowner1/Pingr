import 'dart:io';
import 'package:path/path.dart' as p;
import 'models.dart';

/// UI contract shared by the isolated local and authenticated cloud stores.
abstract class ChatStore {
  Directory get root;
  bool get isCloud => false;
  Future<User> register(
    String email,
    String password,
    String handle,
    String name,
    int avatar,
  );
  Future<User> login(String email, String password);
  Future<List<User>> users();
  Future<List<User>> findUsers(String query) async {
    final needle = query.trim().replaceFirst(RegExp(r'^@'), '').toLowerCase();
    return (await users())
        .where(
          (u) =>
              u.username.toLowerCase().contains(needle) ||
              u.displayName.toLowerCase().contains(needle),
        )
        .toList();
  }

  Future<int> direct(int actor, int peer);
  Future<List<Chat>> chats(int actor, String query);
  Future<List<Message>> messages(int chat, int actor);
  bool get pagedHistory => false;
  Future<List<Message>> olderMessages(int chat, int actor, int before) async =>
      [];
  Future<void> send(
    int chat,
    int actor,
    String text, {
    String? source,
    int? reply,
  });
  Future<void> react(int chat, int actor, int message, String emoji);
  Future<Map<String, dynamic>> preferences(int actor);
  Future<void> savePreferences(int actor, Map<String, dynamic> value);
  Future<File> attachment(String relative) async {
    final file = File(p.join(root.path, relative));
    if (!await file.exists()) throw const FormatException('Файл отсутствует');
    return file;
  }

  Future<void> signOut() async {}
  Future<void> heartbeat({required bool foreground, int? typingChat}) async {}
  bool peerOnline(int? actor) => false;
  bool peerTyping(int? actor, int chat) => false;
}
