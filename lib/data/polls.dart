import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'cloud_store.dart';
import 'models.dart';

/// One answer option with the live tally computed by the server.
class PollOption {
  final int index;
  final String text;
  final int votes;
  final bool mine;
  final List<int> voters;

  const PollOption({
    required this.index,
    required this.text,
    required this.votes,
    required this.mine,
    required this.voters,
  });

  factory PollOption.from(Object? raw) {
    final row = Map<String, Object?>.from(raw! as Map);
    return PollOption(
      index: _int(row['index']),
      text: (row['text'] ?? '').toString(),
      votes: _int(row['votes']),
      mine: row['mine'] == true,
      voters: [
        for (final v in (row['voters'] as List?) ?? const []) _int(v),
      ],
    );
  }
}

/// A poll attached to one chat message together with the current user's state.
class Poll {
  final int id;
  final int chat;
  final int? message;
  final int author;
  final String question;
  final List<PollOption> options;
  final bool multiple;
  final bool anonymous;
  final bool closed;
  final int voters;
  final List<int> mine;
  final DateTime? createdAt;

  const Poll({
    required this.id,
    required this.chat,
    required this.message,
    required this.author,
    required this.question,
    required this.options,
    required this.multiple,
    required this.anonymous,
    required this.closed,
    required this.voters,
    required this.mine,
    required this.createdAt,
  });

  factory Poll.from(Object? raw) {
    final row = Map<String, Object?>.from(raw! as Map);
    return Poll(
      id: _int(row['id']),
      chat: _int(row['chat']),
      message: row['message'] == null ? null : _int(row['message']),
      author: _int(row['author']),
      question: (row['question'] ?? '').toString(),
      options: [
        for (final o in (row['options'] as List?) ?? const [])
          PollOption.from(o),
      ],
      multiple: row['multiple'] == true,
      anonymous: row['anonymous'] == true,
      closed: row['closed'] == true,
      voters: _int(row['voters']),
      mine: [for (final v in (row['mine'] as List?) ?? const []) _int(v)],
      createdAt: DateTime.tryParse('${row['created_at']}')?.toLocal(),
    );
  }

  int get totalVotes {
    var sum = 0;
    for (final o in options) {
      sum += o.votes;
    }
    return sum;
  }

  bool get hasVoted => mine.isNotEmpty;

  double share(PollOption option) {
    final total = totalVotes;
    if (total <= 0) return 0;
    return option.votes / total;
  }

  Poll copyWith({List<PollOption>? options, bool? closed}) => Poll(
    id: id,
    chat: chat,
    message: message,
    author: author,
    question: question,
    options: options ?? this.options,
    multiple: multiple,
    anonymous: anonymous,
    closed: closed ?? this.closed,
    voters: voters,
    mine: mine,
    createdAt: createdAt,
  );

  /// Optimistic local patch used while the server round-trip is in flight.
  Poll withMyVote(int option, {required bool select}) {
    final next = <PollOption>[];
    for (final o in options) {
      if (o.index != option) {
        next.add(o);
        continue;
      }
      final wasMine = o.mine;
      final delta = switch ((wasMine, select)) {
        (true, false) => -1,
        (false, true) => 1,
        _ => 0,
      };
      next.add(
        PollOption(
          index: o.index,
          text: o.text,
          votes: (o.votes + delta).clamp(0, 1 << 30),
          mine: select,
          voters: o.voters,
        ),
      );
    }
    final mineNext = {...mine};
    if (select) {
      if (!multiple) mineNext.clear();
      mineNext.add(option);
    } else {
      mineNext.remove(option);
    }
    return Poll(
      id: id,
      chat: chat,
      message: message,
      author: author,
      question: question,
      options: next,
      multiple: multiple,
      anonymous: anonymous,
      closed: closed,
      voters: voters,
      mine: mineNext.toList()..sort(),
      createdAt: createdAt,
    );
  }
}

