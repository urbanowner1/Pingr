import 'package:flutter/material.dart';
import 'motion.dart';

class BotStartBar extends StatelessWidget {
  final VoidCallback? onStart;
  const BotStartBar({super.key, required this.onStart});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
    child: SizedBox(
      width: double.infinity,
      height: 50,
      child: FilledButton(
        onPressed: onStart,
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        child: const Text(
          'Старт',
          style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
        ),
      ),
    ),
  );
}

/// Full-width inline reply action, similar to the supplied Telegram reference.
class BotInlineButton extends StatefulWidget {
  final String label;
  final VoidCallback? onPressed;
  const BotInlineButton({super.key, required this.label, this.onPressed});
  @override
  State<BotInlineButton> createState() => _BotInlineButtonState();
}

class _BotInlineButtonState extends State<BotInlineButton> {
  bool pressed = false;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 5),
      child: AnimatedScale(
        scale: pressed ? .985 : 1,
        duration: motionDuration(context, 100),
        child: Material(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onPressed,
            onHighlightChanged: (value) => setState(() => pressed = value),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: 44,
                minWidth: double.infinity,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Text(
                  widget.label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: widget.onPressed == null
                        ? scheme.onSurfaceVariant
                        : scheme.onSurface,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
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
