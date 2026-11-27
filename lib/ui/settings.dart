import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../data/session.dart';
import 'shared.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final u = Scope.of(context).active!;
    return Scaffold(
      appBar: pingrBar(context, title: const Text('Настройки')),
      body: bounded(
        ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: ListTile(
                leading: Avatar(user: u),
                title: Text(u.displayName),
                subtitle: Text('@${u.username}\n${u.email}'),
              ),
            ),
            Card(
              child: ListTile(
                leading: const Icon(CupertinoIcons.paintbrush),
                title: const Text('Темы и оформление'),
                trailing: const Icon(CupertinoIcons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const AppearanceScreen()),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final s = Scope.of(context),
        a = s.appearance,
        scheme = Theme.of(context).colorScheme;
    Future<void> persist() async {
      try {
        await s.save();
      } catch (e) {
        if (context.mounted) report(context, e);
      }
    }

    Widget group(String title, List<Widget> rows) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 18, 0, 6),
          child: Text(title, style: Theme.of(context).textTheme.labelLarge),
        ),
        Card(
          child: Column(
            children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0) const Divider(height: 1, indent: 16, thickness: .5),
                rows[i],
              ],
            ],
          ),
        ),
      ],
    );
    Widget select(
      String title,
      String current,
      Map<String, String> values,
      void Function(String) apply,
    ) => group(title, [
      for (final entry in values.entries)
        ListTile(
          title: Text(entry.value),
          trailing: current == entry.key
              ? Icon(CupertinoIcons.checkmark, color: scheme.primary)
              : null,
          onTap: () {
            apply(entry.key);
            s.update();
            persist();
          },
        ),
    ]);
    Widget slider(
      String title,
      double value,
      double min,
      double max,
      ValueChanged<double> apply,
    ) => Column(
      children: [
        ListTile(
          dense: true,
          title: Text(title),
          trailing: Text('${value.round()}'),
        ),
        Slider(
          value: value,
          min: min,
          max: max,
          divisions: (max - min).round(),
          label: '${value.round()}',
          onChanged: (v) {
            apply(v);
            s.update();
          },
          onChangeEnd: (_) => persist(),
        ),
      ],
    );
    return Scaffold(
      appBar: pingrBar(context, title: const Text('Темы и оформление')),
      body: bounded(
        ListView(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 28),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Container(
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      borderRadius: BorderRadius.circular(a.bubble),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 9,
                    ),
                    child: EmojiText(
                      'Так выглядит сообщение 😊',
                      size: a.font,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                ),
              ),
            ),
            select('Режим', a.mode, {
              'system': 'Системный',
              'light': 'Светлый',
              'dark': 'Тёмный',
              'black': 'Pure Black AMOLED',
            }, (v) => a.mode = v),
            select('Палитра', a.palette, {
              'sapphire': 'Pingr Sapphire',
              'dynamic': 'Material You Dynamic',
              'neon': 'Киберпанк (Neon)',
              'mono': 'Монохром',
            }, (v) => a.palette = v),
            group('Размеры', [
              slider(
                'Скругление пузырей',
                a.bubble,
                4,
                28,
                (v) => a.bubble = v,
              ),
              slider('Скругление карточек', a.card, 4, 28, (v) => a.card = v),
              slider('Шрифт диалогов', a.font, 12, 26, (v) => a.font = v),
            ]),
          ],
        ),
      ),
    );
  }
}