int _int(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse('$value') ?? 0;
}

/// Reads and mutates polls for one account, and keeps them live.
///
/// The transport is the same PostgREST surface the rest of the app uses
/// (`pingr_poll_*` RPC), while realtime updates arrive over the Supabase
/// Realtime WebSocket as `postgres_changes` events on `poll_votes` / `polls`.
/// Because those tables live in the private schema, the socket is only used as
/// an invalidation signal: a change makes affected polls refetch through RPC,
/// which keeps row-level authorization in one place.
class PollController extends ChangeNotifier {
  PollController(this.cloud, {this.onMessage}) {
    cloud.addSessionListener(_reset);
  }

  final CloudStore cloud;

  /// Called when a new poll message must be inserted into the chat list.
  final void Function(int chat, int message)? onMessage;

  final Map<int, Poll> _polls = {};
  final Map<int, List<Poll>> _byChat = {};
  final Set<int> _busy = {};
  final Map<int, Timer> _debounce = {};
  final Set<int> _pendingChats = {};
  StreamSubscription<String>? _socket;
  Timer? _reconnect;
  int _retry = 0;
  bool _disposed = false;

  bool isBusy(int poll) => _busy.contains(poll);
  Poll? poll(int id) => _polls[id];
  List<Poll> chatPolls(int chat) =>
      List<Poll>.unmodifiable(_byChat[chat] ?? const <Poll>[]);

  /// The poll attached to message [message], if the cache has one.
  Poll? pollForMessage(int message) =>
      _polls.values.where((p) => p.message == message).firstOrNull;

  void _reset() {
    _polls.clear();
    _byChat.clear();
    _pendingChats.clear();
    _teardownSocket();
    if (cloud.signedIn) {
      unawaited(_connect());
    }
    notifyListeners();
  }

  /// Loads every poll of [chat] and merges it into the cache.
  Future<void> load(int chat) async {
    if (!cloud.signedIn) return;
    _pendingChats.add(chat);
    try {
      final raw = await cloud.rpc('polls', {'p_chat': chat});
      _mergeChat(chat, raw);
    } finally {
      _pendingChats.remove(chat);
    }
  }

  void _mergeChat(int chat, Object? raw) {
    final list = <Poll>[];
    for (final item in (raw as List?) ?? const []) {
      final p = Poll.from(item);
      _polls[p.id] = p;
      list.add(p);
    }
    _byChat[chat] = list;
    notifyListeners();
  }

  Future<void> _refresh(int poll) async {
    if (!cloud.signedIn) return;
    final raw = await cloud.rpc('poll_get', {'p_poll': poll});
    if (raw == null) return;
    final next = Poll.from(raw);
    _polls[poll] = next;
    final list = _byChat[next.chat];
    if (list != null) {
      final idx = list.indexWhere((p) => p.id == poll);
      if (idx >= 0) {
        list[idx] = next;
      } else {
        list.add(next);
      }
    }
    notifyListeners();
  }

  /// Publishes a poll. Returns the created poll id, or null on failure.
  Future<Poll?> create({
    required int chat,
    required String question,
    required List<String> options,
    bool multiple = false,
    bool anonymous = false,
  }) async {
    if (!cloud.signedIn) return null;
    final raw = await cloud.rpc('poll_create', {
      'p_chat': chat,
      'p_nonce': _nonce(),
      'p_question': question.trim(),
      'p_options': options.map((e) => e.trim()).where((e) => e.isNotEmpty).toList(),
      'p_multiple': multiple,
      'p_anonymous': anonymous,
    });
    final row = Map<String, Object?>.from(raw! as Map);
    final id = _int(row['poll']);
    final message = _int(row['message']);
    if (row['existing'] != true) {
      onMessage?.call(chat, message);
    }
    await _refresh(id);
    return _polls[id];
  }

