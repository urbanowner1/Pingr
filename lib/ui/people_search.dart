import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../data/models.dart';
import '../data/session.dart';
import 'shared.dart';
import 'bots.dart';

class PeopleSearch extends StatefulWidget {
  const PeopleSearch({super.key});
  @override
  State<PeopleSearch> createState() => _PeopleSearchState();
}

class _PeopleSearchState extends State<PeopleSearch> {
  Timer? debounce;
  int generation = 0;
  bool busy = false;
  String query = '';
  Object? error;
  List<User> people = [];
  @override
  void dispose() {
    debounce?.cancel();
    super.dispose();
  }

  void search(String value) {
    query = value.trim().replaceFirst(RegExp(r'^@'), '');
    debounce?.cancel();
    final token = ++generation;
    setState(() {
      error = null;
      busy = query.length >= 3;
      people = [];
    });
    if (!busy) return;
    debounce = Timer(const Duration(milliseconds: 350), () async {
      final s = Scope.of(context);
      try {
        final result = await s.store.findUsers(query);
        if (mounted && token == generation)
          setState(() {
            people = result.where((u) => u.id != s.active?.id).toList();
            busy = false;
          });
      } catch (e) {
        if (mounted && token == generation)
          setState(() {
            error = e;
            busy = false;
          });
      }
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: pingrBar(context, title: const Text('Люди и боты')),
    body: bounded(
      Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(20),
            child: TextField(
              autofocus: true,
              autocorrect: false,
              decoration: const InputDecoration(
                hintText: '@имя пользователя',
                prefixIcon: Icon(CupertinoIcons.search),
              ),
              onChanged: search,
            ),
          ),
          ListTile(
            key: const ValueKey('father-search-result'),
            leading: const Icon(CupertinoIcons.command),
            title: const Row(children: [Text('PingrFather'), BotBadge()]),
            subtitle: const Text('Создание ботов · официальный помощник Pingr'),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const BotFatherScreen()),
            ),
          ),
          Expanded(
            child: busy
                ? const Center(child: CircularProgressIndicator())
                : error != null
                ? Center(
                    child: TextButton(
                      onPressed: () => search(query),
                      child: const Text('Повторить поиск'),
                    ),
                  )
                : people.isEmpty
                ? SingleChildScrollView(
                    child: EmptyState(
                      icon: CupertinoIcons.person_2,
                      title: query.length < 3
                          ? 'Введите имя пользователя'
                          : 'Профиль не найден',
                      detail:
                          'Минимум 3 символа. Человек должен зарегистрироваться в том же проекте Pingr.',
                    ),
                  )
                : ListView(
                    children: [
                      for (final u in people)
                        ListTile(
                          leading: Avatar(user: u),
                          title: Row(
                            children: [
                              Flexible(child: Text(u.displayName)),
                              if (u.isBot) const BotBadge(),
                            ],
                          ),
                          subtitle: Text('@${u.username}'),
                          onTap: () => Navigator.pop(context, u),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    ),
  );
}
