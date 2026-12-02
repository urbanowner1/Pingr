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

// Kept for older source integrations. Bot tokens are now generated on the server.
String newBotKey() {
  const alphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-';
  final random = Random.secure();
  return List.generate(
    48,
    (_) => alphabet[random.nextInt(alphabet.length)],
  ).join();
}

String botApiUrl(String projectUrl) =>
    '${projectUrl.replaceFirst(RegExp(r'/$'), '')}/functions/v1/pingr-bot-api';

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
      'Привет! Я PingrFather. Создам бота и выдам URL Pingr Bot API и токен. Python-бот получает сообщения сам — свой HTTP-сервер и домен не нужны.\n\n/newbot — создать бота\n/mybots — мои боты\n/help — документация';
  CloudStore? get cloud {
    final store = Scope.of(context).store;
    return store is CloudStore ? store : null;
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  String errorText(Object e) => e is CloudFailure && e.code == 'PGRST202'
      ? 'Владелец сервера должен применить миграцию 005_bot_polling.sql после 004 и развернуть функцию pingr-bot-api. Инструкция — в документации.'
      : e.toString().replaceFirst(RegExp(r'^FormatException:\s*'), '');
  Future<void> list() async {
    final store = cloud;
    if (store == null) {
      setState(() => status = 'Создание ботов доступно в облачном профиле.');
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
              ? 'Ботов пока нет. Нажми «Создать бота».'
              : 'Твои боты. URL можно скопировать снова, токен показывается только при выдаче. Для старого бота выбери «Перевыпустить токен» — он перейдёт на новый API.';
        });
    } catch (e) {
      if (mounted) setState(() => status = errorText(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> copy(String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (mounted)
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$label скопирован')));
  }

  Future<void> issued(Map<String, dynamic>? value) async {
    final store = cloud;
    if (store == null) return;
    final url = botApiUrl(store.config.url), token = value?['token'] as String?;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          token == null ? 'URL Pingr Bot API' : 'Бот готов к подключению',
        ),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('URL выдаётся Pingr автоматически:'),
                const SizedBox(height: 8),
                SelectableText(url),
                TextButton.icon(
                  onPressed: () => copy(url, 'URL'),
                  icon: const Icon(CupertinoIcons.doc_on_clipboard),
                  label: const Text('Скопировать URL'),
                ),
                if (token != null) ...[
                  const SizedBox(height: 14),
                  const Text('Токен · сохрани сейчас'),
                  const SizedBox(height: 8),
                  SelectableText(
                    token,
                    style: const TextStyle(fontFamily: 'monospace'),
                  ),
                  TextButton.icon(
                    onPressed: () => copy(token, 'Токен'),
                    icon: const Icon(CupertinoIcons.lock),
                    label: const Text('Скопировать токен'),
                  ),
                  const Text(
                    'Повторно показать этот токен нельзя. Не публикуй его и не отправляй в переписку.',
                  ),
                ],
                const SizedBox(height: 14),
                const Text(
                  'Укажи URL и токен в окружении Python-примера и запусти bot.py. Свой сервер не нужен; компьютер или другое устройство с Python должно оставаться включённым.',
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: documentation, child: const Text('Инструкция')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Готово'),
          ),
        ],
      ),
    );
  }

  Future<void> create() async {
    final store = cloud;
    if (store == null) {
      await list();
      return;
    }
    final name = TextEditingController(), handle = TextEditingController();
    final form = GlobalKey<FormState>();
    bool saving = false;
    final owner = Scope.of(context).active?.id;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('Создать бота'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Form(
                key: form,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: name,
                      decoration: const InputDecoration(labelText: 'Название'),
                      maxLength: 80,
                      validator: (v) =>
                          (v ?? '').trim().isEmpty ? 'Укажи название' : null,
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: handle,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: '@username, оканчивается на bot',
                      ),
                      validator: (v) =>
                          RegExp(r'^[a-z][a-z0-9_]{2,23}$').hasMatch(v ?? '') &&
                              (v ?? '').endsWith('bot')
                          ? null
                          : '3–24 символа a–z, 0–9, _, в конце bot',
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'PingrFather сам выдаст URL и токен. Вставлять URL своего сервера не нужно.',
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
                        final value = Map<String, dynamic>.from(
                          await store.featureRpc('bot_new', {
                                'p_name': name.text.trim(),
                                'p_username': handle.text.trim(),
                              })
                              as Map,
                        );
                        if (ctx.mounted) Navigator.pop(ctx, value);
                      } catch (e) {
                        if (ctx.mounted) {
                          report(ctx, errorText(e));
                          update(() => saving = false);
                        }
                      }
                    },
              child: Text(saving ? 'Создание…' : 'Создать'),
            ),
          ],
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    name.dispose();
    handle.dispose();
    if (result != null && mounted) {
      await issued(result);
      if (mounted) await list();
    }
  }

  Future<void> rotate(Map<String, dynamic> bot) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Выдать новый токен?'),
        content: const Text(
          'Старый токен и прежнее подключение перестанут работать. Укажи новый токен в Python-боте.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Перевыпустить'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted || cloud == null) return;
    try {
      final result = Map<String, dynamic>.from(
        await cloud!.featureRpc('bot_token', {'p_bot': bot['id']}) as Map,
      );
      if (mounted) {
        await issued(result);
        if (mounted) await list();
      }
    } catch (e) {
      if (mounted) report(context, errorText(e));
    }
  }

  Future<void> toggle(Map<String, dynamic> bot) async {
    try {
      await cloud!.featureRpc('bot_toggle', {
        'p_bot': bot['id'],
        'p_enabled': bot['enabled'] != true,
      });
      if (mounted) await list();
    } catch (e) {
      if (mounted) report(context, errorText(e));
    }
  }

  Future<void> open(Map<String, dynamic> bot) async {
    final session = Scope.of(context), store = cloud;
    if (store == null || session.active == null) return;
    try {
      final id = await store.direct(session.active!.id, bot['id'] as int);
      final chat = (await store.chats(
        session.active!.id,
        '',
      )).firstWhere((c) => c.id == id);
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
      if (mounted) report(context, errorText(e));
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
        create();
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
                      onPressed: busy ? null : create,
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
                      trailing: PopupMenuButton<String>(
                        tooltip: 'Управление ботом',
                        onSelected: (value) {
                          switch (value) {
                            case 'url':
                              issued(null);
                            case 'token':
                              rotate(bot);
                            case 'toggle':
                              toggle(bot);
                          }
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            value: 'url',
                            child: Text('Скопировать URL API'),
                          ),
                          const PopupMenuItem(
                            value: 'token',
                            child: Text('Перевыпустить токен'),
                          ),
                          PopupMenuItem(
                            value: 'toggle',
                            child: Text(
                              bot['enabled'] == true ? 'Выключить' : 'Включить',
                            ),
                          ),
                        ],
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
