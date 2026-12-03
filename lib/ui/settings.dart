import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../app_info.dart';
import '../data/i18n.dart';
import '../data/session.dart';
import 'chat_surface.dart';
import 'device_settings.dart';
import 'preference_catalog.dart';
import 'shared.dart';
import 'brand_footer.dart';
import 'motion.dart';

Future<void> _persist(BuildContext context) async {
  try {
    await Scope.of(context).save();
  } catch (e) {
    if (context.mounted) report(context, e);
  }
}

void _apply(
  BuildContext context,
  String key,
  Object value, {
  bool save = true,
}) {
  final s = Scope.of(context);
  s.appearance = Appearance({...s.appearance.json(), key: value});
  s.update();
  if (save) _persist(context);
}

Future<void> _reset(BuildContext context, [PreferenceGroup? group]) async {
  final yes = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(
        group == null ? 'Сбросить настройки?' : 'Сбросить этот раздел?',
      ),
      content: const Text(
        'Будут возвращены стандартные параметры интерфейса. Переписка и файлы сохранятся.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Сбросить'),
        ),
      ],
    ),
  );
  if (yes != true || !context.mounted) return;
  final s = Scope.of(context),
      defaults = Appearance({}).json(),
      next = s.appearance.json();
  if (group == null) {
    s.appearance = Appearance({});
  } else {
    for (final spec in preferenceSpecs.where((v) => v.group == group)) {
      next[spec.key] = defaults[spec.key];
    }
    s.appearance = Appearance(next);
  }
  s.update();
  await _persist(context);
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsState();
}

class _SettingsState extends State<SettingsScreen> {
  final search = TextEditingController();
  PreferenceGroup? selected;
  String query = '';
  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void open(PreferenceGroup group, bool wide) {
    if (wide)
      setState(() => selected = group);
    else
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => PreferencesPage(group: group)),
      );
  }

  Widget profile() {
    final user = Scope.of(context).active!,
        scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Scope.of(context).appearance.card),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [scheme.primaryContainer, scheme.surfaceContainer],
        ),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: .65),
          width: .7,
        ),
      ),
      child: Row(
        children: [
          Avatar(user: user, size: 50),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  user.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '@${user.username}',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: scheme.primary, fontSize: 12),
                ),
              ],
            ),
          ),
          action('Скопировать имя', CupertinoIcons.doc_on_doc, () async {
            await Clipboard.setData(ClipboardData(text: '@${user.username}'));
            if (mounted)
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Имя пользователя скопировано')),
              );
          }),
        ],
      ),
    );
  }

  Widget navigation(bool wide) {
    final scheme = Theme.of(context).colorScheme;
    final names = groupNames(context.s);
    final matches = preferenceSpecs
        .where(
          (s) => '${s.title} ${s.detail} ${names[s.group]}'
              .toLowerCase()
              .contains(query.toLowerCase()),
        )
        .toList();
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        profile(),
        const SizedBox(height: 20),
        TextField(
          controller: search,
          onChanged: (v) => setState(() => query = v.trim()),
          decoration: InputDecoration(
            hintText: 'Найти настройку',
            prefixIcon: const Icon(CupertinoIcons.search, size: 18),
            suffixIcon: query.isEmpty
                ? null
                : action('Очистить поиск', CupertinoIcons.xmark, () {
                    search.clear();
                    setState(() => query = '');
                  }),
          ),
        ),
        const SizedBox(height: 22),
        if (query.isNotEmpty && !wide) ...[
          Text(
            'НАЙДЕНО ${matches.length}',
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              fontSize: 10,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.1,
            ),
          ),
          const SizedBox(height: 12),
          if (matches.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text('Попробуйте «фон», «шрифт» или «клавиатура».'),
            ),
          for (final spec in matches)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _PreferenceTile(spec: spec),
            ),
        ] else ...[
          Text(
            'ПЕРСОНАЛИЗАЦИЯ',
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              fontSize: 10,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.2,
            ),
          ),
          const SizedBox(height: 12),
          for (final group in PreferenceGroup.values)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Card(
                color: wide && selected == group
                    ? scheme.primaryContainer
                    : null,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  leading: _SettingIcon(groupIcons[group]!),
                  title: Text(groupNames(context.s)[group]!),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(groupDetails(context.s)[group]!),
                  ),
                  trailing: Icon(
                    CupertinoIcons.chevron_right,
                    size: 14,
                    color: scheme.onSurfaceVariant,
                  ),
                  onTap: () => open(group, wide),
                ),
              ),
            ),
          const SizedBox(height: 12),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(CupertinoIcons.lock_shield),
                  title: const Text('Устройство и связь'),
                  subtitle: const Text(
                    'Уведомления, память, PIN, звонки и обновления',
                  ),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const DeviceSettings()),
                  ),
                ),
                const Divider(indent: 56),
                ListTile(
                  leading: const Icon(CupertinoIcons.command),
                  title: const Text('Горячие клавиши'),
                  trailing: const Icon(CupertinoIcons.chevron_right, size: 14),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const _KeyboardHelp()),
                  ),
                ),
                const Divider(indent: 56),
                ListTile(
                  leading: const Icon(CupertinoIcons.info_circle),
                  title: const Text('О Ryadom / Рядом'),
                  subtitle: const Text(
                    'Версия $pingrVersion · сборка $pingrBuild',
                  ),
                  trailing: const Icon(CupertinoIcons.chevron_right, size: 14),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const _AboutPingr()),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          OutlinedButton.icon(
            onPressed: () => _reset(context),
            icon: const Icon(CupertinoIcons.arrow_counterclockwise, size: 17),
            label: const Text('Сбросить настройки'),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () => Scope.of(context).lock(),
            icon: const Icon(CupertinoIcons.square_arrow_right, size: 17),
            label: const Text('Выйти из аккаунта'),
          ),
          const SizedBox(height: 14),
          Text(
            '${preferenceSpecs.length} настроек · Ryadom $pingrVersion',
            textAlign: TextAlign.center,
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 11),
          ),
        ],
        const BrandFooter(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: pingrBar(context, title: Text(context.s.settings)),
    body: bounded(
      LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= 1080;
          if (!wide) return navigation(false);
          return Row(
            children: [
              SizedBox(width: 320, child: navigation(true)),
              const VerticalDivider(width: 1),
              Expanded(
                child: MotionSwitcher(
                  child: KeyedSubtree(
                    key: ValueKey(
                      query.isNotEmpty
                          ? "settings-search"
                          : selected?.name ?? "settings-welcome",
                    ),
                    child: query.isNotEmpty
                        ? _SearchResults(query: query)
                        : selected == null
                        ? _SettingsWelcome(
                            onOpen: () =>
                                setState(() => selected = PreferenceGroup.look),
                          )
                        : _PreferencesBody(group: selected!),
                  ),
                ),
              ),
            ],
          );
        },
      ),
      width: 1380,
    ),
  );
}

