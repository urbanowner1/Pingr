import 'dart:async';
import 'package:flutter/material.dart';
import 'models.dart';
import 'store.dart';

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
  final Store store;
  Session(this.store);
  User? active;
  final unlocked = <int, User>{};
  Appearance appearance = Appearance({});
  final _drafts = <(int, int), String>{};
  final _typing = <(int, int), Timer>{};
  final presence = ValueNotifier<int>(0);
  bool foreground = true;
  bool online(int? id) => foreground && unlocked.containsKey(id);
  String draft(int actor, int chat) => _drafts[(actor, chat)] ?? '';
  bool typing(int? actor, int chat) =>
      foreground && _typing.containsKey((actor, chat));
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
  }

  Future<void> activate(User user) async {
    final next = Appearance(await store.preferences(user.id));
    unlocked[user.id] = user;
    active = user;
    appearance = next;
    notifyListeners();
    presence.value++;
  }

  void lock() {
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
