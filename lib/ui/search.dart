import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../data/models.dart';
import '../data/session.dart';
import '../data/search_target.dart';
import 'shared.dart';
import 'profile_badge.dart';

List<SearchTarget> recentSearches(Session session) {
  final raw = session.option<List>('recentSearches', const []);
  return raw
      .map(SearchTarget.fromMap)
      .whereType<SearchTarget>()
      .take(20)
      .toList();
}

Future<void> rememberSearch(Session session, SearchTarget target) =>
    session.setOption('recentSearches', [
      target.toMap(),
      ...recentSearches(
        session,
      ).where((v) => v.key != target.key).take(19).map((v) => v.toMap()),
    ]);

class SearchPane extends StatefulWidget {
  final Future<void> Function(SearchTarget) onPick;
  final VoidCallback onClose;
  const SearchPane({super.key, required this.onPick, required this.onClose});
  @override
  State<SearchPane> createState() => _SearchPaneState();
}

class _SearchPaneState extends State<SearchPane> {
  final input = TextEditingController();
  Timer? debounce;
  int generation = 0;
  bool busy = false, opening = false;
  String query = '';
  String? error;
  List<User> people = [];
  List<Chat> chats = [];
  Map<int, User> peers = {};
  @override
  void dispose() {
    debounce?.cancel();
    input.dispose();
    super.dispose();
  }

  void search(String value) {
    final s = Scope.of(context), targetStore = s.store, owner = s.active?.id;
    debounce?.cancel();
    final token = ++generation;
    query = value.trim();
    setState(() {
      error = null;
      people = [];
      chats = [];
      busy = query.isNotEmpty;
    });
    if (query.isEmpty || owner == null) return;
    final needle = query.replaceFirst(RegExp(r'^@'), '');
    debounce = Timer(const Duration(milliseconds: 300), () async {
      final result = await Future.wait([
        (needle.length >= 3 || !targetStore.isCloud
                ? targetStore.findUsers(needle)
                : Future.value(<User>[]))
            .then<Object>((v) => v)
            .catchError((Object e) => e),
        targetStore
            .chats(owner, query)
            .then<Object>((v) => v)
            .catchError((Object e) => e),
        targetStore.users().then<Object>((v) => v).catchError((Object e) => e),
      ]);
      if (!mounted ||
          token != generation ||
          s.active?.id != owner ||
          !identical(s.store, targetStore))
        return;
      setState(() {
        busy = false;
        people = result[0] is List<User>
            ? (result[0] as List<User>).where((u) => u.id != owner).toList()
            : [];
        chats = result[1] is List<Chat> ? result[1] as List<Chat> : [];
        peers = {
          for (final u
              in result[2] is List<User> ? result[2] as List<User> : <User>[])
            u.id: u,
        };
        if (result[0] is! List<User> || result[1] is! List<Chat>)
          error =
              'Часть результатов недоступна. Проверьте соединение и повторите поиск.';
      });
    });
  }

