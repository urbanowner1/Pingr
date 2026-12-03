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
    InlineKeyboard? keyboard,
  });

  /// Submits an inline-keyboard callback to the bot behind [chat].
  /// The button caption is not echoed into the history; the store returns the
  /// most relevant bot message id when the backend reports it, so the UI can
  /// keep the press spinner on the right bubble.
  Future<int?> callback(int chat, int actor, int message, String data) =>
      Future.error(const FormatException('Боты с кнопками не поддерживаются'));
  Future<void> editMessage(int chat, int actor, int message, String text) =>
      Future.error(const FormatException('Обновите сервер для редактирования'));
  Future<void> deleteMessage(
    int chat,
    int actor,
    int message, {
    bool everyone = false,
  }) => Future.error(const FormatException('Обновите сервер для удаления'));
  Future<void> pinMessage(int chat, int actor, int message, bool pinned) =>
      Future.error(const FormatException('Обновите сервер для закрепления'));
  Future<List<Message>> pinnedMessages(int chat, int actor) async =>
      (await messages(
        chat,
        actor,
      )).where((m) => m.pinned && !m.deleted && !m.hidden).toList();
  Future<List<Message>> mediaMessages(int chat, int actor) async {
    var page = await messages(chat, actor);
    final result = <Message>[];
    while (true) {
      result.addAll(
        page.where(
          (m) =>
              !m.deleted &&
              !m.hidden &&
              (m.mediaPath != null ||
                  RegExp(r'https?://[^\s]+').hasMatch(m.text)),
        ),
      );
      if (!pagedHistory || page.length < 200) break;
      page = await olderMessages(chat, actor, page.last.id);
    }
    return result;
  }

  Future<void> react(int chat, int actor, int message, String emoji);
  Future<Map<String, dynamic>> preferences(int actor);
  Future<void> savePreferences(int actor, Map<String, dynamic> value);
  Future<File?> cachedAttachment(String relative) async {
    final file = File(p.join(root.path, relative));
    return await file.exists() ? file : null;
  }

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