class _SearchResults extends StatelessWidget {
  final String query;
  const _SearchResults({required this.query});
  @override
  Widget build(BuildContext context) {
    final names = groupNames(context.s);
    final matches = preferenceSpecs
        .where(
          (s) => '${s.title} ${s.detail} ${names[s.group]}'
              .toLowerCase()
              .contains(query.toLowerCase()),
        )
        .toList();
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(
          'Найдено ${matches.length}',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        const SizedBox(height: 20),
        for (final spec in matches)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _PreferenceTile(spec: spec),
          ),
        if (matches.isEmpty)
          const Text('Попробуйте «фон», «шрифт» или «клавиатура».'),
      ],
    );
  }
}

class _SettingsWelcome extends StatelessWidget {
  final VoidCallback onOpen;
  const _SettingsWelcome({required this.onOpen});
  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(36),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 470),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const PingrMark(size: 54),
            const SizedBox(height: 22),
            Text(
              'Всегда рядом. В твоём стиле.',
              style: Theme.of(context).textTheme.headlineMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 10),
            Text(
              'От оттенка акцента до расстояния между сообщениями — настройте привычный ритм общения.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 24),
            const _ChatPreview(),
            const SizedBox(height: 24),
            FilledButton.tonalIcon(
              onPressed: onOpen,
              icon: const Icon(CupertinoIcons.paintbrush, size: 18),
              label: const Text('Настроить оформление'),
            ),
          ],
        ),
      ),
    ),
  );
}

class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key});
  @override
  Widget build(BuildContext context) =>
      const PreferencesPage(group: PreferenceGroup.look);
}

class PreferencesPage extends StatelessWidget {
  final PreferenceGroup group;
  const PreferencesPage({super.key, required this.group});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: pingrBar(
      context,
      title: Text(groupNames(context.s)[group]!),
      actions: [
        action(
          'Сбросить раздел',
          CupertinoIcons.arrow_counterclockwise,
          () => _reset(context, group),
        ),
        const SizedBox(width: 8),
      ],
    ),
    body: bounded(_PreferencesBody(group: group), width: 1200),
  );
}

