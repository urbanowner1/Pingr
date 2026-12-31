import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../data/models.dart';
import '../data/session.dart';
import 'auth.dart';
import 'dialog.dart';
import 'settings.dart';
import 'shared.dart';
import 'profile_badge.dart';
import 'user_profile.dart';
import 'motion.dart';
import 'search.dart';
import '../data/search_target.dart';
import 'bots.dart';
import '../data/stickers.dart';

Future<void> accounts(BuildContext context) async {
  final s = Scope.of(context);
  final choice = await showModalBottomSheet<int>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          for (final u in s.unlocked.values)
            ListTile(
              leading: Avatar(user: u),
              title: NameWithBadge(name: u.displayName,
                  badge: u.id == s.active?.id ? PublicProfileBadge(u.id) : ProfileIdentityMark(u.identity)),
              subtitle: Text('@${u.username}'),
              trailing: u.id == s.active?.id
                  ? const Icon(CupertinoIcons.checkmark)
                  : null,
              onTap: () => Navigator.pop(ctx, u.id),
            ),
          ListTile(
            leading: const Icon(CupertinoIcons.person_add),
            title: const Text('Войти в другой профиль'),
            onTap: () => Navigator.pop(ctx, -1),
          ),
          ListTile(
            leading: const Icon(CupertinoIcons.lock),
            title: const Text('Выйти из текущего профиля'),
            onTap: () => Navigator.pop(ctx, -2),
          ),
        ],
      ),
    ),
  );
  if (choice == null || !context.mounted) return;
  if (choice == -2) {
    await s.lock();
    return;
  }
  if (choice == -1) {
    final actor = s.active?.id, previous = s.beginAdditionalAccount();
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const AuthScreen(additional: true)),
    );
    await s.finishAdditionalAccount(previous, actor);
    return;
  }
  if (choice != s.active?.id) {
    try {
      await s.activate(s.unlocked[choice]!);
    } catch (e) {
      if (context.mounted) report(context, e);
    }
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeState();
}

