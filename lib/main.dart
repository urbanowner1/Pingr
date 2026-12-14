import 'dart:io';
import 'web_runtime_stub.dart' if (dart.library.html) 'web_runtime.dart';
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
import 'ui/wallet.dart';
import 'ui/web_account.dart';
import 'ui/home.dart';
import 'ui/theme.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kIsWeb && args.length == 2 && args.first == '--persistence-probe') {
    try {
      await persistenceProbe(args[1]);
      exit(0);
    } catch (_) {
      exit(1);
    }
  }
  if (!kIsWeb && Platform.isWindows) {
    await windowManager.ensureInitialized();
    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(1000, 720),
        minimumSize: Size(440, 520),
        center: true,
        title: 'Pingr',
      ),
      () async {
        await windowManager.show();
        await windowManager.focus();
      },
    );
  }
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Pingr · MIT',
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
                'Эта сборка Pingr не настроена. Используйте готовый выпуск или задайте параметры сборки по инструкции проекта.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ),
    );
    return;
  }
  final session = kIsWeb
      ? Session.web(defaultCloud, browserTransport,
          credentialVault: const SystemCredentialVault())
      : Session.connected(await Store.open(), defaultCloud,
          credentialVault: const SystemCredentialVault());
  try {
    await session.restore();
  } catch (_) {
    /* Allow sign-in if OS storage is unavailable. */
  }
  if (kIsWeb) {
    runApp(Pingr(session: session));
    return;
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
              'Не удалось открыть защищённые настройки устройства. Перезапустите Pingr.',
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
  late bool _register = currentScreen() == '/reg/';
  late final String _destination = webDestination();
  late final String? _pack = kIsWeb && _destination == '/buy/'
      ? Uri.base.queryParameters['pack'] : null;
  void _syncWeb(bool signedIn) => showScreen(
    signedIn ? _destination : (_register ? '/reg/' : '/login/'),
    next: signedIn || _destination == '/chat/' ? null : _destination,
    pack: _pack,
  );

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
        final signedIn = widget.session.active != null;
        if (kIsWeb) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _syncWeb(signedIn);
          });
        }

        return DynamicColorBuilder(
          builder: (light, dark) => MaterialApp(
            key: ValueKey((
              widget.session.store.isCloud,
              widget.session.cloudConfig?.url,
              widget.session.active?.id,
            )),
            scaffoldMessengerKey: _messenger,
            title: 'Pingr',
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
            home: !signedIn
                ? AuthScreen(
                    initialRegister: _register,
                    onRegisterChanged: kIsWeb ? (value) {
                      _register = value;
                      _syncWeb(false);
                    } : null,
                  )
                : !kIsWeb || _destination == '/chat/'
                ? const HomeScreen()
                : _destination == '/buy/'
                ? WalletPage(startOnPacks: true, selectedPack: _pack)
                : WebAccount(showDownloads: _destination == '/downloads/'),
          ),
        );
      },
    ),
  );
}
