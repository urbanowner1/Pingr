import 'appearance.dart';
import 'preference_cache.dart';
export 'appearance.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'models.dart';
import 'store.dart';
import 'chat_store.dart';
import 'cloud_store.dart';
import 'saved_sessions.dart';
import 'dart:io';
import 'package:path/path.dart' as p;

class Session extends ChangeNotifier {
  final Store? _localStore;
  Store get localStore => _localStore!;
  ChatStore store;
  CloudConfig? cloudConfig;
  final CredentialVault? credentialVault;
  Session(Store localStore, {this.cloudConfig, this.credentialVault})
    : _localStore = localStore, store = localStore;
  Session.connected(Store localStore, CloudConfig config, {this.credentialVault})
    : _localStore = localStore, cloudConfig = config,
      store = CloudStore(
        config,
        Directory(
          p.join(localStore.root.path, 'cloud', Uri.parse(config.url).host),
        ),
        sessions: credentialVault == null
            ? null
            : SavedSessions(credentialVault, config.url),
      ) {
    _wireCloud();
  }
  Session.web(CloudConfig config, CloudTransport transport, {this.credentialVault})
    : _localStore = null,
      cloudConfig = config,
      store = CloudStore(
        config,
        _BrowserRoot(),
        transport: transport,
        preferenceCache: PreferenceCache(null),
        sessions: credentialVault == null ? null : SavedSessions(credentialVault, config.url),
      ) {
    _wireCloud();
  }

  final _browserChatCache = PreferenceCache(null);
  Timer? _heartbeatTimer;
  bool _heartbeatBusy = false;
  bool _disposed = false;
  int? _cloudTypingChat;
  DateTime _cloudTypingUntil = DateTime(1970);
  User? active;
  final unlocked = <int, User>{};
  Appearance appearance = Appearance({});
  final _drafts = <(int, int), String>{};
  Map<String, dynamic> chatState = {};
  Future<void> _chatWrites = Future.value();
  PreferenceCache get _chatCache =>
      _localStore == null ? _browserChatCache :
      PreferenceCache(Directory(p.join(store.root.path, 'chat-state')));
  String secretKey(String name) =>
      'pingr.device.${cloudConfig == null ? 'local' : Uri.parse(cloudConfig!.url).host}.${active?.id ?? 0}.$name';
  T option<T>(String key, T fallback) =>
      chatState['option-$key'] is T ? chatState['option-$key'] as T : fallback;
  Future<void> setOption(String key, Object value) async {
    chatState['option-$key'] = value;
    await _saveChatState();
    notifyListeners();
  }

  bool manualUnread(int chat) => chatState['unread-$chat'] == true;
  Future<void> markUnread(int chat, bool value) async {
    chatState['unread-$chat'] = value;
    await _saveChatState();
    notifyListeners();
  }

  final requestedChat = ValueNotifier<int?>(null);
  int? openedChat;
  String folder(int chat) => chatState['folder-$chat'] as String? ?? '';
  Future<void> setFolder(int chat, String value) async {
    chatState['folder-$chat'] = value;
    await _saveChatState();
    notifyListeners();
  }

  Future<void> _saveChatState() {
    final id = active?.id;
    if (id == null) return Future.value();
    final cache = _chatCache, value = Map<String, dynamic>.from(chatState);
    final next = _chatWrites
        .catchError((Object _) {})
        .then((_) => cache.edit('$id', value));
    _chatWrites = next;
    return next;
  }

  Future<void> saveVoiceDraft(
    int owner,
    int chat,
    String path,
    ChatStore target,
  ) {
    final cache = _localStore == null ? _browserChatCache : PreferenceCache(
      Directory(p.join(target.root.path, 'chat-state')),
    );
    final next = _chatWrites.catchError((Object _) {}).then((_) async {
      final value = Map<String, dynamic>.from(
        (await cache.read('$owner'))?['value'] as Map? ?? {},
      );
      value['option-voiceDraft-$chat'] = path;
      await cache.edit('$owner', value);
      if (!_disposed && active?.id == owner && identical(store, target)) {
        chatState['option-voiceDraft-$chat'] = path;
        notifyListeners();
      }
    });
    _chatWrites = next;
    return next;
  }

