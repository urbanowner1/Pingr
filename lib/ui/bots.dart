import 'dart:math';
import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../data/cloud_store.dart';
import '../data/bot_credentials.dart';
import '../data/saved_sessions.dart';
import '../data/session.dart';
import '../data/models.dart';
import '../data/search_target.dart';
import 'dialog.dart';
import 'shared.dart';
import 'bot_buttons.dart';
import 'motion.dart';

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
  final bool embedded;
  final VoidCallback? onClose;
  final Future<void> Function(User)? onOpenBot;
  const BotFatherScreen({
    super.key,
    this.embedded = false,
    this.onClose,
    this.onOpenBot,
  });
  @override
  State<BotFatherScreen> createState() => _BotFatherState();
}

class _BotFatherState extends State<BotFatherScreen> {
  final input = TextEditingController();
  final scroll = ScrollController();
  final history = <Map<String, dynamic>>[];
  bool initialized = false;
  bool started = false;
  Map<String, dynamic>? connectionBot;
  String? connectionToken;
  int credentialGeneration = 0;
  BotCredentials? get credentials {
    final s = session, store = cloud;
    if (s == null || store == null || owner == null) return null;
    return BotCredentials(
      s.credentialVault ?? const SystemCredentialVault(),
      store.config.url,
      owner!,
    );
  }

  bool get currentOwner => mounted && session?.active?.id == owner;

  Future<void> connection(Map<String, dynamic> bot, {String? token}) async {
    final storage = credentials;
    if (storage == null || !currentOwner) return;
    final generation = ++credentialGeneration;
    String? saved;
    try {
      if (token != null) await storage.save(bot['id'] as int, token);
      saved = token ?? await storage.read(bot['id'] as int);
    } catch (e) {
      if (currentOwner)
        report(
          context,
          'Не удалось сохранить токен в защищённом хранилище устройства',
        );
      saved = token;
    }
    if (!currentOwner || generation != credentialGeneration) return;
    setState(() {
      connectionBot = safeBot(bot);
      connectionToken = saved;
    });
    await session!.setOption('fatherConnection', safeBot(bot));
  }

  Future<void> importToken() async {
    final bot = connectionBot;
    if (bot == null) return;
    final controller = TextEditingController();
    final form = GlobalKey<FormState>();
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Сохранить существующий токен'),
        content: Form(
          key: form,
          child: TextFormField(
            controller: controller,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Токен PingrFather'),
            validator: (v) =>
                RegExp(r'^[a-f0-9]{64}$').hasMatch((v ?? '').trim())
                ? null
                : 'Нужны 64 символа 0–9, a–f',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate())
                Navigator.pop(ctx, controller.text.trim());
            },
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    controller.dispose();
    if (value != null && currentOwner) await connection(bot, token: value);
  }

