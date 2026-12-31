import 'platega_checkout.dart';
import 'media_filename.dart';
import 'media_files.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:path/path.dart' as p;
import 'chat_store.dart';
import 'models.dart';
import 'validation.dart';
import 'saved_sessions.dart';
import 'preference_cache.dart';

class CloudConfig {
  final String url, publicKey;
  const CloudConfig(this.url, this.publicKey);

  factory CloudConfig.parse(String url, String key) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/') ||
        !RegExp(r'^[a-z0-9-]+\.supabase\.co$').hasMatch(uri.host)) {
      throw const FormatException(
        'Нужен Project URL вида https://project.supabase.co',
      );
    }
    key = key.trim();
    var valid = RegExp(r'^sb_publishable_[A-Za-z0-9_-]+$').hasMatch(key);
    if (!valid) {
      try {
        final parts = key.split('.');
        valid =
            parts.length == 3 &&
            (jsonDecode(
                      utf8.decode(
                        base64Url.decode(base64Url.normalize(parts[1])),
                      ),
                    )
                    as Map)['role'] ==
                'anon';
      } catch (_) {
        valid = false;
      }
    }
    if (!valid)
      throw const FormatException(
        'Используйте Publishable или anon key. Secret и service_role запрещены.',
      );
    return CloudConfig('https://${uri.host}', key);
  }

  static Future<CloudConfig?> load(Directory root) async {
    try {
      final v = jsonDecode(
        await File(p.join(root.path, 'cloud.json')).readAsString(),
      );
      return CloudConfig.parse(v['url'] as String, v['key'] as String);
    } catch (_) {
      return null;
    }
  }

  Future<void> save(Directory root) async {
    final tmp = File(p.join(root.path, 'cloud.json.tmp'));
    await tmp.writeAsString(
      jsonEncode({'url': url, 'key': publicKey}),
      flush: true,
    );
    await tmp.rename(p.join(root.path, 'cloud.json'));
  }
}

class CloudReply {
  final int status;
  final List<int> bytes;
  const CloudReply(this.status, this.bytes);
}

typedef CloudTransport =
    Future<CloudReply> Function(
      String method,
      Uri uri,
      Map<String, String> headers,
      List<int>? body,
    );

Future<CloudReply> cloudHttp(
  String method,
  Uri uri,
  Map<String, String> headers,
  List<int>? body,
) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final request = await client
        .openUrl(method, uri)
        .timeout(const Duration(seconds: 15));
    request.followRedirects = false;
    headers.forEach(request.headers.set);
    if (body != null) {
      request.contentLength = body.length;
      request.add(body);
    }
    final response = await request.close().timeout(const Duration(seconds: 30));
    final bytes = <int>[];
    await for (final chunk in response.timeout(const Duration(seconds: 30))) {
      bytes.addAll(chunk);
      if (bytes.length > 12 * 1024 * 1024)
        throw const FormatException('Ответ сервера слишком большой');
    }
    return CloudReply(response.statusCode, bytes);
  } finally {
    client.close(force: true);
  }
}

String _uuid() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 15) | 64;
  b[8] = (b[8] & 63) | 128;
  final h = b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

class _PendingSend {
  final String signature, nonce, filename;
  bool uploaded = false;
  _PendingSend(this.signature, this.filename) : nonce = _uuid();
}