  final _typing = <(int, int), Timer>{};
  final presence = ValueNotifier<int>(0);
  bool foreground = true;
  bool online(int? id) => store.isCloud
      ? store.peerOnline(id)
      : foreground && unlocked.containsKey(id);
  String draft(int actor, int chat) =>
      appearance.keepDrafts ? _drafts[(actor, chat)] ?? '' : '';
  bool typing(int? actor, int chat) => store.isCloud
      ? store.peerTyping(actor, chat)
      : foreground && _typing.containsKey((actor, chat));
  void edit(int actor, int chat, String value) {
    final key = (actor, chat);
    _typing.remove(key)?.cancel();
    if (value.isEmpty) {
      _drafts.remove(key);
    } else {
      if (appearance.keepDrafts)
        _drafts[key] = value;
      else
        _drafts.remove(key);
      _typing[key] = Timer(const Duration(seconds: 5), () {
        _typing.remove(key);
        presence.value++;
      });
    }
    chatState['draft-$chat'] = appearance.keepDrafts ? value : '';
    unawaited(_saveChatState().catchError((Object _) {}));
    presence.value++;
    if (store.isCloud) {
      _cloudTypingChat = value.isEmpty ? null : chat;
      _cloudTypingUntil = DateTime.now().add(const Duration(seconds: 5));
    }
  }

  int _preferenceGeneration = 0;
  void _wireCloud() {
    final target = store;
    if (target is! CloudStore) return;
    target.onSessionExpired = () {
      if (_disposed || !identical(store, target)) return;
      unlocked.remove(active?.id);
      active = null;
      appearance = Appearance({});
      _heartbeatTimer?.cancel();
      _clearDrafts();
      notifyListeners();
    };
  }

  Future<void> restore() async {
    final target = store;
    if (target is! CloudStore) return;
    for (final u in await target.savedUsers()) {
      unlocked[u.id] = u;
    }
    final user = await target.restoreSession();
    if (user != null) await activate(user);
  }

  Future<void> _refreshCloud(
    CloudStore target,
    User user,
    int generation,
  ) async {
    try {
      final current = await target.validateSession();
      final next = await target.preferences(user.id);
      if (!_disposed && identical(store, target) && active?.id == user.id) {
        active = current;
        unlocked[current.id] = current;
        if (generation == _preferenceGeneration) appearance = Appearance(next);
        notifyListeners();
      }
    } catch (_) {
      /* Keep protected credentials and cached settings on network errors. */
    }
  }

  Future<void> activate(User user) async {
    if (store is CloudStore && (store as CloudStore).actor != user.id) {
      final previous = store as CloudStore, next = previous.fork();
      final restored = await next.restoreSession(actor: user.id);
      if (restored == null)
        throw const FormatException('Войдите в этот профиль ещё раз');
      previous.suspend();
      _clearDrafts();
      store = next;
      _wireCloud();
    }
    await _chatWrites.catchError((Object _) {});
    final target = store;
    chatState = Map<String, dynamic>.from(
      (await _chatCache.read('${user.id}'))?['value'] as Map? ?? {},
    );
    _drafts.removeWhere((key, _) => key.$1 == user.id);
    for (final e in chatState.entries) {
      if (e.key.startsWith('draft-') && e.value is String) {
        final chat = int.tryParse(e.key.substring(6));
        if (chat != null) _drafts[(user.id, chat)] = e.value as String;
      }
    }
    final next = Appearance(
      target is CloudStore
          ? await target.cachedPreferences()
          : await target.preferences(user.id),
    );
    unlocked[user.id] = user;
    active = user;
    appearance = next;
    final generation = ++_preferenceGeneration;
    if (target is CloudStore) {
      _wireCloud();
      _heartbeatTimer?.cancel();
      _heartbeatTimer = Timer.periodic(const Duration(seconds: 3), (_) {
        if (foreground) pulse();
      });
      unawaited(_refreshCloud(target, user, generation));
    }
    notifyListeners();
    presence.value++;
  }

