import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// Selection belongs to the row, leaving the bubble corners and tail intact.
class MessageSelectionRow extends StatelessWidget {
  final bool selected;
  final VoidCallback onToggle;
  final Widget child;
  const MessageSelectionRow({
    super.key,
    required this.selected,
    required this.onToggle,
    required this.child,
  });
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      button: true,
      label: selected ? 'Сообщение выбрано' : 'Выбрать сообщение',
      onTap: onToggle,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onToggle,
        onLongPress: onToggle,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: selected
                ? scheme.primary.withValues(alpha: .10)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 36,
                child: Icon(
                  selected
                      ? CupertinoIcons.check_mark_circled_solid
                      : CupertinoIcons.circle,
                  size: 23,
                  color: selected ? scheme.primary : scheme.outline,
                ),
              ),
              Expanded(child: IgnorePointer(child: child)),
            ],
          ),
        ),
      ),
    );
  }
}
