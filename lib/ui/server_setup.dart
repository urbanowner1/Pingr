import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'shared.dart';

/// The public client cannot execute administrator migrations. Never request an
/// administrator key here: the project owner applies the bundled SQL manually.
Future<void> showCallServerSetup(
  BuildContext context,
  String projectUrl,
) async {
  final host = Uri.tryParse(projectUrl)?.host ?? '';
  final valid = RegExp(r'^[a-z0-9-]+\.supabase\.co$').hasMatch(host);
  final editor = valid
      ? Uri.https(
          'supabase.com',
          '/dashboard/project/${host.split('.').first}/sql/new',
        )
      : null;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      icon: const Icon(CupertinoIcons.phone_badge_plus),
      title: const Text('Сервер ещё не готов к звонкам'),
      content: const SizedBox(
        width: 420,
        child: Text(
          'Владелец проекта должен один раз выполнить миграцию 003 в SQL Editor Supabase. '
          'Она добавит функции звонков, сохранив аккаунты и переписки.\n\n'
          'Скопируйте SQL, откройте редактор, вставьте его и нажмите Run. '
          'Затем повторите звонок. Если проект не ваш — передайте это владельцу.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Закрыть'),
        ),
        TextButton.icon(
          icon: const Icon(CupertinoIcons.doc_on_clipboard, size: 18),
          label: const Text('Скопировать SQL'),
          onPressed: () async {
            try {
              final sql = await rootBundle.loadString(
                'backend/migrations/003_productivity_calls.sql',
              );
              await Clipboard.setData(ClipboardData(text: sql));
              if (dialogContext.mounted) {
                ScaffoldMessenger.of(dialogContext).showSnackBar(
                  const SnackBar(
                    content: Text(
                      'SQL скопирован. Выполните его в SQL Editor.',
                    ),
                  ),
                );
              }
            } catch (e) {
              if (dialogContext.mounted) report(dialogContext, e);
            }
          },
        ),
        if (editor != null)
          FilledButton(
            child: const Text('Открыть SQL Editor'),
            onPressed: () async {
              try {
                if (!await launchUrl(
                  editor,
                  mode: LaunchMode.externalApplication,
                )) {
                  throw const FormatException('Не удалось открыть браузер');
                }
              } catch (e) {
                if (dialogContext.mounted) report(dialogContext, e);
              }
            },
          ),
      ],
    ),
  );
}