  Future<void> pick(SearchTarget target) async {
    if (opening) return;
    final s = Scope.of(context), owner = s.active?.id;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => opening = true);
    try {
      await rememberSearch(s, target).catchError((Object _) {});
      if (s.active?.id == owner) await widget.onPick(target);
    } catch (e) {
      if (mounted) report(context, e);
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  Widget tile(SearchTarget target, {bool recent = false}) => ListTile(
    key: ValueKey(
      target.kind == SearchKind.father
          ? 'father-search-result'
          : 'search-${target.key}',
    ),
    leading: target.kind == SearchKind.father
        ? const CircleAvatar(child: Icon(CupertinoIcons.command))
        : Avatar(
            user: target.user,
            saved: target.chat?.isSelf == true,
            label: target.title,
          ),
    title: Row(
      children: [
        Flexible(
          child: Text(
            target.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (target.chat != null && target.chat!.isSelf == false)
          PublicProfileBadge(target.chat!.peerId)
        else if (target.user != null && !recent)
          ProfileIdentityMark(target.user!.identity),
        if (target.isBot) const BotBadge(),
      ],
    ),
    subtitle: Text(
      target.kind == SearchKind.father
          ? 'Официальный помощник Pingr'
          : target.user != null
          ? '@${target.user!.username}'
          : 'Найдено в переписке',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
    onTap: opening ? null : () => pick(target),
    trailing: target.user != null || recent
        ? Row(mainAxisSize: MainAxisSize.min, children: [
            if (target.user != null)
              IconButton(tooltip: 'Открыть профиль',
                icon: const Icon(CupertinoIcons.person_crop_circle),
                onPressed: () => showProfileSummary(context, target.user!)),
            if (recent)
              IconButton(
                tooltip: 'Убрать из недавних',
                icon: const Icon(CupertinoIcons.xmark, size: 16),
                onPressed: () async {
                  final s = Scope.of(context);
                  await s.setOption('recentSearches', recentSearches(s)
                      .where((v) => v.key != target.key)
                      .map((v) => v.toMap()).toList());
                  if (mounted) setState(() {});
                },
              ),
          ])
        : null,
  );
  Widget heading(String text, {bool clear = false}) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 16, 10, 6),
    child: Row(
      children: [
        Expanded(
          child: Text(text, style: Theme.of(context).textTheme.labelLarge),
        ),
        if (clear)
          TextButton(
            onPressed: () async {
              await Scope.of(
                context,
              ).setOption('recentSearches', <Map<String, dynamic>>[]);
              if (mounted) setState(() {});
            },
            child: const Text('Очистить'),
          ),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) {
    final recent = recentSearches(Scope.of(context));
    final recentFather = recent.any((t) => t.kind == SearchKind.father);
    final foundPeers = chats.map((c) => c.peerId).toSet();
    final globalPeople = people
        .where((u) => !foundPeers.contains(u.id))
        .toList();
    return Material(
      key: const ValueKey('search-pane'),
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 14, 14, 10),
              child: Row(
                children: [
                  IconButton(
                    key: const ValueKey('close-search'),
                    tooltip: 'Закрыть поиск',
                    onPressed: widget.onClose,
                    icon: const Icon(CupertinoIcons.chevron_left),
                  ),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('global-search'),
                      controller: input,
                      autofocus: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      onChanged: search,
                      decoration: InputDecoration(
                        hintText: 'Люди, боты и сообщения',
                        prefixIcon: const Icon(CupertinoIcons.search, size: 18),
                        suffixIcon: query.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Очистить запрос',
                                onPressed: () {
                                  input.clear();
                                  search('');
                                },
                                icon: const Icon(
                                  CupertinoIcons.xmark,
                                  size: 16,
                                ),
                              ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (busy || opening) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: ListView(
                children: [
                  heading(
                    query.isEmpty && recentFather
                        ? 'Недавние'
                        : query.isEmpty
                        ? 'Боты Pingr'
                        : 'Результаты поиска',
                    clear: query.isEmpty && recentFather,
                  ),
                  tile(
                    const SearchTarget.father(),
                    recent: query.isEmpty && recentFather,
                  ),
                  if (query.isEmpty) ...[
                    if (!recentFather)
                      heading('Недавние', clear: recent.isNotEmpty),
                    for (final target in recent.where(
                      (t) => t.kind != SearchKind.father,
                    ))
                      tile(target, recent: true),
                    if (recent.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(20),
                        child: Text(
                          'Здесь появятся люди и боты, которых вы открывали из поиска.',
                        ),
                      ),
                  ] else ...[
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(error!),
                      ),
                    if (globalPeople.isNotEmpty) heading('Люди и боты'),
                    for (final user in globalPeople)
                      tile(SearchTarget.user(user)),
                    if (chats.isNotEmpty) heading('В переписках'),
                    for (final chat in chats)
                      tile(SearchTarget.chat(chat, peers[chat.peerId])),
                    if (!busy && people.isEmpty && chats.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          query.replaceFirst('@', '').length < 3
                              ? 'Для поиска по @имени введите минимум 3 символа.'
                              : 'Других результатов нет. Попробуйте другое имя или слово.',
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