class _PreferencesBody extends StatelessWidget {
  final PreferenceGroup group;
  const _PreferencesBody({required this.group});
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final items = preferenceSpecs.where((s) => s.group == group).toList();
      final controls = ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            groupNames(context.s)[group]!,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 6),
          Text(
            groupDetails(context.s)[group]!,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 22),
          for (final spec in items)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _PreferenceTile(spec: spec),
            ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => _reset(context, group),
            child: const Text('Вернуть стандартные параметры раздела'),
          ),
        ],
      );
      if (box.maxWidth >= 900)
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: controls),
            const VerticalDivider(width: 1),
            SizedBox(
              width: 330,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: group == PreferenceGroup.list
                    ? const _ListPreview()
                    : const _ChatPreview(),
              ),
            ),
          ],
        );
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: group == PreferenceGroup.list
                ? const _ListPreview(compact: true)
                : const _ChatPreview(compact: true),
          ),
          Expanded(child: controls),
        ],
      );
    },
  );
}

class _SettingIcon extends StatelessWidget {
  final IconData icon;
  const _SettingIcon(this.icon);
  @override
  Widget build(BuildContext context) => Container(
    width: 36,
    height: 36,
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.primary.withValues(alpha: .09),
      borderRadius: BorderRadius.circular(11),
    ),
    child: Icon(icon, color: Theme.of(context).colorScheme.primary, size: 19),
  );
}

class _PreferenceTile extends StatelessWidget {
  final PreferenceSpec spec;
  const _PreferenceTile({required this.spec});
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme,
        value = Scope.of(context).appearance.json()[spec.key];
    return Card(
      key: ValueKey('preference-${spec.key}'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SettingIcon(spec.icon),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        spec.title,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        spec.detail,
                        style: TextStyle(
                          color: scheme.onSurfaceVariant,
                          fontSize: 11,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
                if (spec.kind == PreferenceKind.toggle)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Switch.adaptive(
                      key: ValueKey('switch-${spec.key}'),
                      value: value as bool,
                      onChanged: (v) => _apply(context, spec.key, v),
                    ),
                  ),
                if (spec.kind == PreferenceKind.slider)
                  Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(
                      spec.percent
                          ? '${((value as num) * 100).round()}%'
                          : '${(value as num).round()}',
                      style: TextStyle(
                        color: scheme.primary,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
            if (spec.kind == PreferenceKind.choice) ...[
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final option in spec.options)
                    ChoiceChip(
                      key: ValueKey('choice-${spec.key}-${option.value}'),
                      selected: value == option.value,
                      showCheckmark: false,
                      avatar: option.color == null
                          ? null
                          : Container(
                              width: 14,
                              height: 14,
                              decoration: BoxDecoration(
                                color: option.color,
                                shape: BoxShape.circle,
                              ),
                            ),
                      label: Text(
                        option.label,
                        style: const TextStyle(fontSize: 11),
                      ),
                      side: BorderSide(
                        color: value == option.value
                            ? scheme.primary.withValues(alpha: .4)
                            : scheme.outlineVariant,
                        width: .7,
                      ),
                      selectedColor: scheme.primaryContainer,
                      backgroundColor: scheme.surfaceContainerHigh,
                      onSelected: (_) =>
                          _apply(context, spec.key, option.value),
                    ),
                ],
              ),
            ],
            if (spec.kind == PreferenceKind.slider)
              Slider(
                key: ValueKey('slider-${spec.key}'),
                value: (value as num).toDouble(),
                min: spec.min,
                max: spec.max,
                divisions: spec.percent ? 35 : (spec.max - spec.min).round(),
                onChanged: (v) => _apply(context, spec.key, v, save: false),
                onChangeEnd: (_) => _persist(context),
              ),
          ],
        ),
      ),
    );
  }
}

