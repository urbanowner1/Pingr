import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../data/session.dart';
import 'shared.dart';
import '../app_info.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final u = Scope.of(context).active!, scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: pingrBar(context, title: const Text('Настройки')),
      body: bounded(
        ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Row(
                  children: [
                    Avatar(user: u, size: 62),
                    const SizedBox(width: 20),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            u.displayName,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '@${u.username}',
                            style: TextStyle(
                              fontSize: 13,
                              color: scheme.primary,
                            ),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            u.email,
                            style: TextStyle(
                              fontSize: 12,
                              color: scheme.onSurfaceVariant,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
            Card(
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 14,
                ),
                leading: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Icon(
                    CupertinoIcons.paintbrush,
                    size: 21,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
                title: const Text('Темы и оформление'),
                subtitle: const Padding(
                  padding: EdgeInsets.only(top: 5),
                  child: Text('Цвета, сообщения и размер текста'),
                ),
                trailing: const Icon(CupertinoIcons.chevron_right, size: 16),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const AppearanceScreen()),
                ),
              ),
            ),
            const SizedBox(height: 24),
            Card(
              child: ListTile(
                leading: const Icon(CupertinoIcons.info_circle),
                title: const Text('Версия Pingr'),
                subtitle: const Text('$pingrVersion · сборка $pingrBuild'),
              ),
            ),
          ],
        ),
        width: 740,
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

    void change(VoidCallback apply) {
      apply();
      s.update();
      persist();
    }

    Widget section(String title, Widget child) => Padding(
      padding: const EdgeInsets.only(bottom: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 3, bottom: 12),
            child: Text(
              title,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
          child,
        ],
      ),
    );
    Widget choice(String label, Widget icon, bool selected, VoidCallback tap) =>
        Semantics(
          selected: selected,
          child: Material(
            color: selected ? scheme.primaryContainer : scheme.surfaceContainer,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(a.card),
              side: BorderSide(
                color: selected ? scheme.primary : scheme.outlineVariant,
                width: selected ? 1.5 : .7,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: tap,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    icon,
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 2,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    if (selected)
                      Icon(
                        CupertinoIcons.checkmark,
                        size: 14,
                        color: scheme.primary,
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
    Widget grid(List<Widget> children) => LayoutBuilder(
      builder: (_, box) {
        final width = (box.maxWidth - 10) / 2;
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: children
              .map((child) => SizedBox(width: width, height: 76, child: child))
              .toList(),
        );
      },
    );
    Widget slider(
      String title,
      double value,
      double min,
      double max,
      ValueChanged<double> apply,
    ) => Padding(
      padding: const EdgeInsets.fromLTRB(8, 16, 8, 5),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(7),
                  ),
                  child: Text(
                    '${value.round()}',
                    style: TextStyle(
                      fontSize: 11,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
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
      ),
    );

    final modes = [
      ('system', 'Системная', CupertinoIcons.device_phone_portrait),
      ('light', 'Светлая', CupertinoIcons.sun_max),
      ('dark', 'Тёмная', CupertinoIcons.moon),
      ('black', 'AMOLED', CupertinoIcons.moon_stars),
    ];
    final palettes = [
      ('sapphire', 'Pingr Sapphire', const Color(0xFF1A73E8)),
      ('dynamic', 'Material You', const Color(0xFF57A18B)),
      ('neon', 'Киберпанк', const Color(0xFFA442D5)),
      ('mono', 'Монохром', const Color(0xFF798497)),
    ];
    Widget sample(String text, bool mine) => Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: const BoxConstraints(maxWidth: 330),
        decoration: BoxDecoration(
          color: mine ? scheme.primary : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(a.bubble),
        ),
        child: EmojiText(
          text,
          size: a.font,
          color: mine ? scheme.onPrimary : scheme.onSurface,
        ),
      ),
    );

    final preview = section(
      'Предпросмотр',
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              sample('Так будут выглядеть ваши сообщения.', false),
              sample('Отлично выглядит 😊', true),
            ],
          ),
        ),
      ),
    );
    final controls = <Widget>[
      section(
        'Тема',
        grid([
          for (final mode in modes)
            choice(
              mode.$2,
              Icon(
                mode.$3,
                size: 21,
                color: a.mode == mode.$1
                    ? scheme.primary
                    : scheme.onSurfaceVariant,
              ),
              a.mode == mode.$1,
              () => change(() => a.mode = mode.$1),
            ),
        ]),
      ),
      section(
        'Палитра',
        grid([
          for (final palette in palettes)
            choice(
              palette.$2,
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: palette.$3,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              a.palette == palette.$1,
              () => change(() => a.palette = palette.$1),
            ),
        ]),
      ),
      section(
        'Сообщения и карточки',
        Card(
          child: Column(
            children: [
              slider(
                'Скругление пузырей',
                a.bubble,
                4,
                28,
                (v) => a.bubble = v,
              ),
              const Divider(indent: 20, endIndent: 20),
              slider('Скругление карточек', a.card, 4, 28, (v) => a.card = v),
              const Divider(indent: 20, endIndent: 20),
              slider('Размер текста', a.font, 12, 26, (v) => a.font = v),
            ],
          ),
        ),
      ),
    ];
    return Scaffold(
      appBar: pingrBar(context, title: const Text('Темы и оформление')),
      body: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth >= 1000) {
            return bounded(
              Padding(
                padding: const EdgeInsets.all(28),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 6, child: ListView(children: controls)),
                    const SizedBox(width: 32),
                    Expanded(flex: 5, child: preview),
                  ],
                ),
              ),
              width: 1120,
            );
          }
          return bounded(
            ListView(
              padding: const EdgeInsets.all(24),
              children: [preview, ...controls],
            ),
            width: 740,
          );
        },
      ),
    );
  }
}
