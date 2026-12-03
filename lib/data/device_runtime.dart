import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';
import 'package:workmanager/workmanager.dart';
import 'app_lock.dart';
import 'calls.dart';
import 'cloud_store.dart';
import 'media_cache.dart';
import 'notifications.dart';
import 'saved_sessions.dart';
import 'session.dart';

final _services = Expando<AppServices>();
AppServices? servicesOf(Session session) => _services[session];

class AppServices extends ChangeNotifier with WindowListener, TrayListener {
  final Session session;
  late final AppLock lock;
  late final CallController calls;
  final notifications = PingrNotifications();
  final connectivity = Connectivity();
  List<ConnectivityResult> connection = [];
  StreamSubscription<List<ConnectivityResult>>? _network;
  Timer? _timer;
  String nativeWarning = '';
  bool _polling = false, _disposed = false, _trayReady = false;
  DateTime _lastTrim = DateTime(1970);
  int? _actor;
  String? _payload;
  int? _notifiedCall;
  AppServices(this.session) {
    _services[session] = this;
    lock = AppLock(session.credentialVault ?? const SystemCredentialVault());
    calls = CallController(session);
  }
  bool get autoMedia {
    if (connection.contains(ConnectivityResult.mobile))
      return session.option('autoCellular', false);
    if (connection.contains(ConnectivityResult.wifi) ||
        connection.contains(ConnectivityResult.ethernet))
      return session.option('autoWifi', true);
    return false;
  }

  Future<void> init() async {
    await lock.load();
    try {
      connection = await connectivity.checkConnectivity();
      _network = connectivity.onConnectivityChanged.listen((v) {
        connection = v;
        if (!_disposed) notifyListeners();
      });
    } catch (e) {
      nativeWarning = 'Сеть: $e';
    }
    try {
      await notifications.initialize(
        onTap: (payload) {
          _payload = payload;
          unawaited(openPending());
        },
      );
    } catch (e) {
      nativeWarning = 'Уведомления: $e';
    }
    if (Platform.isAndroid) {
      try {
        await Workmanager().initialize(pingrBackgroundDispatcher);
      } catch (e) {
        nativeWarning = 'Фоновые проверки: $e';
      }
    }
    if (Platform.isWindows) {
      windowManager.addListener(this);
      trayManager.addListener(this);
      try {
        await _initTray();
      } catch (e) {
        nativeWarning = 'Значок в трее: $e';
      }
    }
    session.addListener(_changed);
    calls.addListener(_callChanged);
    await calls.init();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => tick());
  }

  Future<void> _initTray() async {
    final file = File(p.join(session.localStore.root.path, 'tray.ico'));
    await file.parent.create(recursive: true);
    await file.writeAsBytes(
      (await rootBundle.load(
        'windows/runner/resources/app_icon.ico',
      )).buffer.asUint8List(),
    );
    await trayManager.setIcon(file.path);
    await trayManager.setToolTip('Ryadom');
    await trayManager.setContextMenu(
      Menu(
        items: [
          MenuItem(key: 'open', label: 'Открыть Ryadom'),
          MenuItem(key: 'lock', label: 'Заблокировать'),
          MenuItem.separator(),
          MenuItem(key: 'quit', label: 'Выйти из Ryadom'),
        ],
      ),
    );
    _trayReady = true;
    await windowManager.setPreventClose(true);
  }

  Future<void> activateCurrent() async {
    _changed();
  }

  void _changed() {
    if (_actor != session.active?.id) {
      if (calls.active) unawaited(calls.end());
      _actor = session.active?.id;
      if (_actor != null) unawaited(_configureNotifications());
    }
  }

  Future<void> refreshNotifications() => _configureNotifications();
  Future<void> _configureNotifications() async {
    try {
      if (!session.option('notificationsAsked', false)) {
        final enabled = await notifications.requestPermission();
        await session.setOption('notifications', enabled);
        await session.setOption('notificationsAsked', true);
      }
      if (Platform.isAndroid && session.option('notifications', false)) {
        await Workmanager().registerPeriodicTask(
          'pingr-notifications',
          'pingr-notifications',
          frequency: const Duration(minutes: 15),
          constraints: Constraints(networkType: NetworkType.connected),
          existingWorkPolicy: ExistingWorkPolicy.keep,
        );
      }
      if (Platform.isAndroid && !session.option('notifications', false))
        await Workmanager().cancelByUniqueName('pingr-notifications');
      await openPending();
    } catch (_) {}
  }

  Future<void> openPending() async {
    if (_payload == null || session.active == null) return;
    try {
      final data = jsonDecode(_payload!) as Map;
      final actor = data['actor'], chat = data['chat'];
      if (actor is! int || chat is! int || actor < 1 || chat < 1) {
        _payload = null;
        return;
      }
      if (actor != session.active!.id) {
        final user = session.unlocked[actor];
        if (user == null) return;
        await session.activate(user);
      }
      _payload = null;
      session.requestedChat.value = chat;
      if (Platform.isWindows) {
        await windowManager.show();
        await windowManager.focus();
      }
    } catch (_) {
      _payload = null;
    }
  }

  Future<void> tick() async {
    if (_polling || _disposed || session.active == null) return;
    _polling = true;
    try {
      await File(
        p.join(session.localStore.root.path, 'runtime-pulse'),
      ).writeAsString('active', flush: true);
      final store = session.store, actor = session.active!.id;
      if (store is CloudStore && session.option('notifications', false))
        await notifications.check(
          store,
          actor,
          openedChat: session.openedChat,
          foreground: session.foreground && !lock.locked,
        );
      if (DateTime.now().difference(_lastTrim).inMinutes >= 5) {
        await MediaCache(
          store,
          actor,
        ).clear(limitBytes: session.option('cacheMb', 256) * 1024 * 1024);
        _lastTrim = DateTime.now();
      }
    } catch (_) {
    } finally {
      _polling = false;
    }
  }

  void _callChanged() {
    final id = calls.id;
    if (session.option('notifications', false) &&
        calls.ringing &&
        id != null &&
        id != _notifiedCall) {
      _notifiedCall = id;
      unawaited(
        notifications
            .show(session.active!.id, calls.chat!, 'Ryadom', call: true)
            .catchError((Object _) {}),
      );
    }
    if (!_disposed) notifyListeners();
  }

  void background() {
    lock.lock();
  }

  @override
  void onWindowClose() async {
    if (_trayReady && session.option('closeToTray', true)) {
      lock.lock();
      session.foreground = false;
      await windowManager.hide();
    } else {
      await shutdown();
    }
  }

  @override
  void onWindowFocus() {
    session.foreground = true;
    unawaited(session.pulse());
  }

  @override
  void onWindowBlur() {
    session.foreground = false;
  }

  @override
  void onTrayIconMouseDown() {
    unawaited(windowManager.show());
    unawaited(windowManager.focus());
  }

  @override
  void onTrayMenuItemClick(MenuItem item) {
    if (item.key == 'quit') {
      unawaited(shutdown());
    } else if (item.key == 'lock') {
      lock.lock();
    } else {
      onTrayIconMouseDown();
    }
  }

  Future<void> shutdown() async {
    await calls.end();
    await trayManager.destroy();
    await windowManager.setPreventClose(false);
    await windowManager.close();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _network?.cancel();
    session.removeListener(_changed);
    calls.removeListener(_callChanged);
    calls.dispose();
    lock.dispose();
    if (Platform.isWindows) {
      windowManager.removeListener(this);
      trayManager.removeListener(this);
    }
    super.dispose();
  }
}
