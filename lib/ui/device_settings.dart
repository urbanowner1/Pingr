import 'dart:async';
import 'dart:io';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../data/app_lock.dart';
import '../data/device_runtime.dart';
import '../data/media_cache.dart';
import '../data/session.dart';
import '../data/updates.dart';
import '../app_info.dart';
import 'shared.dart';

class DeviceSettings extends StatefulWidget {
  const DeviceSettings({super.key});
  @override
  State<DeviceSettings> createState() => _DeviceSettingsState();
}

class _DeviceSettingsState extends State<DeviceSettings> {
  CacheInfo? info;
  bool busy = false;
  Future<void> stats() async {
    final s = Scope.of(context);
    final value = await MediaCache(s.store, s.active!.id).info();
    if (mounted) setState(() => info = value);
  }

  Future<void> set(String key, Object value) async {
    try {
      await Scope.of(context).setOption(key, value);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) report(context, e);
    }
  }

  Future<void> configurePin() async {
    final lock = servicesOf(Scope.of(context))?.lock;
    if (lock == null) return;
    final value = await pinDialog(
      context,
      'Новый PIN',
      'Введите 6 цифр',
      confirm: true,
    );
    if (value == null) return;
    try {
      await lock.configure(value);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) report(context, e);
    }
  }

  Future<void> turn() async {
    final s = Scope.of(context), vault = s.credentialVault;
    if (vault == null) {
      report(context, const FormatException('Защищённое хранилище недоступно'));
      return;
    }
    final url = TextEditingController(text: s.option('turnUrl', '')),
        user = TextEditingController(
          text: await vault.read(s.secretKey('turn.user')) ?? '',
        ),
        pass = TextEditingController();
    if (!mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('TURN для сложных сетей'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Без TURN используются прямое соединение и STUN. Учётные данные TURN сохраняются в защищённом хранилище этого устройства.',
              ),
              TextField(
                controller: url,
                decoration: const InputDecoration(
                  labelText: 'turn:host:3478 или turns:host:5349',
                ),
              ),
              TextField(
                controller: user,
                decoration: const InputDecoration(
                  labelText: 'Имя пользователя',
                ),
              ),
              TextField(
                controller: pass,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Пароль (пусто — оставить прежний)',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
    if (ok == true) {
      try {
        final text = url.text.trim();
        if (text.isNotEmpty &&
            !RegExp(
              r'^turns?:[a-zA-Z0-9.\-\[\]:]+(?:\?transport=(?:udp|tcp))?$',
            ).hasMatch(text))
          throw const FormatException('Укажите адрес TURN без пароля в URL');
        await vault.write(s.secretKey('turn.user'), user.text.trim());
        if (pass.text.isNotEmpty)
          await vault.write(s.secretKey('turn.password'), pass.text);
        await s.setOption('turnUrl', text);
        if (mounted) setState(() {});
      } catch (e) {
        if (mounted) report(context, e);
      }
    }
    url.dispose();
    user.dispose();
    pass.dispose();
  }

  Widget section(String title, List<Widget> children) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
          child: Text(title, style: Theme.of(context).textTheme.labelLarge),
        ),
        Card(child: Column(children: children)),
      ],
    ),
  );
  @override
  Widget build(BuildContext context) {
    final s = Scope.of(context), service = servicesOf(s), lock = service?.lock;
    return Scaffold(
      appBar: AppBar(title: const Text('Устройство и связь')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (service?.nativeWarning.isNotEmpty == true)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(service!.nativeWarning),
              ),
            ),
          section('Уведомления', [
            SwitchListTile(
              title: const Text('Уведомления о сообщениях'),
              subtitle: Text(
                Platform.isAndroid
                    ? 'В фоне Android проверяет сообщения примерно раз в 15 минут или реже. Ограничения энергосбережения могут увеличить задержку.'
                    : 'Получение работает, пока Ryadom запущен, в том числе в трее.',
              ),
              value: s.option('notifications', false),
              onChanged: (v) async {
                try {
                  if (v &&
                      service != null &&
                      !await service.notifications.requestPermission())
                    throw const FormatException(
                      'Разрешите уведомления в настройках системы',
                    );
                  await set('notifications', v);
                  await service?.refreshNotifications();
                } catch (e) {
                  if (context.mounted) report(context, e);
                }
              },
            ),
            if (Platform.isWindows)
              SwitchListTile(
                title: const Text('Сворачивать в трей при закрытии'),
                subtitle: const Text(
                  'Для полного выхода используйте меню значка Ryadom в трее.',
                ),
                value: s.option('closeToTray', true),
                onChanged: (v) => set('closeToTray', v),
              ),
          ]),
          section('Автозагрузка и память', [
            SwitchListTile(
              title: const Text('Медиа по Wi-Fi / Ethernet'),
              value: s.option('autoWifi', true),
              onChanged: (v) => set('autoWifi', v),
            ),
            SwitchListTile(
              title: const Text('Медиа по мобильной сети'),
              value: s.option('autoCellular', false),
              onChanged: (v) => set('autoCellular', v),
            ),
            ListTile(
              title: const Text('Лимит скачанного кэша'),
              trailing: DropdownButton<int>(
                value: s.option('cacheMb', 256),
                items: [64, 128, 256, 512, 1024]
                    .map(
                      (n) => DropdownMenuItem(value: n, child: Text('$n МБ')),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) set('cacheMb', v);
                },
              ),
            ),
            ListTile(
              leading: const Icon(CupertinoIcons.folder),
              title: Text(
                info == null
                    ? 'Размер кэша'
                    : '${(info!.bytes / 1024 / 1024).toStringAsFixed(1)} МБ · ${info!.files} файлов',
              ),
              trailing: TextButton(
                onPressed: stats,
                child: const Text('Посчитать'),
              ),
            ),
            ListTile(
              leading: const Icon(CupertinoIcons.trash),
              title: const Text('Очистить скачанный кэш'),
              subtitle: const Text(
                'Облачные сообщения, локальные оригиналы, аккаунты и настройки сохранятся.',
              ),
              onTap: busy
                  ? null
                  : () async {
                      final yes = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Очистить скачанные файлы?'),
                          content: const Text(
                            'При следующем открытии вложения будут скачаны заново.',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx, false),
                              child: const Text('Отмена'),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(ctx, true),
                              child: const Text('Очистить'),
                            ),
                          ],
                        ),
                      );
                      if (yes != true) return;
                      setState(() => busy = true);
                      try {
                        await MediaCache(s.store, s.active!.id).clear();
                        await stats();
                      } catch (e) {
                        if (context.mounted) report(context, e);
                      } finally {
                        if (mounted) setState(() => busy = false);
                      }
                    },
            ),
          ]),
          section('Блокировка приложения', [
            ListTile(
              leading: const Icon(CupertinoIcons.lock),
              title: Text(
                lock?.enabled == true ? 'Изменить PIN' : 'Задать PIN из 6 цифр',
              ),
              subtitle: const Text(
                'При запуске, уходе Android в фон и сворачивании Windows в трей. Это блокировка интерфейса, не шифрование файлов.',
              ),
              onTap: lock == null ? null : configurePin,
            ),
            SwitchListTile(
              title: const Text('Биометрия / Windows Hello'),
              value: lock?.biometricEnabled ?? false,
              onChanged: lock?.enabled != true
                  ? null
                  : (v) async {
                      try {
                        await lock!.setBiometric(v);
                        if (mounted) setState(() {});
                      } catch (e) {
                        if (context.mounted) report(context, e);
                      }
                    },
            ),
            if (lock?.enabled == true)
              ListTile(
                title: const Text('Отключить блокировку'),
                onTap: () async {
                  final pin = await pinDialog(
                    context,
                    'Отключить блокировку',
                    'Введите текущий PIN',
                  );
                  if (pin == null) return;
                  try {
                    await lock!.disable(pin);
                    if (mounted) setState(() {});
                  } catch (e) {
                    if (context.mounted) report(context, e);
                  }
                },
              ),
            if (lock?.enabled == true)
              ListTile(
                title: const Text('Заблокировать сейчас'),
                onTap: () => lock!.lock(),
              ),
          ]),
          section('Звонки и обновления', [
            ListTile(
              leading: const Icon(CupertinoIcons.phone),
              title: const Text('Голосовые звонки / TURN'),
              subtitle: Text(
                s.option('turnUrl', '').isEmpty
                    ? 'Прямое соединение через STUN. Входящие — пока оба клиента запущены.'
                    : 'TURN настроен',
              ),
              onTap: turn,
            ),
            if (servicesOf(s)?.lock.enabled ?? false) ...[
              ListTile(
                leading: const Icon(CupertinoIcons.timer),
                title: const Text('Автоблокировка по бездействию'),
                subtitle: Text(servicesOf(s)!.lock.idleLabel),
                onTap: () async {
                  final lock = servicesOf(s)!.lock;
                  final value = await showModalBottomSheet<int>(
                    context: context,
                    showDragHandle: true,
                    builder: (ctx) => SafeArea(
                      child: RadioGroup<int>(
                        groupValue: lock.idleMinutes,
                        onChanged: (v) => Navigator.pop(ctx, v),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final m in appLockIdleChoices)
                              RadioListTile<int>(
                                value: m,
                                title: Text(
                                  m == 0 ? 'Блокировать сразу' : '$m мин',
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                  if (value == null) return;
                  try {
                    await lock.setIdleTimeout(value);
                    if (mounted) setState(() {});
                  } catch (e) {
                    if (mounted) report(context, e);
                  }
                },
              ),
              ListTile(
                leading: const Icon(CupertinoIcons.lock_rotation),
                title: const Text('Сменить PIN'),
                onTap: () async {
                  final lock = servicesOf(s)!.lock;
                  final current = await pinDialog(
                    context,
                    'Текущий PIN',
                    'Введите 6 цифр',
                  );
                  if (current == null || !mounted) return;
                  final next = await pinDialog(
                    context,
                    'Новый PIN',
                    'Введите 6 цифр',
                    confirm: true,
                  );
                  if (next == null) return;
                  try {
                    await lock.changePin(current, next);
                    if (mounted) setState(() {});
                  } catch (e) {
                    if (mounted) report(context, e);
                  }
                },
              ),
            ],
            ListTile(
              leading: const Icon(CupertinoIcons.arrow_down_circle),
              title: const Text('Обновления Ryadom'),
              subtitle: const Text('Версия $pingrVersion · сборка $pingrBuild'),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const UpdatesScreen()),
              ),
            ),
          ]),
        ],
      ),
    );
  }
}

