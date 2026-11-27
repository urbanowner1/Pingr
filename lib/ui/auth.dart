import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../data/session.dart';
import 'shared.dart';

class AuthScreen extends StatefulWidget {
  final bool additional;
  const AuthScreen({super.key, this.additional = false});
  @override
  State<AuthScreen> createState() => _AuthState();
}

class _AuthState extends State<AuthScreen> {
  final email = TextEditingController(),
      password = TextEditingController(),
      name = TextEditingController(),
      handle = TextEditingController();
  bool register = false, busy = false;
  int avatar = 0;
  String? error;
  @override
  void dispose() {
    for (final c in [email, password, name, handle]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> submit() async {
    if (busy) return;
    final s = Scope.of(context);
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final user = register
          ? await s.store.register(
              email.text,
              password.text,
              handle.text,
              name.text,
              avatar,
            )
          : await s.store.login(email.text, password.text);
      if (!mounted) return;
      if (widget.additional && s.active?.id == user.id) Navigator.pop(context);
      await s.activate(user);
    } catch (e) {
      if (mounted)
        setState(
          () => error = e is FormatException ? e.message : 'Ошибка входа: $e',
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: widget.additional
        ? pingrBar(context, title: const Text('Добавить профиль'))
        : null,
    body: SafeArea(
      child: bounded(
        ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(28),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: Icon(
                CupertinoIcons.chat_bubble_2,
                size: 52,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Pingr',
              style: Theme.of(
                context,
              ).textTheme.displayMedium?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 24),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Вход')),
                ButtonSegment(value: true, label: Text('Регистрация')),
              ],
              selected: {register},
              onSelectionChanged: busy
                  ? null
                  : (v) => setState(() {
                      register = v.first;
                      error = null;
                    }),
            ),
            const SizedBox(height: 20),
            for (final f in [
              (email, 'Email'),
              if (register) (handle, '@username'),
              if (register) (name, 'Псевдоним'),
              (password, 'Пароль'),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextField(
                  controller: f.$1,
                  enabled: !busy,
                  obscureText: f.$1 == password,
                  keyboardType: f.$1 == email
                      ? TextInputType.emailAddress
                      : null,
                  decoration: InputDecoration(labelText: f.$2),
                  onSubmitted: f.$1 == password ? (_) => submit() : null,
                ),
              ),
            if (register)
              Wrap(
                spacing: 6,
                children: List.generate(
                  colors.length,
                  (i) => IconButton(
                    tooltip: 'Цвет аватара ${i + 1}',
                    onPressed: () => setState(() => avatar = i),
                    icon: CircleAvatar(
                      radius: 15,
                      backgroundColor: colors[i],
                      child: i == avatar
                          ? const Icon(
                              CupertinoIcons.checkmark,
                              color: Colors.white,
                              size: 17,
                            )
                          : null,
                    ),
                  ),
                ),
              ),
            if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: busy ? null : submit,
              child: Text(
                busy
                    ? 'Подождите…'
                    : register
                    ? 'Создать профиль'
                    : 'Войти',
              ),
            ),
          ],
        ),
        width: 480,
      ),
    ),
  );
}
