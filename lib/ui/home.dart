import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../data/models.dart';
import '../data/session.dart';
import 'auth.dart';
import 'dialog.dart';
import 'settings.dart';
import 'shared.dart';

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
              title: Text(u.displayName),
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
    s.lock();
    return;
  }
  if (choice == -1) {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const AuthScreen(additional: true)),
    );
    return;
  }
  if (choice != s.active?.id) await s.activate(s.unlocked[choice]!);
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeState();
}

class _HomeState extends State<HomeScreen> {
  String query = '';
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
      refresh();
    }
  }

  Future<void> refresh() async {
    final s = Scope.of(context), token = ++generation;
    try {
      final id = s.active!.id;
      final rows = await s.store.chats(id, query),
          people = await s.store.users();
      if (mounted && token == generation)
        setState(() {
          chats = rows;
          users = {for (final u in people) u.id: u};
          error = null;
          loading = false;
        });
    } catch (e) {
      if (mounted && token == generation)
        setState(() {
          error = e;
          loading = false;
        });
    }
  }

  Future<void> open(Chat chat) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => DialogScreen(chat: chat)),
    );
    if (mounted) await refresh();
  }

  Future<void> compose() async {
    final s = Scope.of(context), user = s.active!;
    final others = users.values.where((u) => u.id != user.id).toList();
    final chosen = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Text(
                'Новый диалог',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
            ),
            for (final u in others)
              ListTile(
                leading: Avatar(user: u),
                title: Text(u.displayName),
                subtitle: Text('@${u.username}'),
                onTap: () => Navigator.pop(ctx, u.id),
              ),
            ListTile(
              leading: const Icon(CupertinoIcons.person_add),
              title: const Text('Добавить профиль на устройство'),
              onTap: () => Navigator.pop(ctx, -1),
            ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    if (chosen == -1) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const AuthScreen(additional: true)),
      );
      return;
    }
    try {
      final id = await s.store.direct(user.id, chosen);
      final chat = (await s.store.chats(
        user.id,
        '',
      )).firstWhere((c) => c.id == id);
      if (mounted) await open(chat);
    } catch (e) {
      if (mounted) report(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Scope.of(context);
    return Scaffold(
      appBar: pingrBar(
        context,
        title: const Text(
          'Pingr',
          style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: -1),
        ),
        actions: [
          action('Профили', CupertinoIcons.person_2, () => accounts(context)),
          action(
            'Настройки',
            CupertinoIcons.settings,
            () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SettingsScreen()),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Новый диалог',
        onPressed: compose,
        child: const Icon(CupertinoIcons.square_pencil),
      ),
      body: bounded(
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
              child: Text(
                'Чаты',
                style: Theme.of(context).textTheme.headlineLarge?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                decoration: const InputDecoration(
                  prefixIcon: Icon(CupertinoIcons.search),
                  hintText: 'Поиск по чатам и сообщениям',
                ),
                onChanged: (v) {
                  query = v;
                  refresh();
                },
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: loading
                  ? const Center(child: CircularProgressIndicator())
                  : error != null
                  ? Center(
                      child: TextButton(
                        onPressed: refresh,
                        child: const Text('Повторить загрузку'),
                      ),
                    )
                  : chats.isEmpty
                  ? const Center(child: Text('Совпадений нет'))
                  : ValueListenableBuilder<int>(
                      valueListenable: s.presence,
                      builder: (_, __, ___) => ListView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 90),
                        itemCount: chats.length,
                        itemBuilder: (_, i) {
                          final c = chats[i];
                          final typing = !c.isSelf && s.typing(c.peerId, c.id);
                          return Card(
                            child: ListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 6,
                              ),
                              leading: Avatar(
                                saved: c.isSelf,
                                user: users[c.peerId],
                                online: !c.isSelf && s.online(c.peerId),
                              ),
                              title: Text(c.title),
                              subtitle: Text(
                                typing
                                    ? 'Печатает…'
                                    : c.preview.isEmpty
                                    ? (c.isSelf
                                          ? 'Заметки, код и файлы'
                                          : 'Начните переписку')
                                    : c.preview,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: c.isSelf
                                  ? const Icon(CupertinoIcons.pin, size: 17)
                                  : c.unread > 0
                                  ? Badge(label: Text('${c.unread}'))
                                  : null,
                              onTap: () => open(c),
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
