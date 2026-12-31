import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../data/models.dart';
import '../data/session.dart';
import 'profile_badge.dart';
import 'wallet.dart';

Future<void> showPingrProfile(
  BuildContext context,
  User user, {
  Future<void> Function()? onChat,
}) async {
  final session = Scope.of(context);
  final identity = freshProfileIdentity(session, user);
  final canGift = session.active?.id != user.id && session.store.isCloud && !user.isBot;
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      minimum: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: SingleChildScrollView(
        child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FutureBuilder<ProfileIdentity>(
            future: identity,
            builder: (_, state) => ProfileIdentityCard(
              user: user, identity: state.data ?? emptyProfileIdentity,
            ),
          ),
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