class _HomeState extends State<HomeScreen> {
  ValueNotifier<int?>? requestNotifier;
  Timer? polling;
  bool searching = false, fatherSelected = false;
  String filter = 'all';
  List<Chat> get visibleChats => chats
      .where(
        (c) => filter == 'unread'
            ? c.unread > 0 || Scope.of(context).manualUnread(c.id)
            : filter == 'saved'
            ? c.isSelf
            : filter == 'personal' || filter == 'work'
            ? Scope.of(context).folder(c.id) == filter
            : true,
      )
      .toList();
  void settings() => Navigator.push(
    context,
    MaterialPageRoute(builder: (_) => const SettingsScreen()),
  );
  bool pollingBusy = false;
  Chat? selected;
  int generation = 0;
  List<Chat> chats = [];
  Map<int, User> users = {};
  bool loading = true;
  Object? error;
  bool initialized = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!initialized) {
      initialized = true;
      requestNotifier = Scope.of(context).requestedChat;
      requestNotifier!.addListener(_requested);
      refresh();
      final session = Scope.of(context);
      if (session.store.isCloud)
        polling = Timer.periodic(const Duration(seconds: 3), (_) async {
          if (pollingBusy ||
              !mounted ||
              !session.foreground ||
              ModalRoute.of(context)?.isCurrent == false)
            return;
          pollingBusy = true;
          try {
            await refresh();
          } finally {
            pollingBusy = false;
          }
        });
    }
  }

  @override
  void dispose() {
    requestNotifier?.removeListener(_requested);
    polling?.cancel();
    super.dispose();
  }

  void _requested() {
    if (mounted && requestNotifier?.value != null) unawaited(refresh());
  }

  Future<void> refresh() async {
    final s = Scope.of(context), token = ++generation;
    try {
      final id = s.active!.id;
      final rows = await s.store.chats(id, ''), people = await s.store.users();
      if (mounted && token == generation)
        setState(() {
          chats = rows;
          users = {for (final u in people) u.id: u};
          error = null;
          loading = false;
        });
      if (mounted && token == generation && requestNotifier?.value != null) {
        final id = requestNotifier!.value;
        final chat = rows.where((c) => c.id == id).firstOrNull;
        if (chat != null) {
          requestNotifier!.value = null;
          await open(chat);
        }
      }
    } catch (e) {
      if (mounted && token == generation)
        setState(() {
          error = e;
          loading = false;
        });
    }
  }

  Future<void> open(Chat chat) async {
    if (MediaQuery.sizeOf(context).width >= 860) {
      setState(() {
        selected = chat;
        fatherSelected = false;
      });
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DialogScreen(chat: chat, peer: users[chat.peerId]),
      ),
    );
    if (mounted) await refresh();
  }

  bool _openingSaved = false;

  Future<void> _openSaved() async {
    if (_openingSaved) return;
    final saved = chats.where((chat) => chat.isSelf).firstOrNull;
    if (saved != null) {
      await open(saved);
      return;
    }
    final session = Scope.of(context), store = session.store;
    final user = session.active;
    if (user == null) return;
    setState(() => _openingSaved = true);
    try {
      final id = await store.direct(user.id, user.id);
      if (!mounted || session.active?.id != user.id || !identical(session.store, store)) return;
      final chat = Chat.from({
        'id': id, 'title': 'Избранное', 'is_self': 1,
        'peer_id': user.id, 'unread': 0,
      });
      setState(() {
        users[user.id] = user;
        if (!chats.any((existing) => existing.id == id)) chats = [chat, ...chats];
      });
      await open(chat);
    } catch (error) {
      if (mounted) report(context, error);
    } finally {
      if (mounted) setState(() => _openingSaved = false);
    }
  }

  Widget _savedButton() => FilledButton.tonalIcon(
    onPressed: _openingSaved ? null : _openSaved,
    icon: const Icon(CupertinoIcons.bookmark, size: 17),
    label: const Text('Открыть Избранное'),
  );

  void startSearch() {
    setState(() => searching = true);
  }

  void closeSearch() {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => searching = false);
  }

  Future<void> openUser(User user) async {
    final s = Scope.of(context), store = s.store, owner = s.active?.id;
    if (owner == null) return;
    final chat = await directChat(store, owner, user);
    if (!mounted || s.active?.id != owner || !identical(s.store, store)) return;
    users[user.id] = user;
    await open(chat);
  }

  Future<void> openFather() async {
    final s = Scope.of(context);
    unawaited(s.setOption('fatherStarted', true).catchError((Object _) {}));
    if (MediaQuery.sizeOf(context).width >= 860) {
      setState(() {
        fatherSelected = true;
        selected = null;
      });
    } else {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => BotFatherScreen(onOpenBot: openUser)),
      );
      if (mounted) setState(() {});
    }
  }

  Future<void> chooseSearch(SearchTarget target) async {
    switch (target.kind) {
      case SearchKind.father:
        await openFather();
      case SearchKind.user:
        await openUser(target.user!);
      case SearchKind.chat:
        if (target.user != null) users[target.user!.id] = target.user!;
        await open(target.chat!);
    }
  }

  Future<void> compose() async {
    startSearch();
  }

  Widget fatherTile() {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: fatherSelected ? scheme.primaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(20),
      child: ListTile(
        key: const ValueKey('father-chat-tile'),
        leading: const CircleAvatar(child: Icon(CupertinoIcons.command)),
        title: const Row(
          children: [
            Flexible(child: Text('PingrFather')),
            BotBadge(),
          ],
        ),
        subtitle: const Text(
          'Создание и управление ботами',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        onTap: openFather,
      ),
    );
  }

  Future<void> chooseFolder(Chat chat, Session session) async {
    final value = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(title: Text('Действия с диалогом')),
            ListTile(
              leading: const Icon(CupertinoIcons.envelope_badge),
              title: const Text('Пометить непрочитанным'),
              onTap: () => Navigator.pop(ctx, '_unread'),
            ),
            for (final f in [
              ('', 'Без папки'),
              ('personal', 'Личные'),
              ('work', 'Работа'),
            ])
              ListTile(
                leading: const Icon(CupertinoIcons.folder),
                title: Text(f.$2),
                trailing: session.folder(chat.id) == f.$1
                    ? const Icon(CupertinoIcons.checkmark)
                    : null,
                onTap: () => Navigator.pop(ctx, f.$1),
              ),
          ],
        ),
      ),
    );
    if (value != null) {
      try {
        if (value == '_unread') {
          await session.markUnread(chat.id, true);
          if (mounted)
            setState(() {
              if (selected?.id == chat.id) selected = null;
            });
          return;
        }
        await session.setFolder(chat.id, value);
      } catch (e) {
        if (mounted) report(context, e);
      }
    }
  }

  Widget chatTile(Chat chat, Session session) {
    final scheme = Theme.of(context).colorScheme;
    final active = selected?.id == chat.id;
    final a = session.appearance;
    final typing =
        a.showTyping && !chat.isSelf && session.typing(chat.peerId, chat.id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: AnimatedContainer(
        duration: motionDuration(context, 180),
        decoration: BoxDecoration(
          color: active
              ? scheme.primaryContainer
              : chat.isSelf
              ? scheme.primary.withValues(alpha: .055)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(session.appearance.card),
          border: Border.all(
            color: active
                ? scheme.primary.withValues(alpha: .18)
                : Colors.transparent,
            width: .7,
          ),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(session.appearance.card),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => open(chat),
            onLongPress: () => chooseFolder(chat, session),
            onSecondaryTap: () => chooseFolder(chat, session),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: a.rowPadding,
              ),
              child: Row(
                children: [
                  if (a.showAvatars) ...[
                    GestureDetector(
                      onTap: users[chat.peerId] == null ? null : () =>
                          showPingrProfile(context, users[chat.peerId]!, onChat: () => open(chat)),
                      child: Avatar(
                      saved: chat.isSelf,
                      user: users[chat.peerId],
                      size: a.avatarSize,
                      online:
                          a.showPresence &&
                          !chat.isSelf &&
                          !chat.isBot &&
                          session.online(chat.peerId),
                      ),
                    ),
                    const SizedBox(width: 13),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: NameWithBadge(
                                name: chat.title,
                                badge: chat.isSelf ? null : PublicProfileBadge(chat.peerId),
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (chat.isBot || users[chat.peerId]?.isBot == true)
                              const BotBadge(),
                            if (chat.isSelf)
                              Icon(
                                CupertinoIcons.pin,
                                size: 13,
                                color: scheme.onSurfaceVariant,
                              ),
                            if (a.showBadges &&
                                !chat.isSelf &&
                                (chat.unread > 0 ||
                                    session.manualUnread(chat.id)) &&
                                !active)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 3,
                                ),
                                constraints: const BoxConstraints(minWidth: 21),
                                decoration: BoxDecoration(
                                  color: scheme.primary,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '${chat.unread > 0 ? chat.unread : 1}',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: scheme.onPrimary,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        if (a.showPreview) const SizedBox(height: 6),
                        if (a.showPreview)
                          EmojiText(
                            session
                                    .draft(session.active!.id, chat.id)
                                    .isNotEmpty
                                ? 'Черновик: ${session.draft(session.active!.id, chat.id)}'
                                : typing
                                ? 'Печатает…'
                                : chat.preview.isEmpty
                                ? (chat.isSelf
                                      ? 'Заметки, код и файлы'
                                      : 'Начните переписку')
                                : stickerLabel(chat.preview),
                            maxLines: a.previewLines,
                            overflow: TextOverflow.ellipsis,
                            size: 12,
                            color: typing
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget chatList(Session session) {
    if (searching)
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) closeSearch();
        },
        child: SearchPane(onPick: chooseSearch, onClose: closeSearch),
      );
    final showFather =
        session.option('fatherStarted', false) && filter == 'all';
    final fatherAt = visibleChats.isNotEmpty && visibleChats.first.isSelf
        ? 1
        : 0;
    final scheme = Theme.of(context).colorScheme;
    final user = session.active!;
    return ColoredBox(
      color: scheme.surfaceContainer,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 25, 14, 0),
            child: Row(
              children: [
                const PingrMark(size: 32),
                const SizedBox(width: 10),
                const Text(
                  'Pingr',
                  style: TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -.9,
                  ),
                ),
                const Spacer(),
                action('Настройки', CupertinoIcons.settings, settings),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 27, 16, 16),
            child: Row(
              children: [
                Text(
                  'Сообщения',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const Spacer(),
                IconButton.filledTonal(
                  tooltip: 'Новый диалог',
                  onPressed: compose,
                  style: IconButton.styleFrom(
                    backgroundColor: scheme.primaryContainer,
                    foregroundColor: scheme.onPrimaryContainer,
                  ),
                  icon: const Icon(CupertinoIcons.square_pencil, size: 19),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: TextField(
              key: const ValueKey('chat-search'),
              readOnly: true,
              showCursor: false,
              onTap: startSearch,
              decoration: const InputDecoration(
                prefixIcon: Icon(CupertinoIcons.search, size: 18),
                hintText: 'Поиск',
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final item in [
                    ('all', 'Все'),
                    ('unread', 'Непрочитанные'),
                    ('personal', 'Личные'),
                    ('work', 'Работа'),
                    ('saved', 'Заметки'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(
                          item.$2,
                          style: const TextStyle(fontSize: 11),
                        ),
                        showCheckmark: false,
                        selected: filter == item.$1,
                        onSelected: (_) => setState(() => filter = item.$1),
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : error != null && chats.isEmpty
                ? Center(
                    child: TextButton(
                      onPressed: refresh,
                      child: const Text('Повторить загрузку'),
                    ),
                  )
                : visibleChats.isEmpty && !showFather
                ? EmptyState(
                    icon: filter == 'unread'
                        ? CupertinoIcons.check_mark_circled
                        : CupertinoIcons.search,
                    title: filter == 'unread'
                        ? 'Всё прочитано'
                        : 'Ничего не найдено',
                    detail: filter == 'unread'
                        ? 'Новые сообщения появятся здесь.'
                        : 'Попробуйте другое название или слово из переписки.',
                    child: filter == 'all' || filter == 'saved' ? _savedButton() : null,
                  )
                : ValueListenableBuilder<int>(
                    valueListenable: session.presence,
                    builder: (_, __, ___) => RefreshIndicator(
                      onRefresh: refresh,
                      child: ListView.builder(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
                        itemCount: visibleChats.length + (showFather ? 1 : 0),
                        itemBuilder: (_, i) {
                          if (showFather && i == fatherAt) return fatherTile();
                          final index =
                              i - (showFather && i > fatherAt ? 1 : 0);
                          return chatTile(visibleChats[index], session);
                        },
                      ),
                    ),
                  ),
          ),
          const Divider(),
          if (session.store.isCloud &&
              (session.appearance.showConnection || error != null))
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
              child: Text(
                error == null
                    ? loading
                          ? 'Подключение…'
                          : 'Соединение установлено'
                    : 'Нет соединения с сервером',
                style: TextStyle(
                  fontSize: 10,
                  color: error == null ? scheme.onSurfaceVariant : scheme.error,
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Material(
              color: Colors.transparent,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => accounts(context),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(
                    children: [
                      Avatar(user: user, size: 35),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            NameWithBadge(
                              name: user.displayName,
                              badge: PublicProfileBadge(user.id),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '@${user.username}',
                              style: TextStyle(
                                fontSize: 11,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      action(
                        'Профили',
                        CupertinoIcons.chevron_up_chevron_down,
                        () => accounts(context),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = Scope.of(context);
    final scheme = Theme.of(context).colorScheme;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            startSearch(),
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): compose,
        const SingleActivator(LogicalKeyboardKey.comma, control: true):
            settings,
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (searching)
            closeSearch();
          else
            setState(() {
              selected = null;
              fatherSelected = false;
            });
        },
      },
      child: Scaffold(
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, box) {
              final wide = box.maxWidth >= 860;
              if (!wide) return chatList(session);
              return Padding(
                padding: EdgeInsets.zero,
                child: ClipRRect(
                  borderRadius: BorderRadius.zero,
                  child: Row(
                    children: [
                      SizedBox(
                        width: session.appearance.sidebarWidth
                            .clamp(280, box.maxWidth * .45)
                            .toDouble(),
                        child: MotionSwitcher(
                          child: KeyedSubtree(
                            key: ValueKey(searching),
                            child: chatList(session),
                          ),
                        ),
                      ),
                      VerticalDivider(width: 1, color: scheme.outlineVariant),
                      Expanded(
                        child: MotionSwitcher(
                          child: fatherSelected
                              ? BotFatherScreen(
                                  key: ValueKey('father-${session.active?.id}'),
                                  embedded: true,
                                  onClose: () =>
                                      setState(() => fatherSelected = false),
                                  onOpenBot: openUser,
                                )
                              : selected == null
                              ? EmptyState(
                                  icon: CupertinoIcons.chat_bubble_2,
                                  title: 'Выберите диалог',
                                  detail:
                                      'Откройте «Избранное», чтобы сохранить заметку или файл.',
                                  child: _savedButton(),
                                )
                              : DialogScreen(
                                  key: ValueKey(selected!.id),
                                  chat: selected!,
                                  peer: users[selected!.peerId],
                                  embedded: true,
                                  onChanged: refresh,
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
