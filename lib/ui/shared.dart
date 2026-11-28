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
  final FontWeight? weight;
  final Color? color;
  final int? maxLines;
  final TextOverflow? overflow;
  const EmojiText(
    this.value, {
    super.key,
    this.size = 16,
    this.color,
    this.weight,
    this.maxLines,
    this.overflow,
  });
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
      maxLines: maxLines,
      overflow: overflow,
      style: TextStyle(fontSize: size, color: color, fontWeight: weight),
    );
  }
}

class PingrMark extends StatelessWidget {
  final double size;
  const PingrMark({super.key, this.size = 42});
  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(size * .3),
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF398BFA), Color(0xFF155BCB)],
      ),
      boxShadow: [
        BoxShadow(
          color: const Color(0xFF1A73E8).withValues(alpha: .2),
          blurRadius: size * .45,
          offset: Offset(0, size * .12),
        ),
      ],
    ),
    child: Icon(
      CupertinoIcons.chat_bubble_2,
      color: Colors.white,
      size: size * .56,
    ),
  );
}

class Avatar extends StatelessWidget {
  final User? user;
  final String? label;
  final bool saved, online;
  final double size;
  const Avatar({
    super.key,
    this.user,
    this.label,
    this.saved = false,
    this.online = false,
    this.size = 46,
  });
  @override
  Widget build(BuildContext context) {
    final name = (user?.displayName ?? label ?? '?').trim();
    final initials = name.isEmpty
        ? '?'
        : name
              .split(RegExp(r'\s+'))
              .take(2)
              .map((s) => s.characters.first)
              .join()
              .toUpperCase();
    final color = saved
        ? Theme.of(context).colorScheme.primary
        : colors[(int.tryParse(user?.avatarPath.split('/').last ?? '') ?? 0) %
              colors.length];
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(size * .34),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color.lerp(color, Colors.white, .16)!, color],
              ),
            ),
            alignment: Alignment.center,
            child: saved
                ? Icon(
                    CupertinoIcons.bookmark,
                    color: Colors.white,
                    size: size * .46,
                  )
                : Text(
                    initials,
                    style: TextStyle(
                      fontSize: size * .34,
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
          ),
          if (online)
            Positioned(
              bottom: -1,
              right: -1,
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: const Color(0xFF39BA89),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Theme.of(context).colorScheme.surfaceContainer,
                    width: 2,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? detail;
  final Widget? child;
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.detail,
    this.child,
  });
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: scheme.primaryContainer,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Icon(icon, color: scheme.onPrimaryContainer, size: 30),
            ),
            const SizedBox(height: 20),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontSize: 18),
            ),
            if (detail != null) ...[
              const SizedBox(height: 9),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 300),
                child: Text(
                  detail!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    height: 1.6,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
            if (child != null) ...[const SizedBox(height: 22), child!],
          ],
        ),
      ),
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

String messageTime(DateTime time, bool clock24) {
  final minutes = time.minute.toString().padLeft(2, '0');
  if (clock24) return '${time.hour.toString().padLeft(2, '0')}:$minutes';
  final hour = time.hour % 12 == 0 ? 12 : time.hour % 12;
  return '$hour:$minutes ${time.hour < 12 ? 'AM' : 'PM'}';
}
