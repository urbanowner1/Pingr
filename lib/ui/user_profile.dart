import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../data/models.dart';
import '../data/cloud_store.dart';
import '../data/session.dart';
import 'shared.dart';
import 'profile_badge.dart';
import 'wallet.dart';

Future<void> showPingrProfile(
  BuildContext context,
  User user, {
  Future<void> Function()? onChat,
}) async {
  final session = Scope.of(context);
  // Recents intentionally contain no badge. Match the current, authorized
  // directory record by immutable ID as well as username before displaying one.
  final store = session.store, viewer = session.active?.id;
  Future<ProfileBadge> currentBadge() async {
    if (store is! CloudStore || viewer == null || viewer != store.actor) return ProfileBadge.none;
    try {
      final rows = await store.findUsers(user.username);
      if (!identical(session.store, store) || viewer != session.active?.id || viewer != store.actor) {
        return ProfileBadge.none;
      }
      return rows.where((u) => u.id == user.id && u.username.toLowerCase() == user.username.toLowerCase())
          .firstOrNull?.badge ?? ProfileBadge.none;
    } catch (_) {
      return ProfileBadge.none;
    }
  }
  final badge = currentBadge();
  final canGift = session.active?.id != user.id && session.store.isCloud && !user.isBot;
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      minimum: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(child: Avatar(user: user, size: 72)),
          const SizedBox(height: 12),
          NameWithBadge(name: user.displayName, center: true,
              badge: FutureBuilder<ProfileBadge>(
                future: badge, initialData: user.badge,
                builder: (_, state) => ProfileBadgeMark(state.data ?? ProfileBadge.none),
              ), style: Theme.of(sheet).textTheme.titleLarge),
          Center(
            child: TextButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: '@${user.username}'));
                if (sheet.mounted) {
                  ScaffoldMessenger.of(sheet).showSnackBar(
                    const SnackBar(content: Text('Юзернейм скопирован')),
                  );
                }
              },
              icon: const Icon(CupertinoIcons.doc_on_doc, size: 16),
              label: Text('@${user.username}'),
            ),
          ),
          if (onChat != null)
            FilledButton(onPressed: () => Navigator.pop(sheet, 'chat'),
                child: const Text('Открыть чат')),
          if (canGift)
            OutlinedButton.icon(
              onPressed: () => Navigator.pop(sheet, 'gift'),
              icon: const Icon(CupertinoIcons.gift),
              label: const Text('Подарить'),
            ),
        ],
      ),
    ),
  );
  if (!context.mounted) return;
  if (choice == 'chat') await onChat?.call();
  if (choice == 'gift') {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => WalletPage(giftRecipient: user.username),
    ));
  }
}
