import 'dart:io';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:window_manager/window_manager.dart';
import 'data/session.dart';
import 'data/store.dart';
import 'ui/auth.dart';
import 'ui/home.dart';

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
  runApp(Pingr(session: Session(await Store.open())));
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
  }

  @override
  Widget build(BuildContext context) => Scope(
    session: widget.session,
    child: AnimatedBuilder(
      animation: widget.session,
      builder: (context, _) {
        final a = widget.session.appearance;
        ThemeData theme(Brightness brightness, ColorScheme? dynamicScheme) {
          final seed = switch (a.palette) {
            'neon' => const Color(0xFFBE21F3),
            'mono' => Colors.grey,
            _ => const Color(0xFF1A73E8),
          };
          var scheme = ColorScheme.fromSeed(
            seedColor: seed,
            brightness: brightness,
            dynamicSchemeVariant: a.palette == 'mono'
                ? DynamicSchemeVariant.monochrome
                : DynamicSchemeVariant.tonalSpot,
          );
          if (a.palette == 'dynamic' && dynamicScheme != null)
            scheme = dynamicScheme;
          if (a.palette == 'sapphire' && brightness == Brightness.light)
            scheme = scheme.copyWith(primary: seed, onPrimary: Colors.white);
          if (a.palette == 'neon')
            scheme = scheme.copyWith(
              primary: brightness == Brightness.dark
                  ? const Color(0xFF5DF9EB)
                  : const Color(0xFF7312AA),
            );
          if (a.mode == 'black')
            scheme = scheme.copyWith(
              surface: Colors.black,
              surfaceContainer: const Color(0xFF101010),
            );
          return ThemeData(
            useMaterial3: true,
            colorScheme: scheme,
            scaffoldBackgroundColor: scheme.surface,
            cardTheme: CardThemeData(
              color: scheme.surfaceContainer,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(a.card),
              ),
            ),
            inputDecorationTheme: InputDecorationTheme(
              filled: true,
              fillColor: scheme.surfaceContainer,
              border: OutlineInputBorder(
                borderSide: BorderSide.none,
                borderRadius: BorderRadius.circular(a.card),
              ),
            ),
          );
        }

        return DynamicColorBuilder(
          builder: (light, dark) => MaterialApp(
            key: ValueKey(widget.session.active?.id),
            title: 'Pingr',
            debugShowCheckedModeBanner: false,
            locale: const Locale('ru'),
            supportedLocales: const [Locale('ru')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            theme: theme(Brightness.light, light),
            darkTheme: theme(Brightness.dark, dark),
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
