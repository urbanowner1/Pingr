import 'dart:math';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../data/cloud_store.dart';
import '../data/session.dart';
import '../data/models.dart';
import 'dialog.dart';
import 'shared.dart';

String newBotKey() {
  const alphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-';
  final random = Random.secure();
  return List.generate(
    48,
    (_) => alphabet[random.nextInt(alphabet.length)],
  ).join();
}

class BotFatherScreen extends StatefulWidget {
  const BotFatherScreen({super.key});
  @override
  State<BotFatherScreen> createState() => _BotFatherState();
}

class _BotFatherState extends State<BotFatherScreen> {
  final input = TextEditingController();
  List<Map<String, dynamic>> bots = [];
  bool busy = false;
  String status =
      'Привет! Я PingrFather. Создаю ботов Pingr и подключаю их к Python-серверам.\n\n/newbot — создать бота\n/mybots — мои боты\n/help — документация';
  CloudStore? get cloud {
    final store = Scope.of(context).store;
    return store is CloudStore ? store : null;
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> list() async {
    final store = cloud;
    if (store == null) {
      setState(
        () => status =
            'Создание ботов доступно в облачном профиле. Стикеры работают и локально.',
      );
      return;
    }
    setState(() => busy = true);
    try {
      final value = (await store.featureRpc('my_bots') as List)
          .map((b) => Map<String, dynamic>.from(b as Map))
          .toList();
      if (mounted)
        setState(() {
          bots = value;
          status = bots.isEmpty
              ? 'У тебя пока нет ботов. Нажми «Создать бота».'
              : 'Твои боты. Открой диалог или измени подключение. API-ключи в списке не показываются.';
        });
    } catch (e) {
      if (mounted) {
        setState(
          () => status = e is CloudFailure && e.code == 'PGRST202'
              ? 'На сервере нужна миграция 004_bots.sql и функция pingr-bot. Инструкция — по кнопке «Документация».'
              : 'Не удалось получить ботов. Проверь подключение.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> configure([Map<String, dynamic>? bot]) async {
    final store = cloud;
    if (store == null) {
      await list();
      return;
    }
    final name = TextEditingController(
      text: bot?['display_name'] as String? ?? '',
    );
    final handle = TextEditingController(
      text: bot?['username'] as String? ?? '',
    );
    final url = TextEditingController(text: bot?['endpoint'] as String? ?? '');
    final key = TextEditingController(text: bot == null ? newBotKey() : '');
    final form = GlobalKey<FormState>();
    bool saving = false, enabled = bot?['enabled'] != false;
    final owner = Scope.of(context).active?.id;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(
            bot == null ? 'Создать бота' : 'Подключение @${bot['username']}',
          ),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Form(
                key: form,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (bot == null) ...[
                      TextFormField(
                        controller: name,
                        decoration: const InputDecoration(
                          labelText: 'Название',
                        ),
                        maxLength: 80,
                        validator: (v) =>
                            (v ?? '').trim().isEmpty ? 'Укажи название' : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: handle,
                        decoration: const InputDecoration(
                          labelText: '@username, оканчивается на bot',
                        ),
                        validator: (v) =>
                            RegExp(
                                  r'^[a-z][a-z0-9_]{2,23}$',
                                ).hasMatch(v ?? '') &&
                                (v ?? '').endsWith('bot')
                            ? null
                            : '3–24 символа a–z, 0–9, _, в конце bot',
                      ),
                      const SizedBox(height: 12),
                    ],
                    TextFormField(
                      controller: url,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: 'URL',
                        hintText: 'https://example.com/api/pingrbot',
                      ),
                      validator: (v) {
                        final u = Uri.tryParse(v?.trim() ?? '');
                        return u != null &&
                                u.scheme == 'https' &&
                                u.host.contains('.') &&
                                u.userInfo.isEmpty &&
                                !u.hasQuery &&
                                !u.hasFragment &&
                                (!u.hasPort || u.port == 443)
                            ? null
                            : 'Нужен HTTPS URL без ключа, параметров и логина';
                      },
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: key,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        labelText: bot == null
                            ? 'API-ключ'
                            : 'Новый API-ключ (пусто — оставить)',
                        suffixIcon: IconButton(
                          tooltip: 'Скопировать ключ',
                          icon: const Icon(CupertinoIcons.doc_on_clipboard),
                          onPressed: () async {
                            await Clipboard.setData(
                              ClipboardData(text: key.text),
                            );
                            if (ctx.mounted)
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'Ключ скопирован. Укажи его в PINGR_BOT_API_KEY на Python-сервере.',
                                  ),
                                ),
                              );
                          },
                        ),
                      ),
                      validator: (v) =>
                          bot != null && (v ?? '').isEmpty ||
                              (v ?? '').length >= 16 && (v ?? '').length <= 4096
                          ? null
                          : 'Ключ от 16 до 4096 символов',
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Скопируй ключ до сохранения: повторно показать его нельзя. URL должен быть разрешён владельцем сервера Pingr. Сообщения этому боту передаются на указанный URL.',
                      style: TextStyle(fontSize: 12),
                    ),
                    if (bot != null)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Бот включён'),
                        value: enabled,
                        onChanged: saving
                            ? null
                            : (v) => update(() => enabled = v),
                      ),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: const Text('Отмена'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      if (!form.currentState!.validate()) return;
                      update(() => saving = true);
                      try {
                        if (Scope.of(context).active?.id != owner)
                          throw const FormatException('Аккаунт изменился');
                        await store.featureRpc(
                          bot == null ? 'bot_create' : 'bot_update',
                          {
                            if (bot != null) 'p_bot': bot['id'],
                            if (bot == null) 'p_name': name.text.trim(),
                            if (bot == null) 'p_username': handle.text.trim(),
                            'p_url': url.text.trim(),
                            'p_api': key.text.isEmpty ? null : key.text,
                            if (bot != null) 'p_enabled': enabled,
                          },
                        );
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (mounted) await list();
                      } catch (e) {
                        if (ctx.mounted) {
                          report(ctx, e);
                          update(() => saving = false);
                        }
                      }
                    },
              child: Text(saving ? 'Сохранение…' : 'Сохранить'),
            ),
          ],
        ),
      ),
    );
    // Dialog exit animations can still hold the text fields for one frame.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    name.dispose();
    handle.dispose();
    url.dispose();
    key.dispose();
  }

  Future<void> open(Map<String, dynamic> bot) async {
    final session = Scope.of(context), store = cloud;
    if (store == null || session.active == null) return;
    try {
      final id = await store.direct(session.active!.id, bot['id'] as int);
      final chats = await store.chats(session.active!.id, '');
      final chat = chats.firstWhere((c) => c.id == id);
      if (mounted)
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => DialogScreen(
              chat: chat,
              peer: User.from({
                ...bot,
                'email': '',
                'avatar_path': 'preset/0',
                'is_bot': true,
              }),
            ),
          ),
        );
    } catch (e) {
      if (mounted) report(context, e);
    }
  }

  Future<void> documentation() async {
    try {
      await launchUrl(
        Uri.parse('https://urbanowner1.github.io/Pingr/bots.html'),
        mode: LaunchMode.externalApplication,
      );
    } catch (e) {
      if (mounted) report(context, e);
    }
  }

  void command(String value) {
    input.clear();
    switch (value.trim().toLowerCase()) {
      case '/newbot':
        configure();
      case '/mybots':
        list();
      case '/help':
        documentation();
      default:
        setState(
          () => status =
              'Команды: /newbot — создать, /mybots — мои боты, /help — документация.',
        );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: pingrBar(
      context,
      title: const Row(
        children: [
          Icon(CupertinoIcons.command),
          SizedBox(width: 10),
          Text('PingrFather'),
          BotBadge(),
        ],
      ),
    ),
    body: bounded(
      Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Text(status),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonal(
                      onPressed: busy ? null : () => configure(),
                      child: const Text('Создать бота'),
                    ),
                    OutlinedButton(
                      onPressed: busy ? null : list,
                      child: const Text('Мои боты'),
                    ),
                    TextButton(
                      onPressed: documentation,
                      child: const Text('Документация'),
                    ),
                  ],
                ),
                if (busy) const LinearProgressIndicator(),
                for (final bot in bots)
                  Card(
                    margin: const EdgeInsets.only(top: 12),
                    child: ListTile(
                      title: Row(
                        children: [
                          Flexible(child: Text(bot['display_name'] as String)),
                          const BotBadge(),
                        ],
                      ),
                      subtitle: Text(
                        '@${bot['username']} · ${bot['enabled'] == true ? 'Включён' : 'Выключен'}',
                      ),
                      onTap: () => open(bot),
                      trailing: IconButton(
                        tooltip: 'Настроить бота',
                        icon: const Icon(CupertinoIcons.slider_horizontal_3),
                        onPressed: () => configure(bot),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              controller: input,
              decoration: InputDecoration(
                hintText: '/newbot',
                suffixIcon: IconButton(
                  tooltip: 'Отправить команду',
                  onPressed: () => command(input.text),
                  icon: const Icon(CupertinoIcons.paperplane),
                ),
              ),
              onSubmitted: command,
            ),
          ),
        ],
      ),
    ),
  );
}