  ChatStore beginAdditionalAccount() {
    final previous = store;
    if (previous is CloudStore) {
      previous.suspend();
      store = previous.fork();
      _wireCloud();
    }
    return previous;
  }

  Future<void> finishAdditionalAccount(
    ChatStore previous,
    int? previousActor,
  ) async {
    if (active?.id == previousActor) {
      if (!identical(store, previous) && store is CloudStore)
        (store as CloudStore).suspend();
      store = previous;
      _wireCloud();
      if (previous is CloudStore && previousActor != null) {
        final user = await previous.restoreSession(actor: previousActor);
        if (user != null) {
          await activate(user);
          return;
        }
      }
      notifyListeners();
    } else if (previous is CloudStore) {
      previous.suspend();
    }
  }

  Future<void> lock() async {
    final previousStore = store;
    await previousStore.signOut();
    if (store.isCloud && cloudConfig != null) {
      store = (store as CloudStore).fork();
      _wireCloud();
    }
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _cloudTypingChat = null;
    final id = active?.id;
    unlocked.remove(id);
    _drafts.removeWhere((k, v) => k.$1 == id);
    _typing.removeWhere((k, v) {
      if (k.$1 != id) return false;
      v.cancel();
      return true;
    });
    active = null;
    appearance = Appearance({});
    notifyListeners();
    presence.value++;
  }

  Future<void> pulse() async {
    if (_heartbeatBusy || active == null || !store.isCloud) return;
    _heartbeatBusy = true;
    final current = store;
    try {
      await current.heartbeat(
        foreground: foreground,
        typingChat: _cloudTypingUntil.isAfter(DateTime.now())
            ? _cloudTypingChat
            : null,
      );
    } catch (_) {
      /* Message polling reports connectivity separately. */
    } finally {
      _heartbeatBusy = false;
      if (!_disposed && identical(current, store)) presence.value++;
    }
  }

  Future<void> useCloud(CloudConfig config) async {
    if (_localStore == null) throw StateError('Сервер веб-версии задан при сборке');
    if (active != null) throw StateError('Сначала выйдите из профиля');
    await config.save(localStore.root);
    cloudConfig = config;
    _clearDrafts();
    unlocked.clear();
    store = CloudStore(
      config,
      Directory(
        p.join(localStore.root.path, 'cloud', Uri.parse(config.url).host),
      ),
      sessions: credentialVault == null
          ? null
          : SavedSessions(credentialVault!, config.url),
    );
    _wireCloud();
    notifyListeners();
  }

  Future<void> useLocal() async {
    if (_localStore == null) return;
    await lock();
    _clearDrafts();
    unlocked.clear();
    store = localStore;
    notifyListeners();
  }

  void _clearDrafts() {
    _drafts.clear();
    for (final timer in _typing.values) {
      timer.cancel();
    }
    _typing.clear();
    _cloudTypingChat = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _heartbeatTimer?.cancel();
    for (final timer in _typing.values) {
      timer.cancel();
    }
    requestedChat.dispose();
    presence.dispose();
    super.dispose();
  }

  void update() {
    _preferenceGeneration++;
    if (!appearance.keepDrafts) {
      _drafts.removeWhere((key, value) => key.$1 == active?.id);
      chatState.removeWhere((key, _) => key.startsWith('draft-'));
      unawaited(_saveChatState().catchError((Object _) {}));
    }
    notifyListeners();
  }

  Future<void> _preferencesWrite = Future.value();
  Future<void> save() {
    _preferenceGeneration++;
    final actor = active?.id;
    if (actor == null) return Future.value();
    final target = store, value = appearance.json();
    if (target is CloudStore) return target.savePreferences(actor, value);
    final next = _preferencesWrite.catchError((Object _) {}).then((_) async {
      if (identical(store, target) && active?.id == actor) {
        await target.savePreferences(actor, value);
      }
    });
    _preferencesWrite = next;
    return next;
  }
}

class Scope extends InheritedNotifier<Session> {
  const Scope({super.key, required Session session, required super.child})
    : super(notifier: session);
  static Session of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Scope>()!.notifier!;
}

class _BrowserRoot implements Directory {
  @override
  String get path => '';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
