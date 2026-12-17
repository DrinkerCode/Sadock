import "package:device_info_plus/device_info_plus.dart";
import "package:flutter/foundation.dart";

/// 轻量设备档案，用来决定系统通知、胶囊和悬浮云等形态的呈现方式。
class DeviceProfile {
  const DeviceProfile({
    this.manufacturer = "unknown",
    this.model = "unknown",
    this.isPhysicalDevice = false,
    this.isOnePlusFamily = false,
  });

  final String manufacturer;
  final String model;
  final bool isPhysicalDevice;
  final bool isOnePlusFamily;

  static const DeviceProfile fallback = DeviceProfile();

  static Future<DeviceProfile> load() async {
    try {
      if (kIsWeb) {
        return fallback;
      }
      final plugin = DeviceInfoPlugin();
      if (defaultTargetPlatform == TargetPlatform.android) {
        final info = await plugin.androidInfo;
        final family = _looksLikeOnePlus(
          info.manufacturer,
          info.model,
          info.brand,
        );
        return DeviceProfile(
          manufacturer: info.manufacturer,
          model: info.model,
          isPhysicalDevice: info.isPhysicalDevice,
          isOnePlusFamily: family,
        );
      }
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final info = await plugin.iosInfo;
        return DeviceProfile(
          manufacturer: "Apple",
          model: info.utsname.machine,
          isPhysicalDevice: info.isPhysicalDevice,
          isOnePlusFamily: false,
        );
      }
    } catch (_) {
      // 测试环境或桌面端没有设备通道时使用 fallback。
    }
    return fallback;
  }

  static bool _looksLikeOnePlus(
    String manufacturer,
    String model,
    String brand,
  ) {
    final combined = "$manufacturer $model $brand".toLowerCase();
    return combined.contains("oneplus") || combined.contains("oppo");
  }
}
