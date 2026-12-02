// App 內的測試開關。Appium 線經測試後門的 HTTP 去切；主線跟 App 在同一個行程，
// 直接呼叫後門背後的同一段程式。重置（World.reset）時由後門的 /reset 全部歸位。
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tms_staff_app/core/api_client.dart';
import 'package:tms_staff_app/core/connection_status.dart';
import 'package:tms_staff_app/core/test_backdoor.dart';
import 'package:tms_staff_app/core/test_backdoor.dart' as app_clock show deviceNow;

abstract final class AppHooks {
  /// 撥手機時間；傳帶時區的 ISO-8601 字串，null 是還原成真的時間。
  static void setDeviceClock(String? isoTime) => TestHooks.instance.injectedClockIso = isoTime;

  /// 目前注入的手機時間；沒有注入是 null。
  static String? get deviceClockIso => TestHooks.instance.injectedClockIso;

  /// 手機現在的時間：有注入用注入的，沒有就是真的時間（App 畫面用的是同一個來源）。
  static DateTime deviceNow() => app_clock.deviceNow();

  /// 切 App 內的離線開關（不是真的斷網，與 Appium 線相同）。
  static void setOffline(bool offline) => ConnectionStatus.instance.setOffline(offline);

  /// 即時連線不穩但裝置仍在線。
  static void setFlakyConnection(bool flaky) => ConnectionStatus.instance.setUnstable(flaky);

  /// 強制第 [photoIndex] 張照片上傳失敗；null 是不強制。
  static void failUploadAt(int? photoIndex) => TestHooks.instance.uploadFailAtIndex = photoIndex;

  /// 接下來 [count] 次寫入送到後端後，把回應丟掉（模擬回應遺失）；[pathPrefix] 限定路徑。
  static void dropWriteResponses(int count, {String pathPrefix = ''}) {
    ApiClient.dropWriteResponseCount = count;
    ApiClient.dropWriteResponsePathPrefix = pathPrefix;
  }

  /// 在離線佇列塞 [count] 筆不會真的送出的待同步紀錄。
  static void enqueuePlaceholders(int count) {
    for (var i = 0; i < count; i++) {
      OfflineQueue.instance.enqueue(PendingOperation(
        kind: 'test-placeholder',
        idempotencyKey: ApiClient.newIdempotencyKey(),
        send: (_) async {},
      ));
    }
  }

  static int get pendingSyncCount => ConnectionStatus.instance.pendingSyncCount.value;

  static bool get isOffline => ConnectionStatus.instance.isOffline;

  /// 這支手機記住的帳號；[loginId] 為 null 是共用手機、沒有記住任何帳號。
  static void rememberAccount(String? loginId, {String? name}) {
    TestHooks.instance.rememberedAccount.value =
        loginId == null ? null : RememberedAccount(loginId: loginId, name: name ?? loginId);
  }

  static Future<String?> readPreference(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return prefs.getString(key);
  }

  static Future<void> writePreference(String key, String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, value);
  }

  static Future<void> deletePreference(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(key);
  }

  /// 模擬手機回報「使用者點開了一則推播」：從 iOS 原生層用的同一條 MethodChannel 送進來。
  /// 驗得到 Dart 這側的收件、去重與導頁；系統通知橫幅與 AppDelegate 由 @appium 劇本驗。
  static Future<void> openPush(WidgetTester t, Map<String, Object?> payload) async {
    final message = const StandardMethodCodec().encodeMethodCall(MethodCall('onPushOpened', payload));
    await t.binding.defaultBinaryMessenger.handlePlatformMessage('com.athena.tms/push', message, (_) {});
    await t.pump();
  }
}