  Widget connectionCard() {
    final bot = connectionBot, store = cloud;
    if (bot == null || store == null || !currentOwner) {
      return const SizedBox.shrink();
    }
    final url = botApiUrl(store.config.url);
    return Container(
      key: const ValueKey('father-credentials'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      color: Theme.of(context).colorScheme.surfaceContainer,
      constraints: const BoxConstraints(maxHeight: 210),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Подключение @${bot['username']}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            SelectableText('URL: $url', style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 6),
            if (connectionToken != null)
              SelectableText(
                'Токен: $connectionToken',
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              )
            else
              const Text(
                'Этот токен ещё не сохранён на устройстве. Вставь имеющийся или выдай новый.',
                style: TextStyle(fontSize: 12),
              ),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: () => copy(url, 'URL'),
                  child: const Text('Копировать URL'),
                ),
                if (connectionToken != null)
                  TextButton(
                    onPressed: () => copy(connectionToken!, 'Токен'),
                    child: const Text('Копировать токен'),
                  ),
                TextButton(
                  onPressed: importToken,
                  child: Text(
                    connectionToken == null
                        ? 'Сохранить токен'
                        : 'Заменить сохранённый',
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  int? owner;
  Session? session;
  static const actions = [
    {'action': 'new', 'label': 'Создать бота'},
    {'action': 'list', 'label': 'Мои боты'},
    {'action': 'help', 'label': 'Помощь'},
  ];
  Map<String, dynamic> safeBot(Map<String, dynamic> b) => {
    'id': b['id'],
    'username': b['username'] ?? '',
    'display_name': b['display_name'] ?? '',
    'enabled': b['enabled'] == true,
  };
  Map<String, dynamic> button(
    String action,
    String label, [
    Map<String, dynamic>? bot,
  ]) => {
    'action': action,
    'label': label,
    if (bot != null) 'bot': safeBot(bot),
  };
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (initialized) return;
    initialized = true;
    session = Scope.of(context);
    owner = session!.active?.id;
    started = session!.option('fatherBotStarted', false);
    final saved = session!.option<List>('fatherHistory', const []);
    for (final raw in saved.take(100)) {
      if (raw is Map && raw['text'] is String && raw['mine'] is bool) {
        final buttons = <Map<String, dynamic>>[];
        for (final action
            in raw['buttons'] is List ? raw['buttons'] as List : const []) {
          if (action is Map &&
              action['action'] is String &&
              action['label'] is String) {
            final bot = action['bot'] is Map
                ? Map<String, dynamic>.from(action['bot'] as Map)
                : null;
            buttons.add(
              button(
                action['action'] as String,
                action['label'] as String,
                bot,
              ),
            );
          }
        }
        history.add({
          'mine': raw['mine'],
          'text': raw['text'],
          'at': raw['at'] is int ? raw['at'] : 0,
          'buttons': buttons,
        });
      }
    }
    started = started || history.any((message) => message['mine'] == true);
    if (history.isEmpty)
      history.add({
        'mine': false,
        'text': status,
        'at': DateTime.now().millisecondsSinceEpoch,
        'buttons': started ? actions : const <Map<String, dynamic>>[],
      });
    unawaited(
      session!.setOption('fatherStarted', true).catchError((Object _) {}),
    );
    persist();
    bottom();
    final last = session!.option<Map>('fatherConnection', const {});
    if (last['id'] is int)
      unawaited(connection(Map<String, dynamic>.from(last)));
  }

  void persist() {
    final s = session;
    if (s == null || s.active?.id != owner) return;
    unawaited(
      s.setOption('fatherHistory', history.toList()).catchError((Object _) {}),
    );
  }

  void bottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && scroll.hasClients) scroll.jumpTo(0);
    });
  }

  void say(
    String text, {
    bool mine = false,
    List<Map<String, dynamic>> buttons = const [],
  }) {
    if (!mounted || session?.active?.id != owner) return;
    // Issued credentials are shown only in their copy dialog, never in history.
    final safe = text.replaceAll(
      RegExp(r'\b[a-f0-9]{64}\b', caseSensitive: false),
      '[токен скрыт]',
    );
    setState(() {
      history.add({
        'mine': mine,
        'text': safe,
        'at': DateTime.now().millisecondsSinceEpoch,
        'buttons': buttons,
      });
      if (history.length > 100) history.removeRange(0, history.length - 100);
    });
    persist();
    bottom();
  }

  List<Map<String, dynamic>> botButtons(Map<String, dynamic> bot) => [
    button('open', 'Открыть чат', bot),
    button('manage', 'Управление', bot),
    button('credentials', 'URL и токен', bot),
    button('home', '← Назад'),
  ];
  Future<void> inline(Map<String, dynamic> action) async {
    if (busy) return;
    final bot = action['bot'] is Map
        ? Map<String, dynamic>.from(action['bot'] as Map)
        : null;
    switch (action['action']) {
      case 'home':
        say('Что сделаем?', buttons: actions);
      case 'new':
        command('/newbot');
      case 'list':
        command('/mybots');
      case 'help':
        command('/help');
      case 'docs':
        await documentation();
      case 'open':
        if (bot != null) await open(bot);
      case 'manage':
        if (bot != null)
          say(
            'Управление @${bot['username']}',
            buttons: [
              button('open', 'Открыть чат', bot),
              button('url', 'URL API'),
              button('token', 'Новый токен', bot),
              button(
                'toggle',
                bot['enabled'] == true ? 'Выключить' : 'Включить',
                bot,
              ),
              button('list', '← Назад'),
            ],
          );
      case 'credentials':
        if (bot != null) await connection(bot);
      case 'url':
        await issued(null);
      case 'token':
        if (bot != null) await rotate(bot);
      case 'toggle':
        if (bot != null) await toggle(bot);
    }
  }

  List<Map<String, dynamic>> bots = [];
  bool busy = false;
  static const welcome =
      'Привет! Я PingrFather. Создам бота и выдам URL Ryadom Bot API и токен. Python-бот получает сообщения сам — свой HTTP-сервер и домен не нужны.\n\n/newbot — создать бота\n/mybots — мои боты\n/help — документация';
  String status = welcome;
  CloudStore? get cloud {
    final store = Scope.of(context).store;
    return store is CloudStore ? store : null;
  }

  @override
  void dispose() {
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  String errorText(Object e) => e is CloudFailure && e.code == 'PGRST202'
      ? 'Владелец сервера должен применить миграцию 005_bot_polling.sql после 004 и развернуть функцию pingr-bot-api. Инструкция — в документации.'
      : e.toString().replaceFirst(RegExp(r'^FormatException:\s*'), '');
  Future<void> list() async {
    final store = cloud;
    if (store == null) {
      say('Создание ботов доступно в облачном профиле.', buttons: actions);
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
              : 'Твои боты. Нажми «URL и токен»: реквизиты останутся видны над полем ввода. Токены сохраняются в защищённом хранилище этого устройства.';
        });
      if (mounted) {
        say(status, buttons: bots.isEmpty ? actions : const []);
        for (final bot in bots)
          say(
            '@${bot['username']} · ${bot['display_name']} · ${bot['enabled'] == true ? 'Включён' : 'Выключен'}',
            buttons: botButtons(bot),
          );
      }
    } catch (e) {
      if (mounted)
        say(
          errorText(e),
          buttons: [
            button('list', 'Повторить'),
            button('docs', 'Документация'),
          ],
        );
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
    if (value != null && token != null) {
      final id = value['id'];
      final matches = bots.where((b) => b['id'] == id);
      await connection(matches.isEmpty ? value : matches.first, token: token);
      if (!currentOwner) return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          token == null ? 'URL Ryadom Bot API' : 'Бот готов к подключению',
        ),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('URL выдаётся Ryadom автоматически:'),
                const SizedBox(height: 8),
                SelectableText(url),
                TextButton.icon(
                  onPressed: () => copy(url, 'URL'),
                  icon: const Icon(CupertinoIcons.doc_on_clipboard),
                  label: const Text('Скопировать URL'),
                ),
                if (token != null) ...[
                  const SizedBox(height: 14),
                  const Text('Токен бота'),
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
                    'Токен доступен в панели подключения и хранится только на этом устройстве. Не публикуй его. На другом устройстве вставь его вручную или перевыпусти.',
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
      if (mounted)
        say(
          'Бот @${result['username']} создан. Реквизиты выданы в отдельном окне.',
          buttons: botButtons({...result, 'enabled': true}),
        );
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
        await issued({...bot, ...result});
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
      final user = User.from({
        ...bot,
        'email': '',
        'avatar_path': 'preset/0',
        'is_bot': true,
      });
      if (widget.onOpenBot != null) {
        await widget.onOpenBot!(user);
        return;
      }
      final owner = session.active!.id;
      final chat = await directChat(store, owner, user);
      if (!mounted ||
          session.active?.id != owner ||
          !identical(session.store, store))
        return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => DialogScreen(chat: chat, peer: user),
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

  void start() {
    if (!busy && !started) command('/start');
  }

  void command(String value) {
    if (busy) return;
    final text = value.trim();
    if (text.isEmpty) return;
    if (!started) {
      setState(() => started = true);
      // A local bot menu must respond immediately, even while disk writes queue.
      unawaited(
        session!.setOption('fatherBotStarted', true).catchError((Object error) {
          if (mounted) report(context, error);
        }),
      );
    }
    input.clear();
    say(text, mine: true);
    switch (text.toLowerCase()) {
      case '/newbot':
        create();
      case '/mybots':
        list();
      case '/start':
        say(welcome, buttons: actions);
      case '/help':
        say(
          'Создай бота кнопкой ниже. PingrFather выдаст URL и токен. Python-пример и настройка сервера описаны в документации.',
          buttons: [
            button('new', 'Создать бота'),
            button('list', 'Мои боты'),
            button('docs', 'Документация'),
          ],
        );
      default:
        say(
          'Выбери действие под сообщением или введи /newbot, /mybots, /help.',
          buttons: actions,
        );
    }
  }

  Widget line(Map<String, dynamic> message, double width) {
    final mine = message['mine'] == true,
        scheme = Theme.of(context).colorScheme;
    final buttons = started
        ? (message['buttons'] as List).cast<Map<String, dynamic>>()
        : const <Map<String, dynamic>>[];
    final time = DateTime.fromMillisecondsSinceEpoch(message['at'] as int);
    final maximum = min(600.0, width * .9);
    final measure = TextPainter(
      text: TextSpan(
        text: message['text'] as String,
        style: Theme.of(context).textTheme.bodyMedium,
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: max(1.0, maximum - 28));
    final bubbleWidth = mine
        ? (measure.width + 28).clamp(60.0, maximum).toDouble()
        : maximum;
    measure.dispose();
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        key: ValueKey('father-message-${message['at']}-${message['mine']}'),
        constraints: BoxConstraints(maxWidth: bubbleWidth),
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: mine ? scheme.primary : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(18),
          border: mine
              ? null
              : Border.all(color: scheme.outlineVariant, width: .6),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            SelectableText(
              message['text'] as String,
              style: TextStyle(
                color: mine ? scheme.onPrimary : scheme.onSurface,
              ),
            ),
            if (buttons.isNotEmpty) ...[
              const SizedBox(height: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final action in buttons)
                    BotInlineButton(
                      key: ValueKey(
                        'father-inline-${action['action']}-${(action['bot'] as Map?)?['id'] ?? ''}',
                      ),
                      label: action['label'] as String,
                      onPressed: busy ? null : () => inline(action),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 5),
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}',
                style: TextStyle(
                  fontSize: 10,
                  color: (mine ? scheme.onPrimary : scheme.onSurfaceVariant)
                      .withValues(alpha: .75),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    key: const ValueKey('father-dialog'),
    appBar: AppBar(
      leading: widget.embedded
          ? IconButton(
              tooltip: 'Закрыть диалог',
              onPressed: widget.onClose,
              icon: const Icon(CupertinoIcons.chevron_left),
            )
          : null,
      title: const Row(
        children: [
          CircleAvatar(
            radius: 18,
            child: Icon(CupertinoIcons.command, size: 20),
          ),
          SizedBox(width: 10),
          Flexible(child: Text('PingrFather')),
          BotBadge(),
        ],
      ),
      actions: [
        IconButton(
          tooltip: 'Помощь',
          onPressed: () => command('/help'),
          icon: const Icon(CupertinoIcons.question_circle),
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          connectionCard(),
          if (busy) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: LayoutBuilder(
              builder: (_, box) => ListView.builder(
                controller: scroll,
                reverse: true,
                padding: const EdgeInsets.all(14),
                itemCount: history.length,
                itemBuilder: (_, i) {
                  final index = history.length - 1 - i;
                  return MotionEntry(
                    key: ValueKey(
                      'father-entry-${history[index]['at']}-$index',
                    ),
                    child: line(history[index], box.maxWidth),
                  );
                },
              ),
            ),
          ),
          const Divider(height: 1),
          if (!started)
            BotStartBar(
              key: const ValueKey('father-start'),
              onStart: busy ? null : start,
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('father-input'),
                      controller: input,
                      enabled: !busy,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.send,
                      decoration: const InputDecoration(
                        hintText: 'Сообщение или команда',
                      ),
                      onSubmitted: command,
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    tooltip: 'Отправить команду',
                    onPressed: busy ? null : () => command(input.text),
                    icon: const Icon(CupertinoIcons.paperplane),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}
