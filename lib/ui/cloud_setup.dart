import 'dart:io';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../data/cloud_store.dart';
import '../data/session.dart';
import 'shared.dart';

class CloudSetupScreen extends StatefulWidget {
  const CloudSetupScreen({super.key});
  @override
  State<CloudSetupScreen> createState() => _CloudSetupState();
}

class _CloudSetupState extends State<CloudSetupScreen> {
  final url = TextEditingController(), key = TextEditingController();
  bool initialized = false, busy = false;
  String? error;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!initialized) {
      initialized = true;
      final config = Scope.of(context).cloudConfig;
      url.text = config?.url ?? '';
      key.text = config?.publicKey ?? '';
    }
  }

  @override
  void dispose() {
    url.dispose();
    key.dispose();
    super.dispose();
  }

  Future<void> connect() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final config = CloudConfig.parse(url.text, key.text);
      final s = Scope.of(context);
      await CloudStore(config, Directory(s.localStore.root.path)).check();
      if (!mounted) return;
      await s.useCloud(config);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted)
        setState(
          () => error = e is FormatException
              ? e.message
              : 'Не удалось подключиться',
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> copySchema() async {
    final sql = await rootBundle.loadString('backend/migrations/001_pingr.sql');
    await Clipboard.setData(ClipboardData(text: sql));
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'SQL скопирован. Выполните его в SQL Editor нового проекта.',
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: pingrBar(context, title: const Text('Подключить облако')),
    body: bounded(
      ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Icon(CupertinoIcons.cloud, size: 44),
          const SizedBox(height: 20),
          Text(
            'Pingr между устройствами',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 12),
          const Text(
            'Создайте бесплатный проект Supabase через сайт. Устанавливать плагин не нужно. Облачные профили и переписка будут храниться в выбранном проекте. Локальные данные остаются на устройстве.',
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: busy
                ? null
                : () => launchUrl(
                    Uri.parse('https://supabase.com/dashboard'),
                    mode: LaunchMode.externalApplication,
                  ),
            icon: const Icon(CupertinoIcons.globe),
            label: const Text('Открыть Supabase'),
          ),
          const SizedBox(height: 12),
          const Text(
            'В новом пустом проекте откройте SQL Editor, вставьте схему Pingr и нажмите Run. Схему нужно выполнить один раз.',
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: busy ? null : copySchema,
            icon: const Icon(CupertinoIcons.doc_on_doc),
            label: const Text('Скопировать схему SQL'),
          ),
          const SizedBox(height: 24),
          TextField(
            controller: url,
            enabled: !busy,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Project URL',
              hintText: 'https://project.supabase.co',
            ),
          ),
          const SizedBox(height: 20),
          TextField(
            controller: key,
            enabled: !busy,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'Publishable key / anon key',
              hintText: 'sb_publishable_…',
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Secret и service_role ключи сюда вводить нельзя. Все участники должны подключаться к одному проекту. Для входа через интернет нужно создать облачный профиль.',
          ),
          const SizedBox(height: 20),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          FilledButton(
            onPressed: busy ? null : connect,
            child: Text(busy ? 'Проверяем сервер…' : 'Проверить и подключить'),
          ),
          const SizedBox(height: 16),
          const Text(
            'Онлайн-режим прототипа требует интернет и обновляет сообщения примерно раз в 3 секунды. Push-уведомления и сквозное шифрование пока не реализованы. Токен входа хранится только до закрытия приложения.',
          ),
        ],
      ),
    ),
  );
}
