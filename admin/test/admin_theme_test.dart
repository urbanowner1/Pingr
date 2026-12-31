import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr_admin/admin_theme.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Pingr palette and the local Inter family cover every text role',() async{
    final theme=pingrAdminTheme();
    expect(theme.colorScheme.primary,const Color(0xFF1A73E8));
    expect(theme.scaffoldBackgroundColor,const Color(0xFF0D141D));
    for(final style in [
      theme.textTheme.headlineLarge,theme.textTheme.titleLarge,
      theme.textTheme.titleMedium,theme.textTheme.bodyLarge,
      theme.textTheme.bodyMedium,theme.textTheme.labelLarge,
      theme.appBarTheme.titleTextStyle,theme.inputDecorationTheme.labelStyle,
    ]) {
      expect(style?.fontFamily,'Inter');
    }
    final font=await rootBundle.load('assets/fonts/Inter.ttf');
    expect(font.lengthInBytes,greaterThan(100000));
    expect(font.getUint32(0),0x00010000);
    final license=await rootBundle.loadString('assets/fonts/OFL.txt');
    expect(license,contains('SIL OPEN FONT LICENSE'));
    expect((await rootBundle.load('assets/brand/pingr.png')).lengthInBytes,greaterThan(1024));
  });
}