Future<String?> pinDialog(
  BuildContext context,
  String title,
  String hint, {
  bool confirm = false,
}) async {
  final input = TextEditingController(), repeat = TextEditingController();
  String? error;
  final value = await showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, update) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: input,
              autofocus: true,
              obscureText: true,
              keyboardType: TextInputType.number,
              maxLength: 6,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(labelText: hint, errorText: error),
            ),
            if (confirm)
              TextField(
                controller: repeat,
                obscureText: true,
                keyboardType: TextInputType.number,
                maxLength: 6,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(labelText: 'Повторите PIN'),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () {
              if (input.text.length != 6 ||
                  (confirm && input.text != repeat.text)) {
                update(() => error = 'Проверьте 6 цифр и повтор PIN');
                return;
              }
              Navigator.pop(ctx, input.text);
            },
            child: const Text('Продолжить'),
          ),
        ],
      ),
    ),
  );
  input.dispose();
  repeat.dispose();
  return value;
}

class UpdatesScreen extends StatefulWidget {
  const UpdatesScreen({super.key});
  @override
  State<UpdatesScreen> createState() => _UpdatesState();
}

class _UpdatesState extends State<UpdatesScreen> {
  final service = UpdateService();
  ReleaseUpdate? release;
  bool busy = false;
  double? progress;
  String? error;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Обновления')),
    body: ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const Text('Ryadom $pingrVersion · сборка $pingrBuild'),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: busy
              ? null
              : () async {
                  setState(() {
                    busy = true;
                    error = null;
                  });
                  try {
                    final r = await service.check();
                    if (mounted) setState(() => release = r);
                  } catch (e) {
                    if (mounted) setState(() => error = e.toString());
                  } finally {
                    if (mounted) setState(() => busy = false);
                  }
                },
          icon: const Icon(CupertinoIcons.refresh),
          label: const Text('Проверить обновления'),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(error!),
          ),
        if (release != null) ...[
          const SizedBox(height: 20),
          Text(
            release!.available
                ? 'Доступна сборка ${release!.build}'
                : 'Установлена последняя сборка',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          Text(release!.notes),
          if (release!.available)
            Padding(
              padding: const EdgeInsets.only(top: 20),
              child: FilledButton(
                onPressed: busy
                    ? null
                    : () async {
                        setState(() {
                          busy = true;
                          error = null;
                          progress = 0;
                        });
                        try {
                          final file = await service.download(release!, (v) {
                            if (mounted) setState(() => progress = v);
                          });
                          if (!mounted) return;
                          final yes = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Установить обновление?'),
                              content: const Text(
                                'SHA-256 проверен. Откроется системный установщик. Устанавливайте поверх текущей версии.',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx, false),
                                  child: const Text('Позже'),
                                ),
                                FilledButton(
                                  onPressed: () => Navigator.pop(ctx, true),
                                  child: const Text('Установить'),
                                ),
                              ],
                            ),
                          );
                          if (yes == true) {
                            await service.install(file);
                            if (Platform.isWindows && context.mounted)
                              await servicesOf(Scope.of(context))?.shutdown();
                          }
                        } catch (e) {
                          if (mounted) setState(() => error = e.toString());
                        } finally {
                          if (mounted)
                            setState(() {
                              busy = false;
                              progress = null;
                            });
                        }
                      },
                child: const Text('Скачать и установить'),
              ),
            ),
        ],
        if (progress != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: LinearProgressIndicator(value: progress),
          ),
      ],
    ),
  );
}

