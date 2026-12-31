import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'admin_app.dart';
import 'admin_theme.dart';
import 'supabase_admin_api.dart';
import 'tab_session.dart';
import 'tab_storage_stub.dart' if (dart.library.html) 'tab_storage_web.dart';

/// PKCE is unused for password/TOTP auth; never persist its scratch data.
class DiscardAuthStorage extends GotrueAsyncStorage {
  @override
  Future<String?> getItem({required String key}) async=>null;
  @override
  Future<void> setItem({required String key,required String value}) async {}
  @override
  Future<void> removeItem({required String key}) async {}
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Never emit passwords, long-lived tokens, TOTP secrets or RPC payloads.
  Logger.root.level=Level.OFF;
  const url=String.fromEnvironment('PINGR_SUPABASE_URL');
  const key=String.fromEnvironment('PINGR_SUPABASE_PUBLIC_KEY');
  if(!RegExp(r'^https://[a-z0-9-]+\.supabase\.co/?$').hasMatch(url) ||
      !RegExp(r'^sb_publishable_[A-Za-z0-9_-]+$').hasMatch(key) ||
      key=='sb_publishable_example') {
    runApp(MaterialApp(theme:pingrAdminTheme(),home:const Scaffold(body:Center(
      child:Text('Панель не настроена. Обратитесь к владельцу Pingr.'),
    ))));
    return;
  }
  try {
    await Supabase.initialize(
      url:url,
      anonKey:key,
      debug:false,
      authOptions:FlutterAuthClientOptions(
        localStorage:const EmptyLocalStorage(),
        pkceAsyncStorage:DiscardAuthStorage(),
        detectSessionInUri:false,
        // The pinned SDK uses same-origin auth broadcasts. Start refresh only
        // for this tab's explicitly authorized session, never on a broadcast.
        autoRefreshToken:false,
      ),
    );
    runApp(AdminApp(api:SupabaseAdminApi(Supabase.instance.client,
      tabSession:TabSessionState(BrowserTabStorage()))));
  } catch (_) {
    runApp(MaterialApp(theme:pingrAdminTheme(),home:const Scaffold(body:Center(
      child:Text('Не удалось запустить Pingr Admin. Обновите страницу.'),
    ))));
  }
}
