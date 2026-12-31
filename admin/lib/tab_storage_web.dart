// The app is JS Flutter Web; use the browser's tab-scoped storage only.
// ignore_for_file: deprecated_member_use
import 'dart:html' as html;
import 'tab_session.dart';

class BrowserTabStorage implements TabStorage {
  static const _key='pingr.admin.session.v1';
  @override String? read()=>html.window.sessionStorage[_key];
  @override void write(String value)=>html.window.sessionStorage[_key]=value;
  @override void clear()=>html.window.sessionStorage.remove(_key);
}
