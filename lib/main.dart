import 'dart:io';
import 'data/device_runtime.dart';
import 'ui/device_settings.dart';
import 'ui/call_overlay.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:window_manager/window_manager.dart';
import 'data/session.dart';
import 'data/store.dart';
import 'data/default_cloud.dart';
import 'data/saved_sessions.dart';
import 'data/persistence_probe.dart';
import 'ui/auth.dart';
import 'ui/home.dart';
import 'ui/theme.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (args.length == 2 && args.first == '--persistence-probe') {
    try {
      await persistenceProbe(args[1]);
      exit(0);
    } catch (_) {
      exit(1);
    }
  }
  if (Platform.isWindows) {
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(1000, 720),
        minimumSize: Size(440, 520),
        center: true,
        title: 'Ryadom',
      ),
      () async {
        await windowManager.show();
        await windowManager.focus();
      },
    );
  }
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Ryadom · MIT',
    ], await rootBundle.loadString('LICENSE'));
  });
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Inter',
    ], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Apple Emoji artwork / emoji-datasource',
    ], await rootBundle.loadString('assets/emoji/NOTICE-apple.txt'));
  });
  if (defaultCloud.url.isEmpty || defaultCloud.publicKey.isEmpty) {
    runApp(
      const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: Text(
                'Эта сборка Ryadom не настроена. Используйте готовый выпуск или задайте параметры сборки по инструкции проекта.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ),
    );
    return;
  }
  final store = await Store.open();
  final session = Session.connected(
    store,
    defaultCloud,
    credentialVault: const SystemCredentialVault(),
  );
  try {
    await session.restore();
  } catch (_) {
    /* Allow sign-in if OS storage is unavailable. */
  }
  final services = AppServices(session);
  try {
    await services.init();
  } catch (_) {
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text(
              'Не удалось открыть защищённые настройки устройства. Перезапустите Ryadom.',
            ),
          ),
        ),
      ),
    );
    return;
  }
  // init follows restore, so configure the currently restored account as well.
  await services.activateCurrent();
  runApp(Pingr(session: session, services: services));
}

class Pingr extends StatefulWidget {
  final Session session;
  final AppServices? services;
  const Pingr({super.key, required this.session, this.services});
  @override
  State<Pingr> createState() => _PingrState();
}

class _PingrState extends State<Pingr> with WidgetsBindingObserver {
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  String _lastCallError = '';
  void _callFeedback() {
    final text = widget.services?.calls.error ?? '';
    if (text.isEmpty) {
      _lastCallError = '';
      return;
    }
    if (text == _lastCallError) return;
    _lastCallError = text;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final message = text.replaceFirst(RegExp(r'^FormatException:\s*'), '');
      _messenger.currentState
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.services?.calls.addListener(_callFeedback);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.services?.calls.removeListener(_callFeedback);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    widget.session.foreground = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden)
      widget.services?.background();
    widget.session.presence.value++;
    widget.session.pulse();
  }

  @override
  Widget build(BuildContext context) => Scope(
    session: widget.session,
    child: AnimatedBuilder(
      animation: widget.session,
      builder: (context, _) {
        final a = widget.session.appearance;

        return DynamicColorBuilder(
          builder: (light, dark) => MaterialApp(
            key: ValueKey((
              widget.session.store.isCloud,
              widget.session.cloudConfig?.url,
              widget.session.active?.id,
            )),
            scaffoldMessengerKey: _messenger,
            title: 'Ryadom',
            debugShowCheckedModeBanner: false,
            builder: (context, child) => TooltipVisibility(
              visible: a.tooltips,
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  disableAnimations:
                      !a.animations || MediaQuery.of(context).disableAnimations,
                ),
                child: widget.services == null
                    ? child!
                    : AppLockGate(
                        lock: widget.services!.lock,
                        child: AnimatedBuilder(
                          animation: widget.services!.calls,
                          builder: (context, _) => Stack(
                            fit: StackFit.expand,
                            children: [
                              child!,
                              if (widget.services!.calls.active)
                                CallOverlay(call: widget.services!.calls),
                            ],
                          ),
                        ),
                      ),
              ),
            ),
            locale: Locale(a.language),
            supportedLocales: const [Locale('ru'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: pingrTheme(a, Brightness.light, light),
            darkTheme: pingrTheme(a, Brightness.dark, dark),
            themeMode: switch (a.mode) {
              'light' => ThemeMode.light,
              'dark' || 'black' => ThemeMode.dark,
              _ => ThemeMode.system,
            },
            home: widget.session.active == null
                ? const AuthScreen()
                : const HomeScreen(),
          ),
        );
      },
    ),
  );
}
