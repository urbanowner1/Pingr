import 'dart:io';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:window_manager/window_manager.dart';
import 'data/session.dart';
import 'data/store.dart';
import 'data/cloud_store.dart';
import 'data/default_cloud.dart';
import 'ui/auth.dart';
import 'ui/home.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows) {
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
  final store = await Store.open();
  runApp(
    Pingr(
      session: Session(
        store,
        cloudConfig: await CloudConfig.load(store.root) ?? defaultCloud,
      ),
    ),
  );
}

class Pingr extends StatefulWidget {
  final Session session;
  const Pingr({super.key, required this.session});
  @override
  State<Pingr> createState() => _PingrState();
}

class _PingrState extends State<Pingr> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    widget.session.foreground = state == AppLifecycleState.resumed;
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
            title: 'Pingr',
            debugShowCheckedModeBanner: false,
            locale: const Locale('ru'),
            supportedLocales: const [Locale('ru')],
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
