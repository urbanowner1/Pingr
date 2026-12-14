import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../web_runtime_stub.dart' if (dart.library.html) '../web_runtime.dart';
import '../data/cloud_store.dart';
import '../data/session.dart';

class WebAccount extends StatefulWidget {
  final bool showDownloads;
  const WebAccount({super.key, required this.showDownloads});

  @override
  State<WebAccount> createState() => _WebAccountState();
}

class _WebAccountState extends State<WebAccount> {
  bool _busy = false;
  String? _error;

  Future<void> _download(String platform) async {
    final session = Scope.of(context);
    final cloud = session.store;
    final actor = session.active?.id;
    if (_busy || cloud is! CloudStore || actor == null) return;
    setState(() { _busy = true; _error = null; });
    try {
      await cloud.validateSession();
      if (!mounted || !identical(session.store, cloud) || session.active?.id != actor) return;
      final token = cloud.accessToken;
      if (token == null) throw StateError('Войдите снова');
      final reply = await browserTransport('POST', Uri.base.resolve('/client-files/request'), {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      }, utf8.encode(jsonEncode({'platform': platform})));
      if (reply.status != 200) throw StateError('Не удалось подготовить загрузку (${reply.status})');
      final path = (jsonDecode(utf8.decode(reply.bytes)) as Map)['path'];
      if (path is! String || !RegExp(r'^/client-files/[A-Za-z0-9_-]{32,64}$').hasMatch(path)) {
        throw StateError('Некорректная ссылка на загрузку');
      }
      if (!mounted || session.active?.id != actor) return;
      if (!await launchUrl(Uri.base.resolve(path), webOnlyWindowName: '_self')) {
        throw StateError('Не удалось начать загрузку');
      }
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(String path) async {
    final uri = Uri.base.resolve(path);
    await launchUrl(uri, webOnlyWindowName: '_self');
  }

  @override
  Widget build(BuildContext context) {
    final user = Scope.of(context).active;
    return Scaffold(
      appBar: AppBar(title: Text(widget.showDownloads ? 'Скачать Pingr' : 'Личный кабинет')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(24),
            children: [
              Text(user?.displayName ?? 'Pingr', style: Theme.of(context).textTheme.headlineSmall),
              if (user != null) Text('@${user.username}'),
              const SizedBox(height: 16),
              if (widget.showDownloads) ...[
                FilledButton(onPressed: _busy ? null : () => _download('android'), child: const Text('Скачать APK для Android ARM64')),
                OutlinedButton(onPressed: _busy ? null : () => _download('windows'), child: const Text('Скачать для Windows')),
              ] else
                FilledButton(onPressed: () => _open('/downloads/'), child: const Text('Скачать приложение')),
              OutlinedButton(onPressed: () => _open('/buy/'), child: const Text('Тарифы и покупка кубков')),
              TextButton(onPressed: () => _open('/chat/'), child: const Text('Открыть чаты')),
              if (_error != null) Text(_error!),
            ],
          ),
        ),
      ),
    );
  }
}
