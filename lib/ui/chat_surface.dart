import 'package:flutter/material.dart';
import '../data/session.dart';

class ChatBackdrop extends StatelessWidget {
  final Appearance appearance;
  final Widget child;
  const ChatBackdrop({
    super.key,
    required this.appearance,
    required this.child,
  });
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surface,
        gradient: appearance.wallpaper == 'glow'
            ? RadialGradient(
                center: Alignment.topRight,
                radius: 1.8,
                colors: [
                  scheme.primary.withValues(alpha: .075),
                  scheme.surface,
                ],
              )
            : null,
      ),
      child: CustomPaint(
        painter: _Pattern(
          appearance.wallpaper,
          scheme.primary.withValues(alpha: .08),
        ),
        child: child,
      ),
    );
  }
}

class _Pattern extends CustomPainter {
  final String style;
  final Color color;
  _Pattern(this.style, this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = .6;
    if (style == 'dots') {
      for (double x = 18; x < size.width; x += 26)
        for (double y = 18; y < size.height; y += 26) {
          canvas.drawCircle(Offset(x, y), .85, paint);
        }
    } else if (style == 'grid') {
      for (double x = 0; x < size.width; x += 36)
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
      for (double y = 0; y < size.height; y += 36)
        canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_Pattern old) => style != old.style || color != old.color;
}

Color messageForeground(ColorScheme scheme, Appearance a, bool mine) => mine
    ? a.bubbleStyle == 'soft'
          ? scheme.onPrimaryContainer
          : scheme.onPrimary
    : scheme.onSurface;
BoxDecoration messageDecoration(ColorScheme scheme, Appearance a, bool mine) {
  final color = mine
      ? a.bubbleStyle == 'soft'
            ? scheme.primaryContainer
            : scheme.primary
      : scheme.surfaceContainer;
  return BoxDecoration(
    color: color,
    gradient: mine && a.gradient
        ? LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              color,
              Color.lerp(
                color,
                a.bubbleStyle == 'soft' ? scheme.primary : Colors.black,
                .12,
              )!,
            ],
          )
        : null,
    borderRadius: BorderRadius.circular(a.bubble).copyWith(
      bottomRight: mine ? const Radius.circular(5) : null,
      bottomLeft: mine ? null : const Radius.circular(5),
    ),
    border: mine
        ? null
        : Border.all(
            color: scheme.outlineVariant.withValues(alpha: .5),
            width: .5,
          ),
    boxShadow: a.shadows
        ? [
            BoxShadow(
              color: Colors.black.withValues(alpha: .055),
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
          ]
        : null,
  );
}
