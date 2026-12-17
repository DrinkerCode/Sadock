import "package:flutter/foundation.dart";
import "package:flutter_local_notifications/flutter_local_notifications.dart";

typedef SadockIslandAction = void Function(String action);

/// System-level island / capsule bridge.
///
/// This deliberately uses Android notifications instead of a custom floating
/// window. The same notification feeds the system pill, OPPO floating cloud,
/// and other launcher-level capsules, while staying inside the platform rules.
class SystemIslandService {
  SystemIslandService({this.onAction});

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  final SadockIslandAction? onAction;

  static const int _statusId = 1301;
  static const int _alertId = 1302;

  bool _ready = false;

  bool get ready => _ready;

  Future<void> initialize() async {
    if (kIsWeb) {
      return;
    }
    final platform = defaultTargetPlatform;
    if (platform != TargetPlatform.android &&
        platform != TargetPlatform.iOS &&
        platform != TargetPlatform.macOS) {
      return;
    }
    try {
      const settings = InitializationSettings(
        android: AndroidInitializationSettings("@mipmap/ic_launcher"),
        iOS: DarwinInitializationSettings(),
      );
      await _plugin.initialize(
        settings: settings,
        onDidReceiveNotificationResponse: _handleResponse,
      );
      if (platform == TargetPlatform.android) {
        final android = _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();
        await android?.requestNotificationsPermission();
      }
      _ready = true;
      await updateStatus("SADOCK 在线", "本地引擎待命");
    } catch (_) {
      _ready = false;
    }
  }

  Future<void> updateStatus(String title, String detail) async {
    if (!_ready) {
      return;
    }
    try {
      await _plugin.show(
        id: _statusId,
        title: title,
        body: detail,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            "sadock_status",
            "Sadock 灵动岛",
            channelDescription: "萨多克状态与系统胶囊",
            importance: Importance.low,
            priority: Priority.low,
            category: AndroidNotificationCategory.status,
            visibility: NotificationVisibility.public,
            ongoing: true,
            autoCancel: false,
            onlyAlertOnce: true,
            showWhen: false,
            actions: [
              AndroidNotificationAction("toggle", "对话"),
              AndroidNotificationAction("settings", "设置"),
              AndroidNotificationAction("open", "打开"),
            ],
          ),
          iOS: DarwinNotificationDetails(
            presentAlert: false,
            presentBanner: false,
            presentSound: false,
          ),
        ),
      );
    } catch (_) {
      // Notification permission may not be granted yet; voice UI still works.
    }
  }

  Future<void> showAlert(String title, String body) async {
    if (!_ready) {
      return;
    }
    try {
      await _plugin.show(
        id: _alertId,
        title: title,
        body: body,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            "sadock_alert",
            "Sadock 提醒",
            channelDescription: "萨多克主动提醒与日程提醒",
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.reminder,
            visibility: NotificationVisibility.public,
            ongoing: false,
            autoCancel: true,
            onlyAlertOnce: false,
            playSound: true,
            enableVibration: true,
          ),
          iOS: DarwinNotificationDetails(
            presentAlert: true,
            presentBanner: true,
            presentSound: true,
          ),
        ),
      );
    } catch (_) {
      // Alerts are best-effort; in-app notices still surface the message.
    }
  }

  Future<void> cancel() async {
    if (!_ready) {
      return;
    }
    try {
      await _plugin.cancel(id: _statusId);
      await _plugin.cancel(id: _alertId);
    } catch (_) {
      // Ignore cleanup failures.
    }
  }

  void _handleResponse(NotificationResponse response) {
    final action = response.actionId;
    if (action == null || action.isEmpty) {
      onAction?.call("open");
      return;
    }
    onAction?.call(action);
  }
}
