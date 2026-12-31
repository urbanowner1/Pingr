import 'tab_session.dart';

/// No browser storage in non-web test or unsupported execution contexts.
class BrowserTabStorage implements TabStorage {
  @override String? read()=>null;
  @override void write(String value) {}
  @override void clear() {}
}