/// Uses Supabase's HTTPS Auth, PostgREST and private Storage APIs directly.
/// Refresh credentials can persist in OS-protected storage; passwords never do.
class CloudStore extends ChatStore {
  final CloudConfig config;
  @override
  final Directory root;
  final CloudTransport transport;
  final SavedSessions? sessions;
  final PreferenceCache preferenceCache;
  void Function()? onSessionExpired;
  User? _user;
  CloudStore(
    this.config,
    this.root, {
    this.transport = cloudHttp,
    this.sessions,
    PreferenceCache? preferenceCache,
  }) : preferenceCache = preferenceCache ?? PreferenceCache(root);
  CloudStore fork() => CloudStore(
    config,
    root,
    transport: transport,
    sessions: sessions,
    preferenceCache: preferenceCache,
  );
  int? get actor => _actor;
  Future<List<User>> savedUsers() async =>
      (await sessions?.accounts() ?? []).map((a) => a.user).toList();
  Future<User?> restoreSession({int? actor}) async {
    final saved = await sessions?.current(actor: actor);
    if (saved == null) return null;
    _epoch++;
    _access = null;
    _refresh = saved.refreshToken;
    _authId = saved.authId;
    _email = saved.user.email;
    _actor = saved.user.id;
    _user = saved.user;
    _expires = DateTime(1970);
    await sessions!.select(saved.authId);
    _sessionChanged();
    return saved.user;
  }

  Future<User> validateSession() async {
    final row = Map<String, Object?>.from(await _rpc('me') as Map);
    final user = User.fromServer({...row, 'email': _email});
    if (_actor != user.id)
      throw const FormatException('Профиль сеанса изменился');
    _user = user;
    if (sessions != null) await sessions!.remember(_authId!, _refresh!, user);
    return user;
  }

  Future<Map<String, dynamic>> cachedPreferences() async {
    if (_authId == null) return {};
    final doc = await preferenceCache.read(_authId!);
    return Map<String, dynamic>.from(doc?['value'] as Map? ?? {});
  }

  /// Listeners fired whenever the signed-in identity changes (restore, refresh
  /// of a different account, sign out). Feature controllers such as polls use
  /// this to rebuild their caches instead of polling the store.
  final List<void Function()> _sessionListeners = [];
  void addSessionListener(void Function() listener) =>
      _sessionListeners.add(listener);
  void removeSessionListener(void Function() listener) =>
      _sessionListeners.remove(listener);
  void _sessionChanged() {
    for (final l in List<void Function()>.of(_sessionListeners)) {
      l();
    }
  }

  void suspend() {
    _epoch++;
    _access = _refresh = _authId = _email = null;
    _actor = null;
    _user = null;
    _online.clear();
    _typing.clear();
    _pending.clear();
    _sessionChanged();
  }

  @override
  bool get isCloud => true;
  String? _access, _refresh, _authId, _email;
  DateTime _expires = DateTime(1970);
  Future<void>? _refreshing;
  int _epoch = 0;
  int? _actor;
  final _device = _uuid();
  final _online = <int, DateTime>{};
  final _typing = <(int, int), DateTime>{};
  final _pending = <int, _PendingSend>{};

  Future<CloudReply> _request(
    String method,
    String path, {
    Object? json,
    List<int>? bytes,
    String type = 'application/json',
    bool auth = true,
  }) async {
    final epoch = _epoch;
    if (auth) await _ensureToken();
    if (auth && epoch != _epoch)
      throw const FormatException('Аккаунт уже изменился');
    try {
      final r = await transport(
        method,
        Uri.parse('${config.url}$path'),
        {
          'apikey': config.publicKey,
          if (auth) 'Authorization': 'Bearer $_access',
          'Content-Type': type,
        },
        bytes ?? (json == null ? null : utf8.encode(jsonEncode(json))),
      );
      if (auth && epoch != _epoch)
        throw const FormatException('Аккаунт уже изменился');
      if (r.status < 200 || r.status >= 300) {
        String message = 'Сервер вернул ошибку ${r.status}';
        String? errorCode;
        try {
          final error = jsonDecode(utf8.decode(r.bytes)) as Map;
          final code = error['code'] ?? error['error_code'];
          errorCode = code?.toString();
          message = switch (code) {
            'invalid_credentials' => 'Проверьте email и пароль',
            'email_not_confirmed' => 'Сначала подтвердите email',
            'user_already_exists' => 'Этот email уже зарегистрирован',
            '23505' => 'Имя пользователя уже занято',
            '42501' =>
              'Доступ запрещён. Войдите снова или выберите свой диалог.',
            'PGRST202' => 'На сервере требуется обновление схемы Pingr.',
            'over_email_send_rate_limit' =>
              'Лимит писем. Повторите позже или настройте почту проекта.',
            _ =>
              (error['msg'] ??
                      error['message'] ??
                      error['error_description'] ??
                      message)
                  .toString(),
          };
        } catch (_) {}
        if (message.length > 240) message = message.substring(0, 240);
        throw CloudFailure(r.status, errorCode, message);
      }
      return r;
    } on SocketException {
      throw const FormatException(
        'Нет соединения с сервером. Проверьте интернет.',
      );
    } on TimeoutException {
      throw const FormatException(
        'Сервер не ответил вовремя. Можно повторить попытку.',
      );
    }
  }