class _ChatPreview extends StatelessWidget {
  final bool compact;
  const _ChatPreview({this.compact = false});
  @override
  Widget build(BuildContext context) {
    final a = Scope.of(context).appearance,
        scheme = Theme.of(context).colorScheme;
    Widget sample(String text, bool mine) => Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(maxWidth: compact ? 280 : 240),
        margin: EdgeInsets.symmetric(vertical: a.messageGap / 2),
        padding: EdgeInsets.symmetric(
          horizontal: a.messagePadding + 3,
          vertical: a.messagePadding,
        ),
        decoration: messageDecoration(scheme, a, mine),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            EmojiText(
              text,
              size: a.font,
              color: messageForeground(scheme, a, mine),
              weight: a.boldMessages ? FontWeight.w600 : null,
            ),
            if (a.showTime || (mine && a.showRead))
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (a.showTime)
                      Text(
                        a.clock24 ? '14:42' : '2:42 PM',
                        style: TextStyle(
                          fontSize: 9,
                          color: messageForeground(
                            scheme,
                            a,
                            mine,
                          ).withValues(alpha: .7),
                        ),
                      ),
                    if (mine && a.showRead)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Icon(
                          CupertinoIcons.check_mark_circled,
                          size: 11,
                          color: messageForeground(scheme, a, mine),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(a.card),
      child: Container(
        height: compact ? 200 : 282,
        decoration: BoxDecoration(
          border: Border.all(color: scheme.outlineVariant, width: .7),
          borderRadius: BorderRadius.circular(a.card),
        ),
        child: ChatBackdrop(
          appearance: a,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      CupertinoIcons.eye,
                      size: 14,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 7),
                    Text(
                      'Предпросмотр',
                      style: TextStyle(
                        color: scheme.onSurfaceVariant,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    Container(
                      width: 5,
                      height: 5,
                      decoration: BoxDecoration(
                        color: scheme.primary,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                sample('Всё под рукой.', false),
                sample('И выглядит по-твоему 😊', true),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ListPreview extends StatelessWidget {
  final bool compact;
  const _ListPreview({this.compact = false});
  @override
  Widget build(BuildContext context) {
    final a = Scope.of(context).appearance,
        scheme = Theme.of(context).colorScheme;
    return Card(
      child: SizedBox(
        height: compact ? 168 : 282,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Предпросмотр списка',
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              for (final name
                  in (compact ? ['Алексей'] : ['Алексей', 'Избранное']))
                Padding(
                  padding: EdgeInsets.symmetric(vertical: a.rowPadding),
                  child: Row(
                    children: [
                      if (a.showAvatars) ...[
                        Avatar(
                          label: name,
                          saved: name == 'Избранное',
                          online: name != 'Избранное' && a.showPresence,
                          size: a.avatarSize,
                        ),
                        const SizedBox(width: 12),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (a.showPreview) ...[
                              const SizedBox(height: 5),
                              Text(
                                name == 'Алексей' && a.showTyping
                                    ? 'Печатает…'
                                    : 'Всё важное всегда под рукой.',
                                maxLines: a.previewLines,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (a.showBadges && name != 'Избранное')
                        Container(
                          margin: const EdgeInsets.only(left: 6),
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: scheme.primary,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '2',
                            style: TextStyle(
                              color: scheme.onPrimary,
                              fontSize: 10,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _KeyboardHelp extends StatelessWidget {
  const _KeyboardHelp();
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: pingrBar(context, title: const Text('Горячие клавиши')),
    body: bounded(
      ListView(
        padding: const EdgeInsets.all(24),
        children: [
          for (final row in [
            ('Найти чат', 'Ctrl + F'),
            ('Новый диалог', 'Ctrl + N'),
            ('Открыть настройки', 'Ctrl + ,'),
            ('Отправить сообщение', 'Ctrl + Enter'),
            ('Новая строка', 'Shift + Enter'),
            ('Закрыть диалог Windows', 'Esc'),
          ])
            Card(
              child: ListTile(
                title: Text(row.$1),
                trailing: Text(
                  row.$2,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
          const SizedBox(height: 18),
          const Text(
            'Отправку по Enter можно включить в разделе «Управление».',
          ),
        ],
      ),
    ),
  );
}

class _AboutPingr extends StatelessWidget {
  const _AboutPingr();
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: pingrBar(context, title: const Text('О Ryadom / Рядом')),
    body: bounded(
      ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Center(child: PingrMark(size: 68)),
          const SizedBox(height: 20),
          Text(
            'Ryadom $pingrVersion',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 8),
          const Text(
            'Сообщения. Заметки. Ваш ритм.',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 28),
          const Card(
            child: Column(
              children: [
                ListTile(
                  title: Text('Основной автор'),
                  subtitle: Text('urbanowner1'),
                ),
                Divider(indent: 20, endIndent: 20),
                ListTile(
                  title: Text('Соавтор'),
                  subtitle: Text('ChatGPT · OpenAI'),
                ),
                Divider(indent: 20, endIndent: 20),
                ListTile(
                  title: Text('Дизайн сайта'),
                  subtitle: Text('Gemini · Google'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Card(
            child: ListTile(
              leading: const Icon(CupertinoIcons.doc_text),
              title: const Text('Лицензии · MIT'),
              subtitle: const Text(
                'Код Ryadom — MIT; Apple Emoji и зависимости — на отдельных условиях.',
              ),
              trailing: const Icon(CupertinoIcons.chevron_right, size: 14),
              onTap: () => showLicensePage(
                context: context,
                applicationName: 'Ryadom',
                applicationVersion: '$pingrVersion ($pingrBuild)',
              ),
            ),
          ),
          const BrandFooter(),
          const SizedBox(height: 20),
          Text(
            'Прототип требует интернет. Обновление сообщений происходит примерно раз в 3 секунды. Push-уведомления и сквозное шифрование пока не реализованы.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    ),
  );
}
