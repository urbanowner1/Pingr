import 'package:flutter/material.dart';
import '../data/media_files.dart';
import 'dart:math' as math;
import '../data/session.dart';

class ChatBackdrop extends StatelessWidget {
  final Appearance appearance;
  final Widget child;
  final String imagePath;
  final double dim;
  const ChatBackdrop({
    super.key,
    required this.appearance,
    required this.child,
    this.imagePath = '',
    this.dim = 0,
  });
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          Colors.black.withValues(alpha: dim),
          scheme.surface,
        ),
        image: imagePath.isNotEmpty && mediaFile(imagePath).existsSync()
            ? DecorationImage(
                image: mediaImage(mediaFile(imagePath)),
                fit: BoxFit.cover,
                colorFilter: ColorFilter.mode(
                  Colors.black.withValues(alpha: dim),
                  BlendMode.darken,
                ),
              )
            : null,
        gradient: imagePath.isEmpty && appearance.wallpaper == 'glow'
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
ShapeDecoration messageDecoration(
  ColorScheme scheme,
  Appearance a,
  bool mine, {
  bool tail = true,
}) {
  final color = mine
      ? a.bubbleStyle == 'soft'
            ? scheme.primaryContainer
            : scheme.primary
      : scheme.surfaceContainer;
  return ShapeDecoration(
    color: mine && a.gradient ? null : color,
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
    shape: MessageBubbleShape(
      mine: mine,
      tail: tail,
      radius: a.bubble,
      side: mine
          ? BorderSide.none
          : BorderSide(
              color: scheme.outlineVariant.withValues(alpha: .5),
              width: .5,
            ),
    ),
    shadows: a.shadows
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

/// The tail occupies its own seven pixels inside the bubble's bounds, so it
/// cannot be clipped by scrolling or overlap the text. Mirrored for incoming.
class MessageBubbleShape extends OutlinedBorder {
  final bool mine, tail;
  final double radius;
  const MessageBubbleShape({
    required this.mine,
    this.tail = true,
    this.radius = 20,
    super.side,
  });
  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;
  @override
  MessageBubbleShape copyWith({BorderSide? side}) => MessageBubbleShape(
    mine: mine,
    tail: tail,
    radius: radius,
    side: side ?? this.side,
  );
  @override
  ShapeBorder scale(double t) => MessageBubbleShape(
    mine: mine,
    tail: tail,
    radius: radius * t,
    side: side.scale(t),
  );
  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    final reach = tail ? math.min(7.0, rect.width / 8) : 0.0;
    final body = Rect.fromLTRB(
      rect.left + (mine ? 0 : reach),
      rect.top,
      rect.right - (mine ? reach : 0),
      rect.bottom,
    );
    final r = math.min(radius, math.min(body.width, body.height) / 2);
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(body, Radius.circular(r)));
    if (!tail) return path;
    final y = rect.bottom;
    final x = mine ? body.right : body.left;
    final direction = mine ? 1.0 : -1.0;
    final h = math.min(15.0, body.height / 2);
    final fin = Path()
      ..moveTo(x - direction * 10, y - h)
      ..lineTo(x - direction * 1, y - h)
      ..cubicTo(
        x - direction * 1,
        y - 5,
        x + direction * 2,
        y - 2,
        x + direction * reach,
        y,
      )
      ..cubicTo(
        x + direction * 2,
        y + .1,
        x - direction * 4,
        y - 1,
        x - direction * 10,
        y - 4,
      )
      ..close();
    return Path.combine(PathOperation.union, path, fin);
  }

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect.deflate(side.width), textDirection: textDirection);
  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.solid && side.width > 0) {
      canvas.drawPath(
        getOuterPath(rect.deflate(side.width / 2)),
        side.toPaint(),
      );
    }
  }
}

/// Hide only accidental outer blank lines; preserve code indentation and
/// deliberate paragraph breaks. Stored/copyable message text is untouched.
String visibleMessageText(String value) =>
    value.replaceAll(RegExp(r'^(?:[ \t]*\r?\n)+|(?:\r?\n[ \t]*)+$'), '');
