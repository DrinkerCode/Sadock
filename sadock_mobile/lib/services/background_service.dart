import "dart:ui";

import "package:flutter/foundation.dart";
import "package:flutter_background_service/flutter_background_service.dart";
import "package:flutter_local_notifications/flutter_local_notifications.dart";

bool get _supportsBackgroundService =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

@pragma("vm:entry-point")
Future<void> sadockBackgroundCallback(ServiceInstance service) async {
  DartPluginRegistrant.ensureInitialized();
  if (service is AndroidServiceInstance) {
    await service.setAsForegroundService();
  }
  service.on("stopService").listen((event) {
    service.stopSelf();
  });
}

Future<void> configureSadockBackgroundService() async {
  final notifications = FlutterLocalNotificationsPlugin();
  try {
    await notifications.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings("@mipmap/ic_launcher"),
      ),
    );
    await notifications
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(
          const AndroidNotificationChannel(
            "sadock_status",
            "Sadock 灵动岛",
            description: "萨多克状态与系统胶囊",
            importance: Importance.low,
          ),
        );
  } catch (_) {
    // The in-app island still works without a pre-created channel.
  }

  if (!_supportsBackgroundService) {
    return;
  }

  await FlutterBackgroundService().configure(
    androidConfiguration: AndroidConfiguration(
      onStart: sadockBackgroundCallback,
      autoStart: false,
      autoStartOnBoot: false,
      isForegroundMode: true,
      initialNotificationTitle: "Sadock",
      initialNotificationContent: "本地管家待命",
      notificationChannelId: "sadock_status",
      foregroundServiceNotificationId: 1303,
      foregroundServiceTypes: [AndroidForegroundType.microphone],
    ),
    iosConfiguration: IosConfiguration(autoStart: false),
  );
}

Future<bool> startSadockBackgroundService() async {
  if (!_supportsBackgroundService) {
    return false;
  }
  try {
    return await FlutterBackgroundService().startService();
  } catch (_) {
    return false;
  }
}

Future<bool> isSadockBackgroundServiceRunning() async {
  if (!_supportsBackgroundService) {
    return false;
  }
  try {
    return await FlutterBackgroundService().isRunning();
  } catch (_) {
    return false;
  }
}
