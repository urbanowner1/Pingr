typedef RowData = Map<String, Object?>;

class User {
  final int id;
  final bool isBot;
  final String email, username, displayName, avatarPath;
  User.from(RowData r)
    : isBot = r['is_bot'] == true || r['is_bot'] == 1,
      id = r['id'] as int,
      email = r['email'] as String,
      username = r['username'] as String,
      displayName = r['display_name'] as String,
      avatarPath = r['avatar_path'] as String;
}

class Chat {
  final int id;
  final String title, preview;
  final bool isSelf, isBot;
  final int? peerId;
  final int unread;
  Chat.from(RowData r)
    : isBot = r['is_bot'] == true || r['is_bot'] == 1,
      id = r['id'] as int,
      title = r['title'] as String,
      preview = (r['preview'] as String?) ?? '',
      isSelf = r['is_self'] == 1,
      peerId = r['peer_id'] as int?,
      unread = r['unread'] as int;
}

class Message {
  final int id, chatId, senderId, timestamp;
  final int? replyId;
  final String text;
  final String? mediaPath, quote;
  final bool isRead, deleted, hidden, pinned;
  final int? editedAt;
  final List<String> reactions;
  Message.from(RowData r)
    : id = r['id'] as int,
      chatId = r['chat_id'] as int,
      senderId = r['sender_id'] as int,
      timestamp = r['timestamp'] as int,
      text = r['text'] as String,
      mediaPath = r['media_path'] as String?,
      replyId = r['reply_id'] as int?,
      quote = r['quote'] as String?,
      isRead = r['is_read'] == 1,
      deleted = r['deleted'] == 1,
      hidden = r['hidden'] == 1,
      pinned = r['pinned'] == 1,
      editedAt = r['edited_at'] as int?,
      reactions = (r['reactions'] as String?)?.split('|') ?? [];
}
