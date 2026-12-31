import 'package:flutter/material.dart';

/// Pingr's own sapphire palette, using the same locally bundled Inter family
/// as the messenger. No Google Fonts, browser CDN or remote typography.
ThemeData pingrAdminTheme() {
  const primary=Color(0xFF1A73E8);
  const surface=Color(0xFF0D141D);
  const card=Color(0xFF15202E);
  const raised=Color(0xFF1B2A3A);
  const fg=Color(0xFFF0F4FC);
  const muted=Color(0xFF97A7BD);
  const line=Color(0xFF2A374B);
  final scheme=ColorScheme.fromSeed(seedColor:primary,brightness:Brightness.dark)
      .copyWith(
        primary:primary,onPrimary:Colors.white,
        primaryContainer:const Color(0xFF172F51),
        onPrimaryContainer:const Color(0xFFBAD5FF),
        secondary:const Color(0xFF8CBAFF),
        onSecondary:const Color(0xFF0D2548),
        secondaryContainer:const Color(0xFF20344F),
        onSecondaryContainer:const Color(0xFFCEE0FF),
        tertiary:const Color(0xFF82DCC4),
        surface:surface,
        surfaceContainerLowest:const Color(0xFF101722),
        surfaceContainerLow:const Color(0xFF111B28),
        surfaceContainer:card,
        surfaceContainerHigh:raised,
        surfaceContainerHighest:const Color(0xFF243548),
        onSurface:fg,onSurfaceVariant:muted,
        outline:const Color(0xFF52617A),outlineVariant:line,
      );
  final base=ThemeData(useMaterial3:true,brightness:Brightness.dark,colorScheme:scheme,
      scaffoldBackgroundColor:surface,
      fontFamily:'Inter',fontFamilyFallback:const ['Inter']);
  final text=base.textTheme.apply(fontFamily:'Inter',
      fontFamilyFallback:const ['Inter'],bodyColor:fg,displayColor:fg);
  final outline=OutlineInputBorder(borderRadius:BorderRadius.circular(14),
      borderSide:const BorderSide(color:line,width:1));
  final buttonText=const TextStyle(fontFamily:'Inter',fontSize:14,fontWeight:FontWeight.w600);
  final buttonShape=RoundedRectangleBorder(borderRadius:BorderRadius.circular(14));
  return base.copyWith(
    textTheme:text.copyWith(
      headlineLarge:text.headlineLarge?.copyWith(fontWeight:FontWeight.w700,letterSpacing:-1),
      headlineMedium:text.headlineMedium?.copyWith(fontWeight:FontWeight.w700,letterSpacing:-.7),
      titleLarge:text.titleLarge?.copyWith(fontWeight:FontWeight.w600,letterSpacing:-.4),
      titleMedium:text.titleMedium?.copyWith(fontWeight:FontWeight.w600),
      bodyMedium:text.bodyMedium?.copyWith(height:1.45),
      bodySmall:text.bodySmall?.copyWith(color:muted,height:1.4),
    ),
    primaryTextTheme:base.primaryTextTheme.apply(fontFamily:'Inter',
        fontFamilyFallback:const ['Inter']),
    appBarTheme:const AppBarTheme(backgroundColor:card,foregroundColor:fg,
      surfaceTintColor:Colors.transparent,elevation:0,scrolledUnderElevation:0,
      toolbarHeight:70,shape:Border(bottom:BorderSide(color:line)),
      titleTextStyle:TextStyle(fontFamily:'Inter',fontWeight:FontWeight.w600,fontSize:19,color:fg)),
    cardTheme:CardThemeData(color:card,elevation:0,margin:EdgeInsets.zero,
      surfaceTintColor:Colors.transparent,shape:RoundedRectangleBorder(
        borderRadius:BorderRadius.circular(20),side:const BorderSide(color:line))),
    inputDecorationTheme:InputDecorationTheme(filled:true,fillColor:raised,
      contentPadding:const EdgeInsets.symmetric(horizontal:16,vertical:16),
      border:outline,enabledBorder:outline,focusedBorder:outline.copyWith(
        borderSide:const BorderSide(color:primary,width:1.6)),
      errorBorder:outline.copyWith(borderSide:BorderSide(color:scheme.error)),
      prefixIconColor:muted,suffixIconColor:muted,
      labelStyle:const TextStyle(fontFamily:'Inter',color:muted),errorMaxLines:3,
      hintStyle:const TextStyle(fontFamily:'Inter',color:muted)),
    filledButtonTheme:FilledButtonThemeData(style:FilledButton.styleFrom(
      minimumSize:const Size(44,50),backgroundColor:primary,foregroundColor:Colors.white,
      textStyle:buttonText,shape:buttonShape)),
    outlinedButtonTheme:OutlinedButtonThemeData(style:OutlinedButton.styleFrom(
      minimumSize:const Size(44,44),foregroundColor:scheme.secondary,
      textStyle:buttonText,shape:buttonShape,side:const BorderSide(color:line))),
    textButtonTheme:TextButtonThemeData(style:TextButton.styleFrom(
      foregroundColor:scheme.secondary,textStyle:buttonText)),
    dividerTheme:const DividerThemeData(color:line,thickness:1,space:1),
    navigationRailTheme:NavigationRailThemeData(backgroundColor:card,
      indicatorColor:scheme.primaryContainer,
      selectedIconTheme:IconThemeData(color:scheme.secondary,size:23),
      unselectedIconTheme:const IconThemeData(color:muted,size:22),
      selectedLabelTextStyle:const TextStyle(fontFamily:'Inter',color:fg,fontWeight:FontWeight.w600),
      unselectedLabelTextStyle:const TextStyle(fontFamily:'Inter',color:muted)),
    navigationBarTheme:NavigationBarThemeData(backgroundColor:card,
      indicatorColor:scheme.primaryContainer,
      labelTextStyle:WidgetStateProperty.resolveWith((states)=>TextStyle(
        fontFamily:'Inter',fontSize:12,
        fontWeight:states.contains(WidgetState.selected)?FontWeight.w600:FontWeight.w400,
        color:states.contains(WidgetState.selected)?fg:muted))),
    chipTheme:base.chipTheme.copyWith(
      backgroundColor:raised,side:const BorderSide(color:line),
      labelStyle:const TextStyle(fontFamily:'Inter',fontSize:12,color:fg)),
  );
}

/// Shared with the login and every authenticated page.
class PingrBrand extends StatelessWidget {
  final double size;
  const PingrBrand({super.key,this.size=44});
  @override
  Widget build(BuildContext context)=>Row(mainAxisSize:MainAxisSize.min,children:[
    ClipRRect(borderRadius:BorderRadius.circular(size*.28),
      child:Image.asset('assets/brand/pingr.png',width:size,height:size,fit:BoxFit.cover)),
    const SizedBox(width:12),
    Flexible(child:Text('Pingr Admin',overflow:TextOverflow.ellipsis,
      style:Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight:FontWeight.w700))),
  ]);
}
