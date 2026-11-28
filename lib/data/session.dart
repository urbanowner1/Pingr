import 'dart:async';
import 'package:flutter/material.dart';
import 'models.dart';
import 'store.dart';
import 'chat_store.dart';
import 'cloud_store.dart';
import 'dart:io';
import 'package:path/path.dart' as p;

class Appearance {
  String mode, palette;
  double bubble, card, font;
  Appearance(Map<String, dynamic> m)
    : mode = m['mode'] ?? 'system',
      palette = m['palette'] ?? 'sapphire',
      bubble = (m['bubble'] ?? 20).toDouble(),
      card = (m['card'] ?? 20).toDouble(),
      font = (m['font'] ?? 16).toDouble();
  Map<String, dynamic> json() => {
    'mode': mode,
    'palette': palette,
    'bubble': bubble,
    'card': card,
    'font': font,
  };
}

class Session extends ChangeNotifier {
  final Store localStore;
  ChatStore store;
  CloudConfig? cloudConfig;
  Session(this.localStore, {this.cloudConfig}) : store = localStore;
  Session.connected(this.localStore, CloudConfig config)
    : cloudConfig = config,
      store = CloudStore(
        config,
        Directory(
          p.join(localStore.root.path, 'cloud', Uri.parse(config.url).host),
        ),
      );
  Timer? _heartbeatTimer;
  bool _heartbeatBusy = false;
  bool _disposed = false;
  int? _cloudTypingChat;
  DateTime _cloudTypingUntil = DateTime(1970);
  User? active;
  final unlocked = <int, User>{};
  Appearance appearance = Appearance({});
  final _drafts = <(int, int), String>{};
  final _typing = <(int, int), Timer>{};
  final presence = ValueNotifier<int>(0);
  bool foreground = true;
  bool online(int? id) => store.isCloud
      ? store.peerOnline(id)
      : foreground && unlocked.containsKey(id);
  String draft(int actor, int chat) => _drafts[(actor, chat)] ?? '';
  bool typing(int? actor, int chat) => store.isCloud
      ? store.peerTyping(actor, chat)
      : foreground && _typing.containsKey((actor, chat));
  void edit(int actor, int chat, String value) {
    final key = (actor, chat);
    _typing.remove(key)?.cancel();
    if (value.isEmpty) {
      _drafts.remove(key);
    } else {
      _drafts[key] = value;
      _typing[key] = Timer(const Duration(seconds: 5), () {
        _typing.remove(key);
        presence.value++;
      });
    }
    presence.value++;
    if (store.isCloud) {
      _cloudTypingChat = value.isEmpty ? null : chat;
      _cloudTypingUntil = DateTime.now().add(const Duration(seconds: 5));
    }
  }

  Future<void> activate(User user) async {
    final next = Appearance(await store.preferences(user.id));
    unlocked[user.id] = user;
    active = user;
    appearance = next;
    if (store.isCloud) {
      _heartbeatTimer?.cancel();
      _heartbeatTimer = Timer.periodic(
        const Duration(seconds: 3),
        (_) => pulse(),
      );
      unawaited(pulse());
    }
    notifyListeners();
    presence.value++;
  }

  Future<void> lock() async {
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
    await store.signOut();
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
    );
    notifyListeners();
  }

  Future<void> useLocal() async {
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
    presence.dispose();
    super.dispose();
  }

  void update() {
    notifyListeners();
  }

  Future<void> save() => store.savePreferences(active!.id, appearance.json());
}

class Scope extends InheritedNotifier<Session> {
  const Scope({super.key, required Session session, required super.child})
    : super(notifier: session);
  static Session of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<Scope>()!.notifier!;
}
