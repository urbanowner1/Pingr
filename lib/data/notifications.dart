import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:workmanager/workmanager.dart';
import 'cloud_store.dart';
import 'default_cloud.dart';
import 'preference_cache.dart';
import 'saved_sessions.dart';

class PingrNotifications {
  final FlutterLocalNotificationsPlugin plugin =
      FlutterLocalNotificationsPlugin();
  Future<void> initialize({void Function(String)? onTap}) async {
    await plugin.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_pingr'),
        windows: WindowsInitializationSettings(
          appName: 'Ryadom',
          appUserModelId: 'com.teamurban.pingr',
          guid: '6029C9AB-C352-431D-8746-64F21822393A',
        ),
      ),
      onDidReceiveNotificationResponse: (r) {
        if (r.payload != null) onTap?.call(r.payload!);
      },
    );
    final launch = await plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp == true &&
        launch!.notificationResponse?.payload != null)
      onTap?.call(launch.notificationResponse!.payload!);
  }

  Future<bool> requestPermission() async =>
      !Platform.isAndroid ||
      (await plugin
              .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin
              >()
              ?.requestNotificationsPermission() ??
          false);
  Future<void> show(
    int actor,
    int chat,
    String title, {
    bool call = false,
  }) async {
    await plugin.show(
      (actor * 1000003 + chat) % 2147483647,
      title,
      call ? 'Входящий голосовой вызов' : 'Новое сообщение',
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'pingr_messages',
          'Сообщения Ryadom',
          channelDescription: 'Сообщения и звонки',
          importance: Importance.high,
          priority: Priority.high,
        ),
        windows: WindowsNotificationDetails(),
      ),
      payload: jsonEncode({'actor': actor, 'chat': chat}),
    );
  }

  Future<void> cancelChat(int actor, int chat) =>
      plugin.cancel((actor * 1000003 + chat) % 2147483647);
  Future<void> check(
    CloudStore store,
    int actor, {
    int? openedChat,
    bool foreground = false,
  }) async {
    final ledger = PreferenceCache(
      Directory(p.join(store.root.path, 'notification-ledger')),
    );
    final old = Map<String, dynamic>.from(
      (await ledger.read('$actor'))?['value'] as Map? ?? {},
    );
    final events = await store.events();
    for (final e in events) {
      final chat = e['chat_id'] as int, id = e['message_id'] as int;
      if (id > (old['$chat'] as int? ?? 0)) {
        if (!(foreground && openedChat == chat))
          await show(actor, chat, 'Ryadom');
        old['$chat'] = id;
      }
    }
    await ledger.edit('$actor', old);
  }
}

@pragma('vm:entry-point')
void pingrBackgroundDispatcher() {
  Workmanager().executeTask((task, input) async {
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();
    if (defaultCloud.url.isEmpty) return true;
    try {
      final root = await getApplicationSupportDirectory();
      final pulse = File(p.join(root.path, 'runtime-pulse'));
      if (await pulse.exists() &&
          DateTime.now().difference(await pulse.lastModified()).inSeconds < 30)
        return true;
      const vault = SystemCredentialVault();
      final sessions = SavedSessions(vault, defaultCloud.url);
      final account = await sessions.current();
      if (account == null) return true;
      final store = CloudStore(
        defaultCloud,
        Directory(p.join(root.path, 'cloud', Uri.parse(defaultCloud.url).host)),
        sessions: sessions,
      );
      final options = await PreferenceCache(
        Directory(p.join(store.root.path, 'chat-state')),
      ).read('${account.user.id}');
      final value = options?['value'] as Map? ?? {};
      if (value['option-notifications'] != true) return true;
      if (await store.restoreSession(actor: account.user.id) == null)
        return true;
      final notifications = PingrNotifications();
      await notifications.initialize();
      await notifications.check(store, account.user.id);
      store.suspend();
      return true;
    } catch (_) {
      return false;
    }
  });
}