  Future<dynamic> _json(String path, Object body, {bool auth = true}) async {
    final r = await _request('POST', path, json: body, auth: auth);
    if (r.bytes.isEmpty) return null;
    return jsonDecode(utf8.decode(r.bytes));
  }

  Future<dynamic> _rpc(String name, [Map<String, Object?> body = const {}]) =>
      _json('/rest/v1/rpc/pingr_$name', body);

  /// Public RPC surface used by feature controllers (polls, presets, devices).
  /// [name] is the suffix after `pingr_`, e.g. `poll_get` → `pingr_poll_get`.
  Future<dynamic> rpc(String name, [Map<String, Object?> body = const {}]) {
    _checkActor(_actor ?? 0);
    return _rpc(name, body);
  }

  bool get signedIn => _access != null || _refresh != null;

  /// Live access token. Refreshed lazily by [_ensureToken] before each request.
  String? get accessToken => _access;

  /// WSS endpoint of the project's Realtime service, authenticated by apikey.
  String? get realtimeUrl {
    if (!signedIn) return null;
    final host = config.url.replaceFirst(RegExp(r'^https://'), '');
    return 'wss://$host/realtime/v1/websocket'
        '?apikey=${Uri.encodeQueryComponent(config.publicKey)}'
        '&vsn=1.0.0';
  }

  /// Opens a Realtime socket. Decoded frames go to [onMessage]; once the socket
  /// is up [onReady] receives the sink so the caller can send its `phx_join`
  /// frame and heartbeats. Cancelling the returned subscription closes it.
  Future<StreamSubscription<String>> realtime({
    required void Function(String) onMessage,
    required void Function(StreamSink<String>) onReady,
  }) async {
    final url = realtimeUrl;
    if (url == null) throw const FormatException('Войдите в облачный профиль');
    await _ensureToken();
    final socket = await WebSocket.connect(url);
    final incoming = StreamController<String>();
    socket.listen(
      (data) {
        if (data is String && !incoming.isClosed) incoming.add(data);
      },
      onError: (Object error, StackTrace trace) {
        if (!incoming.isClosed) incoming.addError(error, trace);
      },
      onDone: () {
        if (!incoming.isClosed) incoming.close();
      },
      cancelOnError: false,
    );
    onReady(incoming.sink);
    return _RealtimeSubscription(socket, incoming);
  }

  Future<void> check() async {
    final value = await _json('/rest/v1/rpc/pingr_version', {}, auth: false);
    if (value != 1)
      throw const FormatException('Неподдерживаемая версия сервера Pingr');
  }

  void _tokens(Map data) {
    _access = data['access_token'] as String;
    _refresh = data['refresh_token'] as String;
    _expires = DateTime.now().add(
      Duration(seconds: (data['expires_in'] as num).toInt() - 60),
    );
    final u = data['user'] as Map;
    _authId = u['id'] as String;
    _email = u['email'] as String? ?? '';
  }

