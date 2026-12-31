import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../data/session.dart';
import '../data/validation.dart';
import 'shared.dart';
import 'motion.dart';
import '../app_info.dart';
import 'support_contacts.dart';

class AuthScreen extends StatefulWidget {
  final bool additional;
  final bool initialRegister;
  final ValueChanged<bool>? onRegisterChanged;
  const AuthScreen({
    super.key,
    this.additional = false,
    this.initialRegister = false,
    this.onRegisterChanged,
  });
  @override
  State<AuthScreen> createState() => _AuthState();
}

class _AuthState extends State<AuthScreen> {
  final email = TextEditingController(),
      password = TextEditingController(),
      name = TextEditingController(),
      handle = TextEditingController();
  GlobalKey<FormState> formKey = GlobalKey<FormState>();
  late bool register = widget.initialRegister;
  bool busy = false, showPassword = false, attempted = false;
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
    setState(() => attempted = true);
    if (!formKey.currentState!.validate()) return;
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

  Widget field(
    String title,
    TextEditingController controller,
    IconData icon,
    String hint,
    FormFieldValidator<String> validator, {
    bool secret = false,
    TextInputType? keyboard,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 17),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 8),
            child: Text(
              title,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
          TextFormField(
            key: ValueKey(controller),
            controller: controller,
            enabled: !busy,
            validator: validator,
            obscureText: secret && !showPassword,
            autocorrect: !secret && controller == name,
            enableSuggestions: !secret,
            keyboardType: keyboard,
            textInputAction: secret
                ? TextInputAction.done
                : TextInputAction.next,
            onFieldSubmitted: secret ? (_) => submit() : null,
            decoration: InputDecoration(
              hintText: hint,
              errorMaxLines: 3,
              prefixIcon: Icon(icon, size: 19),
              suffixIcon: secret
                  ? action(
                      showPassword ? 'Скрыть пароль' : 'Показать пароль',
                      showPassword
                          ? CupertinoIcons.eye_slash
                          : CupertinoIcons.eye,
                      busy
                          ? null
                          : () => setState(() => showPassword = !showPassword),
                    )
                  : null,
            ),
          ),
        ],
      ),
    );
  }

  Widget profileColors(ColorScheme scheme) =>
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: name,
        builder: (_, value, __) {
          final initial = value.text.trim().isEmpty
              ? 'Я'
              : value.text.trim().characters.first.toUpperCase();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Цвет профиля',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: List.generate(
                  colors.length,
                  (i) => Semantics(
                    selected: avatar == i,
                    label: 'Цвет аватара ${i + 1}',
                    child: InkWell(
                      onTap: busy ? null : () => setState(() => avatar = i),
                      borderRadius: BorderRadius.circular(15),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(15),
                          color: colors[i].withValues(alpha: .2),
                          border: Border.all(
                            color: avatar == i ? colors[i] : Colors.transparent,
                            width: 2,
                          ),
                        ),
                        child: Center(
                          child: avatar == i
                              ? Icon(
                                  CupertinoIcons.checkmark,
                                  size: 20,
                                  color: scheme.onSurface,
                                )
                              : Text(
                                  initial,
                                  style: TextStyle(
                                    color: colors[i],
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 22),
            ],
          );
        },
      );

  Widget form(ColorScheme scheme, bool wide) => Container(
    constraints: const BoxConstraints(maxWidth: 440),
    padding: EdgeInsets.all(wide ? 32 : 24),
    decoration: BoxDecoration(
      color: scheme.surfaceContainer,
      borderRadius: BorderRadius.circular(24),
      border: Border.all(
        color: scheme.outlineVariant.withValues(alpha: .7),
        width: .7,
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: .06),
          blurRadius: 48,
          offset: const Offset(0, 18),
        ),
      ],
    ),
    child: Form(
      key: formKey,
      autovalidateMode: attempted
          ? AutovalidateMode.onUserInteraction
          : AutovalidateMode.disabled,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            register ? 'Создать профиль' : 'С возвращением',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          const SizedBox(height: 8),
          Text(
            register
                ? 'Выберите, как вас будут видеть в чатах.'
                : Scope.of(context).store.isCloud
                ? 'Войдите в свой аккаунт Pingr.'
                : 'Войдите в свой локальный профиль.',
            style: TextStyle(
              fontSize: 13,
              height: 1.5,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            child: CupertinoSlidingSegmentedControl<bool>(
              groupValue: register,
              backgroundColor: scheme.surfaceContainerHigh,
              thumbColor: scheme.surfaceContainerHighest,
              padding: const EdgeInsets.all(4),
              children: {
                false: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  child: Text(
                    'Вход',
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: register
                          ? scheme.onSurfaceVariant
                          : scheme.onSurface,
                    ),
                  ),
                ),
                true: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  child: Text(
                    'Регистрация',
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: register
                          ? scheme.onSurface
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              },
              onValueChanged: (value) {
                if (busy || value == null || value == register) return;
                setState(() {
                  register = value;
                  attempted = false;
                  error = null;
                  formKey = GlobalKey<FormState>();
                });
                widget.onRegisterChanged?.call(value);
              },
            ),
          ),
          const SizedBox(height: 24),
          if (!register &&
              !widget.additional &&
              Scope.of(context).store.isCloud)
            for (final user in Scope.of(context).unlocked.values)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Avatar(user: user, size: 36),
                title: Text(user.displayName),
                subtitle: Text('@${user.username}'),
                trailing: const Icon(CupertinoIcons.chevron_right, size: 16),
                onTap: busy
                    ? null
                    : () async {
                        setState(() => busy = true);
                        try {
                          await Scope.of(context).activate(user);
                        } catch (e) {
                          if (mounted) setState(() => error = e.toString());
                        } finally {
                          if (mounted) setState(() => busy = false);
                        }
                      },
              ),
          field(
            'Email',
            email,
            CupertinoIcons.mail,
            'you@example.com',
            validateEmail,
            keyboard: TextInputType.emailAddress,
          ),
          if (register) ...[
            field(
              'Имя пользователя',
              handle,
              CupertinoIcons.at,
              'alex или алекс',
              validateUsername,
            ),
            field(
              'Ваше имя',
              name,
              CupertinoIcons.person,
              'Как к вам обращаться',
              validateDisplayName,
            ),
          ],
          field(
            'Пароль',
            password,
            CupertinoIcons.lock,
            register ? 'Минимум 8 символов' : 'Введите пароль',
            register
                ? validatePassword
                : (v) => v == null || v.isEmpty ? 'Введите пароль' : null,
            secret: true,
          ),
          if (register) profileColors(scheme),
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.errorContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      CupertinoIcons.exclamationmark_circle,
                      size: 18,
                      color: scheme.onErrorContainer,
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        error!,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.5,
                          color: scheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          FilledButton(
            key: const ValueKey('auth-submit'),
            onPressed: busy ? null : submit,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (busy)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                if (busy) const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    busy
                        ? 'Подождите…'
                        : register
                        ? 'Создать профиль'
                        : 'Войти',
                    textAlign: TextAlign.center,
                  ),
                ),
                if (!busy) ...[
                  const SizedBox(width: 10),
                  const Icon(CupertinoIcons.arrow_right, size: 17),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          const SupportContacts(),
          Text(
            'Pingr $pingrVersion',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11,
              height: 1.5,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: widget.additional
          ? pingrBar(context, title: const Text('Добавить профиль'))
          : null,
      body: MotionEntry(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(-.8, -.7),
              radius: 1.35,
              colors: [scheme.primary.withValues(alpha: .09), scheme.surface],
            ),
          ),
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, box) {
                final wide = box.maxWidth >= 900;
                return SingleChildScrollView(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: box.maxHeight),
                    child: Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: wide ? 48 : 18,
                          vertical: wide ? 32 : 24,
                        ),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1040),
                          child: wide
                              ? Row(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Expanded(
                                      child: Padding(
                                        padding: const EdgeInsets.only(
                                          right: 72,
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            const PingrMark(size: 66),
                                            const SizedBox(height: 26),
                                            Text(
                                              'Pingr',
                                              style: TextStyle(
                                                fontSize: 54,
                                                height: 1.1,
                                                fontWeight: FontWeight.w700,
                                                letterSpacing: -2,
                                                color: scheme.onSurface,
                                              ),
                                            ),
                                            const SizedBox(height: 20),
                                            Text(
                                              Scope.of(context).store.isCloud
                                                  ? 'Общайтесь с друзьями\nмежду устройствами.'
                                                  : 'Сообщения, заметки и файлы\nна вашем устройстве.',
                                              style: TextStyle(
                                                fontSize: 21,
                                                height: 1.55,
                                                letterSpacing: -.5,
                                                color: scheme.onSurfaceVariant,
                                              ),
                                            ),
                                            const SizedBox(height: 32),
                                            Wrap(
                                              spacing: 8,
                                              runSpacing: 8,
                                              children: [
                                                for (final feature in [
                                                  (
                                                    CupertinoIcons.chat_bubble,
                                                    'Личные чаты',
                                                  ),
                                                  (
                                                    CupertinoIcons.bookmark,
                                                    'Избранное',
                                                  ),
                                                  (CupertinoIcons.doc, 'Файлы'),
                                                ])
                                                  Container(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 11,
                                                          vertical: 9,
                                                        ),
                                                    decoration: BoxDecoration(
                                                      color: scheme
                                                          .surfaceContainer
                                                          .withValues(
                                                            alpha: .75,
                                                          ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            12,
                                                          ),
                                                      border: Border.all(
                                                        color: scheme
                                                            .outlineVariant
                                                            .withValues(
                                                              alpha: .7,
                                                            ),
                                                        width: .6,
                                                      ),
                                                    ),
                                                    child: Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Icon(
                                                          feature.$1,
                                                          size: 14,
                                                          color: scheme.primary,
                                                        ),
                                                        const SizedBox(
                                                          width: 6,
                                                        ),
                                                        Text(
                                                          feature.$2,
                                                          style: TextStyle(
                                                            fontSize: 10,
                                                            color: scheme
                                                                .onSurfaceVariant,
                                                            fontWeight:
                                                                FontWeight.w500,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    Flexible(child: form(scheme, true)),
                                  ],
                                )
                              : Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        PingrMark(size: 36),
                                        SizedBox(width: 11),
                                        Text(
                                          'Pingr',
                                          style: TextStyle(
                                            fontSize: 25,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: -.8,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 26),
                                    form(scheme, false),
                                  ],
                                ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
