import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'shared.dart';

class SupportContacts extends StatelessWidget {
  const SupportContacts({super.key});

  static final _telegram = Uri.https('t.me', '/claudecodik');
  static const _pingrHandle = '@ruban';

  Future<void> _openTelegram(BuildContext context) async {
    try {
      if (!await launchUrl(_telegram, mode: LaunchMode.externalApplication)) {
        throw StateError('Не удалось открыть Telegram');
      }
    } catch (error) {
      if (context.mounted) report(context, error);
    }
  }

  Future<void> _copyHandle(BuildContext context) async {
    try {
      await Clipboard.setData(const ClipboardData(text: _pingrHandle));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('$_pingrHandle скопирован')),
        );
      }
    } catch (error) {
      if (context.mounted) report(context, error);
    }
  }

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.center,
    children: [
      TextButton(
        onPressed: () => _openTelegram(context),
        child: const Text('ТГ поддержка: @claudecodik'),
      ),
      TextButton(
        onPressed: () => _copyHandle(context),
        child: const Text('В мессенджере: $_pingrHandle'),
      ),
    ],
  );
}