  /// Votes for [option]; applying the optimistic patch first keeps the bar
  /// responsive on a slow link.
  Future<void> vote(int pollId, int option) async {
    final current = _polls[pollId];
    if (current == null || current.closed) return;
    final already = current.options.any((o) => o.index == option && o.mine);
    if (current.multiple && already) {
      await retractOption(pollId, option);
      return;
    }
    _polls[pollId] = current.withMyVote(option, select: true);
    _replaceInChat(_polls[pollId]!);
    notifyListeners();
    try {
      await cloud.rpc('poll_vote', {
        'p_poll': pollId,
        'p_option': option,
      });
    } catch (_) {
      _polls[pollId] = current;
      _replaceInChat(current);
      notifyListeners();
      rethrow;
    }
    await _refresh(pollId);
  }

  /// Retracts a single option (or the whole vote in single-choice polls).
  Future<void> retractOption(int pollId, int option) async {
    final current = _polls[pollId];
    if (current == null || current.closed) return;
    _polls[pollId] = current.withMyVote(option, select: false);
    _replaceInChat(_polls[pollId]!);
    notifyListeners();
    try {
      await cloud.rpc('poll_retract', {
        'p_poll': pollId,
        if (current.multiple) 'p_option': option,
      });
    } catch (_) {
      _polls[pollId] = current;
      _replaceInChat(current);
      notifyListeners();
      rethrow;
    }
    await _refresh(pollId);
  }

  Future<void> close(int pollId) async {
    final current = _polls[pollId];
    if (current == null) return;
    _polls[pollId] = current.copyWith(closed: true);
    _replaceInChat(_polls[pollId]!);
    notifyListeners();
    await cloud.rpc('poll_close', {'p_poll': pollId});
    await _refresh(pollId);
  }

  Future<void> delete(int pollId) async {
    await cloud.rpc('poll_delete', {'p_poll': pollId});
    final removed = _polls.remove(pollId);
    if (removed != null) {
      final list = _byChat[removed.chat];
      list?.removeWhere((p) => p.id == pollId);
    }
    notifyListeners();
  }

  void _replaceInChat(Poll poll) {
    final list = _byChat[poll.chat];
    if (list == null) return;
    final idx = list.indexWhere((p) => p.id == poll.id);
    if (idx >= 0) {
      list[idx] = poll;
    } else {
      list.add(poll);
    }
  }

  // ── Realtime ──────────────────────────────────────────────────────────
  //
  // Supabase Realtime speaks Phoenix channels over a raw WebSocket. We join
  // `realtime:*` and listen to `postgres_changes` for `polls` and `poll_votes`;
  // Postgres broadcast for private-schema tables is enabled by the matching
  // publication in migration 008, and the payload only names the affected poll
  // (it is public-ish metadata), so no row data leaks to other users.
  Future<void> _connect() async {
    if (_disposed) return;
    final url = cloud.realtimeUrl;
    if (url == null) return;
    try {
      _socket = await cloud.realtime(
        onMessage: _onSocketMessage,
        onReady: _joinChannels,
      );
    } catch (_) {
      _scheduleReconnect();
    }
  }

  void _joinChannels(StreamSink<String> sink) {
    _retry = 0;
    final token = cloud.accessToken;
    final join = jsonEncode({
      'topic': 'realtime:pingr',
      'event': 'phx_join',
      'payload': {
        'config': {
          'broadcast': {'self': false},
          'presence': {'key': ''},
          'postgres_changes': [
            {'event': '*', 'schema': 'pingr_private', 'table': 'polls'},
            {'event': '*', 'schema': 'pingr_private', 'table': 'poll_votes'},
          ],
        },
        'access_token': token,
      },
      'ref': 'join',
    });
    sink.add(join);
    // Keep the socket alive past the server's idle timeout.
    Timer.periodic(const Duration(seconds: 25), (t) {
      if (_disposed || _socket == null) {
        t.cancel();
        return;
      }
      sink.add(
        jsonEncode({
          'topic': 'phoenix',
          'event': 'heartbeat',
          'payload': <String, Object?>{},
          'ref': 'hb',
        }),
      );
    });
  }

