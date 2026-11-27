import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../data/models.dart';

const colors = [
  Color(0xFF2368BC),
  Color(0xFF8660B2),
  Color(0xFF157B6E),
  Color(0xFFB65155),
  Color(0xFF936421),
];
const emojiAssets = {
  '😊': 'smile',
  '😂': 'laugh',
  '😍': 'love',
  '😮': 'wow',
  '😢': 'sad',
  '❤️': 'heart',
};

class EmojiText extends StatelessWidget {
  final String value;
  final double size;
  final Color? color;
  const EmojiText(this.value, {super.key, this.size = 16, this.color});
  @override
  Widget build(BuildContext context) {
    final spans = <InlineSpan>[];
    var start = 0;
    for (final m in RegExp(
      emojiAssets.keys.map(RegExp.escape).join('|'),
    ).allMatches(value)) {
      if (start < m.start)
        spans.add(TextSpan(text: value.substring(start, m.start)));
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Image.asset(
            'assets/emoji/${emojiAssets[m[0]]}.png',
            width: size * 1.24,
            height: size * 1.24,
            semanticLabel: m[0],
          ),
        ),
      );
      start = m.end;
    }
    spans.add(TextSpan(text: value.substring(start)));
    return Text.rich(
      TextSpan(children: spans),
      style: TextStyle(fontSize: size, color: color),
    );
  }
}

class Avatar extends StatelessWidget {
  final User? user;
  final bool saved, online;
  const Avatar({super.key, this.user, this.saved = false, this.online = false});
  @override
  Widget build(BuildContext context) {
    final name = user?.displayName.trim() ?? '?';
    final initials = name
        .split(RegExp(r'\s+'))
        .take(2)
        .map((s) => s.characters.first)
        .join()
        .toUpperCase();
    return Stack(
      children: [
        CircleAvatar(
          backgroundColor: saved
              ? Theme.of(context).colorScheme.primary
              : colors[(int.tryParse(user?.avatarPath.split('/').last ?? '') ??
                        0) %
                    colors.length],
          foregroundColor: saved
              ? Theme.of(context).colorScheme.onPrimary
              : Colors.white,
          child: saved ? const Icon(CupertinoIcons.bookmark) : Text(initials),
        ),
        if (online)
          Positioned(
            bottom: 0,
            right: 0,
            child: Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: const Color(0xFF26B776),
                shape: BoxShape.circle,
                border: Border.all(
                  color: Theme.of(context).colorScheme.surface,
                  width: 2,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

void report(BuildContext context, Object e) {
  if (context.mounted)
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          e is FormatException
              ? e.message
              : 'Не удалось завершить действие: $e',
        ),
      ),
    );
}

Widget bounded(Widget child, {double width = 760}) => Center(
  child: ConstrainedBox(
    constraints: BoxConstraints(maxWidth: width),
    child: child,
  ),
);
IconButton action(String label, IconData icon, VoidCallback? tap) =>
    IconButton(tooltip: label, onPressed: tap, icon: Icon(icon));

AppBar pingrBar(BuildContext context, {Widget? title, List<Widget>? actions}) {
  return AppBar(
    title: title,
    actions: actions,
    leading: Navigator.of(context).canPop()
        ? action(
            'Назад',
            CupertinoIcons.chevron_left,
            () => Navigator.of(context).maybePop(),
          )
        : null,
  );
}
