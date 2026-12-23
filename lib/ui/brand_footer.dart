import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../app_info.dart';
import 'shared.dart';
import 'support_contacts.dart';

class BrandFooter extends StatelessWidget {
  const BrandFooter({super.key});
  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      key: const ValueKey('brand-footer'),
      padding: const EdgeInsets.only(top: 20, bottom: 12),
      child: Column(
        children: [
          Text(
            ryadomCopyright,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 10, color: muted),
          ),
          const SupportContacts(),
          TextButton(
            key: const ValueKey('source-link'),
            style: TextButton.styleFrom(
              foregroundColor: muted,
              textStyle: const TextStyle(fontSize: 10),
              minimumSize: const Size(48, 44),
            ),
            onPressed: () async {
              try {
                if (!await launchUrl(
                  Uri.parse(ryadomSource),
                  mode: LaunchMode.externalApplication,
                )) {
                  throw const FormatException(
                    'Не удалось открыть ссылку на исходники',
                  );
                }
              } catch (e) {
                if (context.mounted) report(context, e);
              }
            },
            child: const Text(
              'Исходный код · github.com/urbanowner1/Ryadom',
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}