  Future<void> _ensureToken() async {
    if (_access == null && _refresh == null)
      throw const FormatException('Войдите в облачный профиль');
    if (_access != null && _expires.isAfter(DateTime.now())) return;
    final running = _refreshing;
    if (running != null) return running;
    final epoch = _epoch, refresh = _refresh, identity = _authId;
    final future = () async {
      final data =
          await _json('/auth/v1/token?grant_type=refresh_token', {
                'refresh_token': refresh,
              }, auth: false)
              as Map;
      if (epoch != _epoch) throw const FormatException('Профиль уже закрыт');
      if (identity != null && (data['user'] as Map)['id'] != identity)
        throw const CloudFailure(
          401,
          'identity_changed',
          'Сеанс относится к другому аккаунту',
        );
      _tokens(data);
      if (sessions != null && _user != null)
        await sessions!.remember(_authId!, _refresh!, _user!);
    }();
    _refreshing = future;
    try {
      await future;
    } on CloudFailure catch (e) {
      if (epoch == _epoch && (e.status == 400 || e.status == 401)) {
        final id = _authId;
        suspend();
        if (id != null) await sessions?.forget(id);
        onSessionExpired?.call();
      }
      rethrow;
    } finally {
      if (identical(_refreshing, future)) _refreshing = null;
    }
  }

  Future<User> _finishAuth(Map data) async {
    if (data['access_token'] == null) {
      throw const FormatException(
        'Профиль создан. Подтвердите email и войдите. Если письмо не приходит, владелец проекта должен настроить отправку почты.',
      );
    }
    _epoch++;
    _tokens(data);
    try {
      final row = Map<String, Object?>.from(await _rpc('me') as Map);
      final user = User.fromServer({...row, 'email': _email});
      _actor = user.id;
      _user = user;
      if (sessions != null) await sessions!.remember(_authId!, _refresh!, user);
      return user;
    } catch (_) {
      suspend();
      rethrow;
    }
  }

  @override
  Future<User> register(
    String email,
    String password,
    String handle,
    String name,
    int avatar,
  ) async {
    final error =
        validateEmail(email) ??
        validatePassword(password) ??
        validateUsername(handle) ??
        validateDisplayName(name);
    if (error != null) throw FormatException(error);
    final data =
        await _json('/auth/v1/signup', {
              'email': email.trim().toLowerCase(),
              'password': password,
              'data': {
                'username': normalizedUsername(handle),
                'display_name': name.trim(),
                'avatar_path': 'preset/${avatar.clamp(0, 4)}',
              },
            }, auth: false)
            as Map;
    return _finishAuth(data);
  }

  @override
  Future<User> login(String email, String password) async => _finishAuth(
    await _json('/auth/v1/token?grant_type=password', {
          'email': email.trim().toLowerCase(),
          'password': password,
        }, auth: false)
        as Map,
  );

  void _checkActor(int actor) {
    if (_actor == null || _actor != actor)
      throw const FormatException('Войдите в этот облачный профиль');
  }

  List<User> _people(dynamic rows) {
    final values = (rows as List)
        .map((v) => User.fromServer(Map<String, Object?>.from(v as Map)))
        .toList();
    return values;
  }

  @override
  Future<List<User>> users() async => _people(await _rpc('people'));
  @override
  Future<List<User>> findUsers(String query) async =>
      _people(await _rpc('people', {'p_query': query}));
  @override
  Future<int> direct(int actor, int peer) async {
    _checkActor(actor);
    final id = await _rpc('direct', {'p_peer': peer}) as int;
    return id;
  }

  @override
  Future<List<Chat>> chats(int actor, String query) async {
    _checkActor(actor);
    final values = (await _rpc('chats', {'p_query': query}) as List)
        .map((v) => Chat.from(Map<String, Object?>.from(v as Map)))
        .toList();
    return values;
  }

