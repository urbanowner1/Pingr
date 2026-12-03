import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../data/models.dart';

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
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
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
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: SizedBox(
        width: double.infinity,
        child: OutlinedButton(
          onPressed: widget.onPressed,
          style: OutlinedButton.styleFrom(
            foregroundColor:
                widget.onPressed == null
                    ? scheme.onSurfaceVariant
                    : scheme.onSurface,
            side: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.5),
            ),
            minimumSize: const Size.fromHeight(44),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            textStyle: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
          child: SizedBox(
            width: double.infinity,
            child: Text(widget.label, textAlign: TextAlign.center),
          ),
        ),
      ),
    );
  }
}

/// Telegram-like inline keyboard rendered right under the message body.
///
/// Layout follows the JSON model: outer list is rows, inner lists are buttons
/// shown side by side. Rows expand evenly, so a row of three buttons stays in
/// one line and a single button takes the full bubble width.
class BotInlineKeyboard extends StatefulWidget {
  final InlineKeyboard keyboard;
  /// Callback presses: the pressed button is passed back so the parent can
  /// post callback_data to the backend and refresh the chat.
  final Future<void> Function(InlineButton button)? onCallback;
  /// Highlight colour for button captions.
  final Color? foreground;
  const BotInlineKeyboard({
    super.key,
    required this.keyboard,
    this.onCallback,
    this.foreground,
  });
  @override
  State<BotInlineKeyboard> createState() => _BotInlineKeyboardState();
}

class _BotInlineKeyboardState extends State<BotInlineKeyboard> {
  InlineButton? busy;
  String? failure;

  Future<void> _press(InlineButton button) async {
    if (busy != null) return;
    if (button.isUrl) {
      final uri = Uri.tryParse(button.url!);
      if (uri == null || !uri.hasScheme) {
        setState(() => failure = 'Некорректная ссылка');
        return;
      }
      try {
        final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
        if (!opened && mounted) setState(() => failure = 'Не удалось открыть ссылку');
      } catch (_) {
        if (mounted) setState(() => failure = 'Не удалось открыть ссылку');
      }
      return;
    }
    final handler = widget.onCallback;
    if (handler == null) return;
    setState(() {
      busy = button;
      failure = null;
    });
    try {
      await handler(button);
    } catch (_) {
      if (mounted) setState(() => failure = 'Действие не выполнено');
    } finally {
      if (mounted) setState(() => busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = widget.foreground ?? scheme.primary;
    final disabled = busy != null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final row in widget.keyboard.rows)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < row.length; i++) ...[
                  if (i > 0) const SizedBox(width: 6),
                  Expanded(
                    flex: row.length == 1 ? 2 : 1,
                    child: _ButtonFace(
                      button: row[i],
                      accent: accent,
                      busy: identical(busy, row[i]),
                      enabled: !disabled,
                      onPressed: () => _press(row[i]),
                    ),
                  ),
                ],
              ],
            ),
          ),
        if (failure != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              failure!,
              style: TextStyle(fontSize: 11, color: scheme.error),
            ),
          ),
      ],
    );
  }
}

class _ButtonFace extends StatelessWidget {
  final InlineButton button;
  final Color accent;
  final bool busy;
  final bool enabled;
  final VoidCallback onPressed;
  const _ButtonFace({
    required this.button,
    required this.accent,
    required this.busy,
    required this.enabled,
    required this.onPressed,
  });
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: enabled ? onPressed : null,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            color: scheme.surface.withValues(alpha: 0.35),
            border: Border.all(color: accent.withValues(alpha: 0.35)),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (busy) ...[
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(accent),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  button.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: enabled ? accent : accent.withValues(alpha: 0.6),
                  ),
                ),
              ),
              if (button.isUrl) ...[
                const SizedBox(width: 4),
                Icon(Icons.open_in_new, size: 12, color: accent),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