  void _onSocketMessage(String raw) {
    Map<String, Object?> frame;
    try {
      frame = Map<String, Object?>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return;
    }
    switch (frame['event']) {
      case 'postgres_changes':
      case 'INSERT':
      case 'UPDATE':
      case 'DELETE':
        _invalidate(frame['payload']);
      case 'phx_reply':
        final payload = frame['payload'];
        if (payload is Map && payload['status'] == 'error') {
          _scheduleReconnect();
        }
    }
  }

  /// Collapses bursts of vote events into one refetch per poll.
  void _invalidate(Object? payload) {
    final map = payload is Map ? Map<String, Object?>.from(payload) : const {};
    final record = map['record'] ?? map['old_record'];
    if (record is! Map) {
      for (final chat in _pendingChats.isEmpty ? _byChat.keys : _pendingChats) {
        unawaited(load(chat));
      }
      return;
    }
    final row = Map<String, Object?>.from(record);
    final id = _int(row['poll_id'] ?? row['id']);
    if (id <= 0) return;
    _debounce[id]?.cancel();
    _debounce[id] = Timer(const Duration(milliseconds: 180), () {
      _debounce.remove(id);
      _refresh(id).catchError((_) {});
    });
  }

  void _scheduleReconnect() {
    _teardownSocket();
    if (_disposed) return;
    _retry = (_retry + 1).clamp(1, 8);
    final delay = Duration(seconds: 1 << (_retry - 1));
    _reconnect?.cancel();
    _reconnect = Timer(delay, () => unawaited(_connect()));
  }

  void _teardownSocket() {
    _reconnect?.cancel();
    _reconnect = null;
    unawaited(_socket?.cancel());
    _socket = null;
    for (final t in _debounce.values) {
      t.cancel();
    }
    _debounce.clear();
  }

  @override
  void dispose() {
    _disposed = true;
    cloud.removeSessionListener(_reset);
    _teardownSocket();
    super.dispose();
  }

  static String _nonce() {
    // RFC 4122 v4-shaped value; uniqueness only needs to be per send attempt.
    final rnd = Random64();
    const hex = '0123456789abcdef';
    final buf = StringBuffer();
    for (var i = 0; i < 32; i++) {
      if (i == 8 || i == 12 || i == 16 || i == 20) buf.write('-');
      final n = rnd.next(16);
      buf.write(hex[(i == 12 ? 4 : (i == 16 ? 8 : n)) & 0xf]);
    }
    return buf.toString();
  }
}

/// Small xorshift PRNG so a nonce can be built without pulling `Random()`'s
/// predictable seeds across isolates.
class Random64 {
  // 32-битный xorshift: одинаково работает и на VM, и в dart2js (JS-числа
  // 53-битные, 64-битные литералы там не представимы).
  static const int _mask = 0xFFFFFFFF;
  int _state = (DateTime.now().microsecondsSinceEpoch & _mask) ^ 0x9E3779B9;
  int next(int bits) {
    _state ^= (_state << 13) & _mask;
    _state ^= _state >> 17;
    _state ^= (_state << 5) & _mask;
    _state &= _mask;
    return (_state >> (32 - bits)) & ((1 << bits) - 1);
  }
}

/// Minimal shape used by UI code: a poll message entry inside the timeline.
class PollMessage {
  final Message message;
  final Poll? poll;
  const PollMessage(this.message, this.poll);
}

/// Keeps the poll cache in sync with the messages the timeline already knows.
extension PollTimeline on PollController {
  List<PollMessage> attach(Iterable<Message> messages) {
    final out = <PollMessage>[];
    for (final m in messages) {
      final p = _polls.values.where((x) => x.message == m.id).firstOrNull;
      if (p != null) out.add(PollMessage(m, p));
    }
    return out;
  }
}