  @override
  Future<List<Message>> messages(int chat, int actor) =>
      _history(chat, actor, null);
  @override
  bool get pagedHistory => true;
  @override
  Future<List<Message>> olderMessages(int chat, int actor, int before) =>
      _history(chat, actor, before);
  Future<List<Message>> _history(int chat, int actor, int? before) async {
    _checkActor(actor);
    final values =
        (await _rpc('messages', {'p_chat': chat, 'p_before': before}) as List)
            .map((v) => Message.from(Map<String, Object?>.from(v as Map)))
            .toList();
    return values;
  }

  @override
  Future<void> send(
    int chat,
    int actor,
    String text, {
    String? source,
    int? reply,
    InlineKeyboard? keyboard,
  }) async {
    _checkActor(actor);
    if (text.trim().isEmpty && source == null) return;
    if (text.length > 20000)
      throw const FormatException('Максимум 20 000 символов в сообщении');
    final file = source == null ? null : mediaFile(source);
    final length = await file?.length();
    if (length != null && length > 10 * 1024 * 1024)
      throw const FormatException('Вложение должно быть не больше 10 МБ');
    final modified = await file?.lastModified();
    final signature = jsonEncode([
      text,
      source,
      reply,
      length,
      modified?.millisecondsSinceEpoch,
    ]);
    var pending = _pending[chat];
    if (pending == null || pending.signature != signature) {
      final name = source == null ? '' : storageFilename(source);
      pending = _PendingSend(signature, name);
      _pending[chat] = pending;
    }
    final path = file == null
        ? null
        : '$chat/$_authId/${pending.nonce}/${pending.filename}';
    if (file != null && !pending.uploaded) {
      try {
        await _request(
          'POST',
          '/storage/v1/object/pingr-files/${_encodePath(path!)}',
          bytes: await file.readAsBytes(),
          type: 'application/octet-stream',
        );
      } on FormatException {
        // A previous upload may have committed before a connection timed out.
        // Verify access/existence instead of overwriting another object.
        await _request(
          'GET',
          '/storage/v1/object/authenticated/pingr-files/${_encodePath(path!)}',
        );
      }
      pending.uploaded = true;
    }
    await _rpc('send', {
      'p_chat': chat,
      'p_text': text,
      'p_nonce': pending.nonce,
      'p_media': path,
      'p_reply': reply,
      'p_markup': keyboard?.encode(),
    });
    _pending.remove(chat);
  }

  static String _encodePath(String path) =>
      path.split('/').map(Uri.encodeComponent).join('/');
  File _cacheFile(String relative) {
    if (_actor == null) throw const FormatException('Войдите в профиль');
    if (!RegExp(
      r'^[0-9]{1,18}/[a-fA-F0-9-]{36}/[a-fA-F0-9-]{36}/[A-Za-z0-9._-]{1,220}$',
    ).hasMatch(relative))
      throw const FormatException('Некорректный путь вложения');
    final parts = relative.split('/');
    if (parts.last == '.' || parts.last == '..')
      throw const FormatException('Некорректный путь вложения');
    return mediaFile(
      p.joinAll([root.path, '$_actor', ...parts.take(3), 'f-${parts.last}']),
    );
  }

  @override
  Future<File?> cachedAttachment(String relative) async {
    final file = _cacheFile(relative);
    return await file.exists() ? file : null;
  }

  @override
  Future<File> attachment(String relative) async {
    if (_actor == null)
      throw const FormatException('Войдите в облачный профиль');
    final cached = await cachedAttachment(relative);
    if (cached != null) {
      try {
        await cached.setLastModified(DateTime.now());
      } on FileSystemException {}
      return cached;
    }
    final segments = relative.split('/');
    if (segments.length != 4 ||
        segments.any(
          (v) => v.isEmpty || v == '.' || v == '..' || v.contains('\\'),
        )) {
      throw const FormatException('Некорректный путь вложения');
    }
    final r = await _request(
      'GET',
      '/storage/v1/object/authenticated/pingr-files/${_encodePath(relative)}',
    );
    if (r.bytes.length > 10 * 1024 * 1024)
      throw const FormatException('Вложение превышает 10 МБ');
    final target = _cacheFile(relative);
    await target.parent.create(recursive: true);
    final partial = mediaFile(
      '${target.path}.${Random.secure().nextInt(0x7fffffff)}.part',
    );
    try {
      await partial.writeAsBytes(r.bytes, flush: true);
      try {
        await partial.rename(target.path);
      } on FileSystemException {
        if (!await target.exists()) rethrow;
      }
      return target;
    } finally {
      if (await partial.exists()) await partial.delete();
    }
  }