class AppLockGate extends StatefulWidget {
  final AppLock lock;
  final Widget child;
  const AppLockGate({super.key, required this.lock, required this.child});
  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> {
  String pin = '';
  String? error;
  Timer? ticker;
  bool shake = false;
  @override
  void initState() {
    super.initState();
    ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.lock.locked) setState(() {});
    });
  }

  @override
  void dispose() {
    ticker?.cancel();
    super.dispose();
  }

  bool get blocked => widget.lock.busy || widget.lock.delaySeconds > 0;

  void _feedback() {
    HapticFeedback.mediumImpact();
    setState(() => shake = true);
    Future<void>.delayed(const Duration(milliseconds: 380), () {
      if (mounted) setState(() => shake = false);
    });
  }

  Future<void> _submit() async {
    if (blocked || pin.length != 6) return;
    final guess = pin;
    setState(() {
      pin = '';
      error = null;
    });
    try {
      final yes = await widget.lock.verify(guess);
      if (!mounted) return;
      if (!yes) {
        _feedback();
        setState(() {
          error = widget.lock.delaySeconds > 0
              ? 'Слишком много попыток'
              : 'Неверный PIN · осталось ${widget.lock.attemptsLeft}';
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  void _digit(String d) {
    if (blocked || pin.length >= 6) return;
    HapticFeedback.selectionClick();
    setState(() {
      error = null;
      pin += d;
    });
    if (pin.length == 6) _submit();
  }

  void _backspace() {
    if (blocked || pin.isEmpty) return;
    setState(() {
      error = null;
      pin = pin.substring(0, pin.length - 1);
    });
  }

  Future<void> unlockBio() async {
    if (blocked) return;
    try {
      final yes = await widget.lock.unlockBiometric();
      if (mounted && !yes) setState(() => error = 'Не удалось разблокировать');
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.lock,
    builder: (context, _) => Stack(
      fit: StackFit.expand,
      children: [
        ExcludeFocus(
          excluding: widget.lock.locked,
          child: Offstage(offstage: widget.lock.locked, child: widget.child),
        ),
        if (widget.lock.locked) _lockScreen(context),
      ],
    ),
  );

  Widget _lockScreen(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final wide = MediaQuery.sizeOf(context).width >= 520;
    return Material(
      color: scheme.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0, -0.75),
            radius: 1.15,
            colors: [
              scheme.primary.withValues(alpha: 0.16),
              scheme.surface,
            ],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: AnimatedSlide(
                duration: const Duration(milliseconds: 320),
                offset: shake ? const Offset(0.03, 0) : Offset.zero,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 380),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 76,
                        height: 76,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: scheme.primaryContainer,
                        ),
                        child: Icon(
                          CupertinoIcons.lock_fill,
                          size: 34,
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        'Ryadom заблокирован',
                        style: text.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        widget.lock.biometricEnabled
                            ? 'Введите PIN или подтвердите через Windows Hello'
                            : 'Введите 6-значный PIN',
                        textAlign: TextAlign.center,
                        style: text.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 26),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: List.generate(6, (i) {
                          final filled = i < pin.length;
                          return AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            margin: const EdgeInsets.symmetric(horizontal: 6),
                            width: wide ? 16 : 14,
                            height: wide ? 16 : 14,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: filled ? scheme.primary : Colors.transparent,
                              border: Border.all(
                                color: filled
                                    ? scheme.primary
                                    : scheme.outline.withValues(alpha: 0.5),
                                width: 1.5,
                              ),
                            ),
                          );
                        }),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 40,
                        child: widget.lock.delaySeconds > 0
                            ? Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'Повторите через ${widget.lock.delaySeconds} с',
                                    style: text.bodyMedium?.copyWith(
                                      color: scheme.error,
                                    ),
                                  ),
                                ],
                              )
                            : error != null
                            ? Text(
                                error!,
                                textAlign: TextAlign.center,
                                style: text.bodyMedium?.copyWith(
                                  color: scheme.error,
                                ),
                              )
                            : null,
                      ),
                      GestureDetector(
                        onTap: widget.lock.biometricEnabled ? unlockBio : null,
                        onLongPress: widget.lock.biometricEnabled
                            ? unlockBio
                            : null,
                        child: _Keypad(
                          enabled: !blocked,
                          onDigit: _digit,
                          onBackspace: _backspace,
                          bioEnabled: widget.lock.biometricEnabled,
                          onBio: unlockBio,
                          idleLabel: widget.lock.idleLabel,
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Keypad extends StatelessWidget {
  final bool enabled;
  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;
  final bool bioEnabled;
  final VoidCallback onBio;
  final String? idleLabel;
  const _Keypad({
    required this.enabled,
    required this.onDigit,
    required this.onBackspace,
    required this.bioEnabled,
    required this.onBio,
    this.idleLabel,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        for (final row in const [
          ['1', '2', '3'],
          ['4', '5', '6'],
          ['7', '8', '9'],
        ])
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final d in row)
                _KeyButton(label: d, onTap: enabled ? () => onDigit(d) : null),
            ],
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _KeyButton(
              icon: bioEnabled ? CupertinoIcons.lock_shield : null,
              label: bioEnabled ? null : ' ',
              onTap: bioEnabled && enabled ? onBio : null,
            ),
            _KeyButton(
              label: '0',
              onTap: enabled ? () => onDigit('0') : null,
            ),
            _KeyButton(
              icon: CupertinoIcons.delete_left,
              onTap: enabled ? onBackspace : null,
            ),
          ],
        ),
        if (idleLabel != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              'Автоблокировка: $idleLabel',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}

class _KeyButton extends StatelessWidget {
  final String? label;
  final IconData? icon;
  final VoidCallback? onTap;
  const _KeyButton({this.label, this.icon, this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.all(6),
      child: SizedBox(
        width: 76,
        height: 62,
        child: Material(
          color: onTap == null
              ? scheme.surfaceContainerHighest.withValues(alpha: 0.4)
              : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Center(
              child: icon != null
                  ? Icon(icon, color: scheme.onSurface)
                  : Text(
                      label ?? '',
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(fontWeight: FontWeight.w500),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
