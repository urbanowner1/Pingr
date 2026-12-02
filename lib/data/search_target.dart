import 'models.dart';
import 'chat_store.dart';

enum SearchKind { father, user, chat }

class SearchTarget {
  final SearchKind kind;
  final User? user;
  final Chat? chat;
  const SearchTarget.father()
    : kind = SearchKind.father,
      user = null,
      chat = null;
  const SearchTarget.user(this.user) : kind = SearchKind.user, chat = null;
  const SearchTarget.chat(this.chat, [this.user]) : kind = SearchKind.chat;
  String get key => kind == SearchKind.father
      ? 'father'
      : kind == SearchKind.user
      ? 'user:${user!.id}'
      : 'chat:${chat!.id}';
  String get title => kind == SearchKind.father
      ? 'PingrFather'
      : kind == SearchKind.chat
      ? chat!.title
      : user!.displayName;
  bool get isBot =>
      kind == SearchKind.father || user?.isBot == true || chat?.isBot == true;
  Map<String, dynamic> toMap() => {
    'kind': kind.name,
    if (user != null)
      'user': {
        'id': user!.id,
        'email': '',
        'username': user!.username,
        'display_name': user!.displayName,
        'avatar_path': user!.avatarPath,
        'is_bot': user!.isBot,
      },
    if (chat != null)
      'chat': {
        'id': chat!.id,
        'title': chat!.title,
        'peer_id': chat!.peerId,
        'is_self': chat!.isSelf ? 1 : 0,
        'is_bot': chat!.isBot,
        'unread': 0,
      },
  };
  static SearchTarget? fromMap(dynamic value) {
    try {
      if (value is! Map) return null;
      if (value['kind'] == 'father') return const SearchTarget.father();
      final u = value['user'] is Map
          ? User.from(Map<String, Object?>.from(value['user'] as Map))
          : null;
      if (u != null && u.id <= 0) return null;
      if (value['kind'] == 'user' && u != null) return SearchTarget.user(u);
      if (value['kind'] == 'chat' && value['chat'] is Map) {
        final c = Chat.from(Map<String, Object?>.from(value['chat'] as Map));
        if (c.id > 0) return SearchTarget.chat(c, u);
      }
    } catch (_) {
      /* Ignore stale/corrupt local search metadata. */
    }
    return null;
  }
}

/// The direct RPC already returns the authoritative chat id. Opening it must
/// not depend on a second list request or on search-result metadata appearing
/// in a refreshed contacts list first.
Future<Chat> directChat(ChatStore store, int actor, User peer) async {
  final id = await store.direct(actor, peer.id);
  return Chat.from({
    'id': id,
    'title': peer.displayName,
    'is_self': actor == peer.id ? 1 : 0,
    'peer_id': peer.id,
    'is_bot': peer.isBot,
    'unread': 0,
  });
}