  Future<CubeCheckout> createCubeCheckout(int actor, CubeOrder order) async {
    _checkActor(actor);
    try {
      final data = await _json('/functions/v1/platega-pay', order.body);
      _checkActor(actor);
      return CubeCheckout.fromReply(data, order);
    } on CloudFailure catch (e) {
      if (e.status == 404 || e.status == 503) {
        throw const FormatException('Оплата сейчас недоступна. Новый счёт не открыт.');
      }
      rethrow;
    }
  }

  Future<List<CubePayment>> cubePayments(int actor) async {
    _checkActor(actor);
    final rows = await _rpc('payments', {'p_limit': 50});
    _checkActor(actor);
    if (rows is! List) throw const FormatException('Не удалось получить историю оплат');
    return rows.map(CubePayment.parse).whereType<CubePayment>().toList();
  }

  Future<dynamic> featureRpc(
    String name, [
    Map<String, Object?> body = const {},
  ]) => _rpc(name, body);
  Future<List<Map<String, dynamic>>> events() async =>
      (await _rpc('events') as List)
          .map((v) => Map<String, dynamic>.from(v as Map))
          .toList();

  @override
  Future<void> editMessage(
    int chat,
    int actor,
    int message,
    String text,
  ) async {
    _checkActor(actor);
    await _rpc('edit', {'p_chat': chat, 'p_message': message, 'p_text': text});
  }

  @override
  Future<void> deleteMessage(
    int chat,
    int actor,
    int message, {
    bool everyone = false,
  }) async {
    _checkActor(actor);
    await _rpc('delete', {
      'p_chat': chat,
      'p_message': message,
      'p_everyone': everyone,
    });
  }

  @override
  Future<void> pinMessage(int chat, int actor, int message, bool pinned) async {
    _checkActor(actor);
    await _rpc('pin', {
      'p_chat': chat,
      'p_message': message,
      'p_pinned': pinned,
    });
  }

  @override
  Future<List<Message>> pinnedMessages(int chat, int actor) async {
    _checkActor(actor);
    return (await _rpc('pins', {'p_chat': chat}) as List)
        .map((v) => Message.from(Map<String, Object?>.from(v as Map)))
        .toList();
  }

  /// Sends an inline-keyboard callback to the bot behind [chat] and returns
  /// the id of the message that should keep the press spinner.
  @override
  Future<int?> callback(int chat, int actor, int message, String data) async {
    _checkActor(actor);
    if (data.isEmpty) throw const FormatException('Пустой callback_data');
    final result = await _rpc('callback', {
      'p_chat': chat,
      'p_message': message,
      'p_data': data,
    });
    if (result is Map) return (result['message'] as num?)?.toInt();
    return result is num ? result.toInt() : null;
  }

  @override
  Future<void> react(int chat, int actor, int message, String emoji) async {
    _checkActor(actor);
    await _rpc('react', {
      'p_chat': chat,
      'p_message': message,
      'p_emoji': emoji,
    });
  }

  @override
  Future<Map<String, dynamic>> preferences(int actor) async {
    _checkActor(actor);
    final id = _authId!;
    try {
      await _flushPreferences();
      final value = Map<String, dynamic>.from(await _rpc('preferences') as Map);
      await preferenceCache.acceptRemote(id, value);
      return await cachedPreferences();
    } catch (_) {
      final doc = await preferenceCache.read(id);
      if (doc != null) return Map<String, dynamic>.from(doc['value'] as Map);
      rethrow;
    }
  }

