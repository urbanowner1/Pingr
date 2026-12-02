import 'package:flutter/material.dart';
import '../data/search_target.dart';
import '../data/session.dart';
import 'bots.dart';
import 'dialog.dart';
import 'search.dart';

/// Standalone/mobile entry point. Desktop Home embeds the same SearchPane.
class PeopleSearch extends StatelessWidget {
  const PeopleSearch({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SearchPane(
      onClose: () => Navigator.maybePop(context),
      onPick: (target) async {
        if (target.kind == SearchKind.father) {
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const BotFatherScreen()),
          );
          return;
        }
        final s = Scope.of(context), store = s.store, owner = s.active?.id;
        if (owner == null) return;
        final chat =
            target.chat ?? await directChat(store, owner, target.user!);
        if (!context.mounted ||
            s.active?.id != owner ||
            !identical(s.store, store))
          return;
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => DialogScreen(chat: chat, peer: target.user),
          ),
        );
      },
    ),
  );
}
