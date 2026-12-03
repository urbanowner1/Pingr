import 'package:flutter/material.dart';
import '../data/session.dart';

ThemeData pingrTheme(
  Appearance a,
  Brightness brightness,
  ColorScheme? dynamicScheme,
) {
  final dark = brightness == Brightness.dark;
  final seed = switch (a.palette) {
    'neon' => const Color(0xFFAD37E8),
    'mono' => const Color(0xFF777777),
    'emerald' => const Color(0xFF087F68),
    'rose' => const Color(0xFFC54470),
    'amber' => const Color(0xFFB56814),
    'lilac' => const Color(0xFF7960C9),
    _ => const Color(0xFF1A73E8),
  };
  var scheme = ColorScheme.fromSeed(
    seedColor: seed,
    brightness: brightness,
    contrastLevel: a.contrast ? .5 : 0,
    dynamicSchemeVariant: a.palette == 'mono'
        ? DynamicSchemeVariant.monochrome
        : DynamicSchemeVariant.tonalSpot,
  );
  if (a.palette == 'dynamic' && dynamicScheme != null) scheme = dynamicScheme;
  if (a.palette == 'sapphire' ||
      (a.palette == 'dynamic' && dynamicScheme == null)) {
    scheme = scheme.copyWith(
      primary: const Color(0xFF1A73E8),
      onPrimary: Colors.white,
      primaryContainer: dark
          ? const Color(0xFF172F51)
          : const Color(0xFFE7F0FF),
      onPrimaryContainer: dark
          ? const Color(0xFFBAD5FF)
          : const Color(0xFF1753A6),
      surface: dark ? const Color(0xFF0D141D) : const Color(0xFFF4F7FB),
      surfaceContainerLowest: dark ? const Color(0xFF101722) : Colors.white,
      surfaceContainer: dark ? const Color(0xFF15202E) : Colors.white,
      surfaceContainerHigh: dark
          ? const Color(0xFF1B2A3A)
          : const Color(0xFFEDF2FA),
      surfaceContainerHighest: dark ? const Color(0xFF243548) : Colors.white,
      onSurface: dark ? const Color(0xFFF0F4FC) : const Color(0xFF192539),
      onSurfaceVariant: dark
          ? const Color(0xFF97A7BD)
          : const Color(0xFF718096),
      outlineVariant: dark ? const Color(0xFF2A374B) : const Color(0xFFDFE5EF),
    );
  }
  if (a.palette == 'neon') {
    scheme = scheme.copyWith(
      primary: dark ? const Color(0xFF65EADD) : const Color(0xFF7C25B5),
      onPrimary: dark ? const Color(0xFF092B28) : Colors.white,
    );
  }
  if (a.mode == 'black') {
    scheme = scheme.copyWith(
      surface: Colors.black,
      surfaceContainerLowest: Colors.black,
      surfaceContainer: const Color(0xFF101010),
      surfaceContainerHigh: const Color(0xFF191919),
      surfaceContainerHighest: const Color(0xFF252525),
    );
  }
  if (a.contrast) {
    scheme = scheme.copyWith(
      onSurface: dark ? Colors.white : const Color(0xFF111827),
      onSurfaceVariant: dark
          ? const Color(0xFFCBD5E1)
          : const Color(0xFF334155),
      outlineVariant: dark ? const Color(0xFF607087) : const Color(0xFF93A1B5),
    );
  }
  final outline = OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: BorderSide(color: scheme.outlineVariant, width: .8),
  );
  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: 'Inter',
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
  );
  return base.copyWith(
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        for (final platform in TargetPlatform.values)
          platform: a.animations
              ? const _SlidePageTransitionsBuilder()
              : const _NoMotion(),
      },
    ),
    textTheme: base.textTheme.copyWith(
      headlineLarge: base.textTheme.headlineLarge?.copyWith(
        fontSize: 30,
        fontWeight: FontWeight.w700,
        letterSpacing: -1,
      ),
      headlineMedium: base.textTheme.headlineMedium?.copyWith(
        fontSize: 26,
        fontWeight: FontWeight.w700,
        letterSpacing: -.8,
      ),
      titleLarge: base.textTheme.titleLarge?.copyWith(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        letterSpacing: -.4,
      ),
      titleMedium: base.textTheme.titleMedium?.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
      bodyMedium: base.textTheme.bodyMedium?.copyWith(
        fontSize: 14,
        height: 1.45,
      ),
      bodySmall: base.textTheme.bodySmall?.copyWith(
        fontSize: 12,
        color: scheme.onSurfaceVariant,
        height: 1.4,
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surfaceContainer,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      toolbarHeight: 70,
      titleTextStyle: TextStyle(
        fontFamily: 'Inter',
        fontSize: 19,
        fontWeight: FontWeight.w600,
        color: scheme.onSurface,
      ),
      shape: Border(
        bottom: BorderSide(color: scheme.outlineVariant, width: .5),
      ),
    ),
    cardTheme: CardThemeData(
      margin: EdgeInsets.zero,
      elevation: a.shadows ? 2 : 0,
      shadowColor: Colors.black.withValues(alpha: .08),
      color: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(a.card),
        side: BorderSide(
          color: scheme.outlineVariant.withValues(alpha: .65),
          width: .7,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHigh,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      border: outline,
      enabledBorder: outline,
      focusedBorder: outline.copyWith(
        borderSide: BorderSide(color: scheme.primary, width: 1.6),
      ),
      errorBorder: outline.copyWith(
        borderSide: BorderSide(color: scheme.error),
      ),
      focusedErrorBorder: outline.copyWith(
        borderSide: BorderSide(color: scheme.error, width: 1.6),
      ),
      floatingLabelBehavior: FloatingLabelBehavior.never,
      errorMaxLines: 3,
      hintStyle: TextStyle(fontSize: 14, color: scheme.onSurfaceVariant),
      prefixIconColor: scheme.onSurfaceVariant,
      suffixIconColor: scheme.onSurfaceVariant,
      errorStyle: TextStyle(fontSize: 12, height: 1.4, color: scheme.error),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(44, 50),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        textStyle: const TextStyle(
          fontFamily: 'Inter',
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style:
          IconButton.styleFrom(
            minimumSize: const Size(42, 42),
            iconSize: 21,
            foregroundColor: scheme.onSurfaceVariant,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(13),
            ),
          ).copyWith(
            animationDuration: a.animations
                ? const Duration(milliseconds: 160)
                : Duration.zero,
            overlayColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.pressed)
                  ? scheme.primary.withValues(alpha: .16)
                  : states.contains(WidgetState.hovered)
                  ? scheme.primary.withValues(alpha: .07)
                  : null,
            ),
          ),
    ),
    listTileTheme: ListTileThemeData(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
      iconColor: scheme.onSurfaceVariant,
      titleTextStyle: base.textTheme.titleMedium?.copyWith(
        fontSize: 14,
        fontWeight: FontWeight.w600,
      ),
      subtitleTextStyle: base.textTheme.bodySmall?.copyWith(
        color: scheme.onSurfaceVariant,
        height: 1.45,
      ),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      thickness: .6,
      space: 1,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainer,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      showDragHandle: true,
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 3,
      activeTrackColor: scheme.primary,
      inactiveTrackColor: scheme.outlineVariant,
      thumbColor: scheme.primary,
      overlayColor: scheme.primary.withValues(alpha: .1),
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
    ),
  );
}

/// Horizontal slide used on every platform; replaces the Cupertino builder,
/// which is no longer a class in Flutter 3.47.
class _SlidePageTransitionsBuilder extends PageTransitionsBuilder {
  const _SlidePageTransitionsBuilder();
  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => SlideTransition(
    position: Tween<Offset>(
      begin: const Offset(1, 0),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
    child: child,
  );
}

class _NoMotion extends PageTransitionsBuilder {
  const _NoMotion();
  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => child;
}