  Future<void>? _preferenceSync;
  Future<void> _flushPreferences() {
    final running = _preferenceSync;
    if (running != null) return running;
    final id = _authId, epoch = _epoch;
    final future = () async {
      if (id == null) return;
      while (epoch == _epoch) {
        final doc = await preferenceCache.read(id);
        if (doc == null || doc['pending'] != true) return;
        await _rpc('save_preferences', {'p_value': doc['value']});
        if (epoch != _epoch) return;
        await preferenceCache.synced(id, doc['revision'] as int);
      }
    }();
    _preferenceSync = future;
    return future.whenComplete(() {
      if (identical(_preferenceSync, future)) _preferenceSync = null;
    });
  }

  @override
  Future<void> savePreferences(int actor, Map<String, dynamic> value) async {
    _checkActor(actor);
    await preferenceCache.edit(_authId!, value);
    try {
      await _flushPreferences();
    } on CloudFailure catch (e) {
      if (e.status == 400 || e.status == 401 || e.status == 403) rethrow;
    } on FormatException {
      /* Durable offline changes retry on heartbeat. */
    }
  }

  @override
  Future<void> heartbeat({required bool foreground, int? typingChat}) async {
    if (_actor == null) return;
    await _flushPreferences();
    final rows =
        await _rpc('presence', {
              'p_device': _device,
              'p_foreground': foreground,
              'p_typing': foreground ? typingChat : null,
            })
            as List;
    final until = DateTime.now().add(const Duration(seconds: 12));
    _online.clear();
    _typing.clear();
    for (final r in rows) {
      final actor = r['user_id'] as int;
      _online[actor] = until;
      if (r['typing_chat'] != null)
        _typing[(actor, r['typing_chat'] as int)] = until;
    }
  }

  @override
  bool peerOnline(int? actor) =>
      _online[actor]?.isAfter(DateTime.now()) ?? false;
  @override
  bool peerTyping(int? actor, int chat) =>
      _typing[(actor, chat)]?.isAfter(DateTime.now()) ?? false;
  @override
  Future<void> signOut() async {
    final access = _access, identity = _authId;
    suspend();
    if (identity != null) await sessions?.forget(identity);
    if (access == null) return;
    try {
      await transport(
        'POST',
        Uri.parse('${config.url}/auth/v1/logout?scope=local'),
        {'apikey': config.publicKey, 'Authorization': 'Bearer $access'},
        null,
      ).timeout(const Duration(seconds: 5));
    } catch (_) {
      /* Local tokens have already been discarded. */
    }
  }
}

class CloudFailure extends FormatException {
  final int status;
  final String? code;
  const CloudFailure(this.status, this.code, String message) : super(message);
}

/// Closes the Realtime socket and its frame buffer on cancel.
class _RealtimeSubscription implements StreamSubscription<String> {
  final WebSocket socket;
  final StreamController<String> incoming;
  late final StreamSubscription<String> _inner;
  _RealtimeSubscription(this.socket, this.incoming) {
    _inner = incoming.stream.listen(null);
  }

  @override
  Future<void> cancel() async {
    await _inner.cancel();
    if (!incoming.isClosed) await incoming.close();
    await socket.close();
  }

  @override
  void onData(void Function(String data)? handleData) =>
      _inner.onData(handleData);
  @override
  void onError(Function? handleError) => _inner.onError(handleError);
  @override
  void onDone(void Function()? handleDone) => _inner.onDone(handleDone);
  @override
  void pause([Future<void>? resumeSignal]) => _inner.pause(resumeSignal);
  @override
  void resume() => _inner.resume();
  @override
  bool get isPaused => _inner.isPaused;
  @override
  Future<E> asFuture<E>([E? futureValue]) => _inner.asFuture(futureValue);
}
