import 'dart:convert';

enum ProfileBadge { none, verified, scam }

ProfileBadge parseProfileBadge(Object? raw) => switch (raw) {
  'verified' => ProfileBadge.verified,
  'scam' => ProfileBadge.scam,
  _ => ProfileBadge.none,
};

/// Public cosmetic assertions only (never authorization).
typedef ProfileIdentity = ({ProfileBadge badge, bool isAdmin, bool premium});
const emptyProfileIdentity = (badge: ProfileBadge.none, isAdmin: false, premium: false);

ProfileIdentity parseProfileIdentity(Map value) {
  final badge = parseProfileBadge(value['badge']);
  return (
    badge: badge,
    isAdmin: badge != ProfileBadge.scam && value['is_admin_label'] == true,
    premium: value['premium'] == true,
  );
}

typedef RowData = Map<String, Object?>;

/// One button of an inline keyboard under a bot message.
///
/// Telegram-like model: [text] is the visible caption, exactly one of
/// [callback] and [url] is set. Callback buttons never post the caption to the
/// chat, they submit [callback] to the bot; URL buttons open [url] externally.
class InlineButton {
  final String text;
  final String? callback, url;
  const InlineButton({required this.text, this.callback, this.url})
    : assert(
        (callback == null) != (url == null),
        'Кнопка должна иметь либо callback, либо url',
      );
  bool get isUrl => url != null;
  Map<String, Object?> toJson() => {
    'text': text,
    if (callback != null) 'callback': callback,
    if (url != null) 'url': url,
  };
  static InlineButton? parse(Object? value) {
    if (value is! Map) return null;
    final text = value['text'];
    final callback = value['callback'];
    final url = value['url'];
    if (text is! String || text.trim().isEmpty || text.length > 64)
      return null;
    final hasCallback = callback is String && callback.isNotEmpty;
    final hasUrl = url is String && url.isNotEmpty;
    if (hasCallback == hasUrl) return null;
    if (hasCallback && (callback.length > 128)) return null;
    if (hasUrl &&
        !RegExp(
          r'^https?://[^\s]+$',
          caseSensitive: false,
        ).hasMatch(url))
      return null;
    return InlineButton(
      text: text,
      callback: hasCallback ? callback : null,
      url: hasUrl ? url : null,
    );
  }
}

/// Inline keyboard layout: rows of buttons, Telegram-style `[[a, b], [c]]`.
/// A row cannot be empty, a keyboard cannot be empty and holds up to 8 rows.
class InlineKeyboard {
  static const maxRows = 8, maxPerRow = 4, maxPayload = 4096;
  final List<List<InlineButton>> rows;
  const InlineKeyboard(this.rows);
  bool get isEmpty => rows.every((r) => r.isEmpty);
  bool get isNotEmpty => !isEmpty;
  Map<String, Object?> toJson() => {
    'rows': [
      for (final row in rows) [for (final b in row) b.toJson()],
    ],
  };
  String encode() => jsonEncode(toJson());

  static InlineKeyboard? parse(Object? value) {
    List rows;
    if (value is String) {
      if (value.trim().isEmpty || value.length > maxPayload) return null;
      try {
        final decoded = jsonDecode(value);
        if (decoded is! List) return null;
        rows = decoded;
      } on FormatException {
        return null;
      }
    } else if (value is List) {
      rows = value;
    } else {
      return null;
    }
    if (rows.isEmpty || rows.length > maxRows) return null;
    final parsed = <List<InlineButton>>[];
    for (final raw in rows) {
      if (raw is! List || raw.isEmpty || raw.length > maxPerRow) return null;
      final row = <InlineButton>[];
      for (final item in raw) {
        final button = InlineButton.parse(item);
        if (button == null) return null;
        row.add(button);
      }
      parsed.add(row);
    }
    return InlineKeyboard(parsed);
  }
}

class User {
  final int id;
  final bool isBot;
  final String email, username, displayName, avatarPath;
  final ProfileIdentity identity;
  ProfileBadge get badge => identity.badge;
  // Saved or local rows cannot assert these public labels.
  User.fromServer(RowData r) : this._(r, parseProfileIdentity(r));
  User.from(RowData r) : this._(r, emptyProfileIdentity);
  User._(RowData r, this.identity)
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
  /// Inline keyboard attached to a bot message, `null` for plain messages.
  final InlineKeyboard? keyboard;
  /// Set by the store after a callback press to track the spinner/progress;
  /// never persisted.
  final String? pendingCallback;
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
      reactions = (r['reactions'] as String?)?.split('|') ?? [],
      keyboard = InlineKeyboard.parse(r['reply_markup']),
      pendingCallback = r['pending_callback'] as String?;
  Message copyWith({InlineKeyboard? keyboard, String? pendingCallback}) =>
      Message._(
        id: id,
        chatId: chatId,
        senderId: senderId,
        timestamp: timestamp,
        replyId: replyId,
        text: text,
        mediaPath: mediaPath,
        quote: quote,
        isRead: isRead,
        deleted: deleted,
        hidden: hidden,
        pinned: pinned,
        editedAt: editedAt,
        reactions: reactions,
        keyboard: keyboard ?? this.keyboard,
        pendingCallback: pendingCallback ?? this.pendingCallback,
      );
  Message._({
    required this.id,
    required this.chatId,
    required this.senderId,
    required this.timestamp,
    required this.replyId,
    required this.text,
    required this.mediaPath,
    required this.quote,
    required this.isRead,
    required this.deleted,
    required this.hidden,
    required this.pinned,
    required this.editedAt,
    required this.reactions,
    required this.keyboard,
    required this.pendingCallback,
  });
}
