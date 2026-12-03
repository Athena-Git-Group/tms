// 後端資料準備：經橋接服務（app/bdd-support/run-bridge.sh）呼叫 Java 的 BackendChannel，
// 跟 Appium 線、櫃檯 Web 測試線用同一份。這裡不直接連資料庫。
import 'dart:convert';
import 'dart:io';

const _bridgeUrl = String.fromEnvironment('SEED_BRIDGE_URL', defaultValue: 'http://127.0.0.1:9098');
// 橋接服務每一輪的 token，run-bdd.sh 產生後同時交給橋接服務與這裡；沒帶或不對，橋接服務回 401。
const _bridgeToken = String.fromEnvironment('SEED_BRIDGE_TOKEN');

Future<String> postJson(String url, Object body, {Map<String, String> headers = const {}}) async {
  final client = HttpClient();
  try {
    final request = await client.postUrl(Uri.parse(url));
    request.headers.contentType = ContentType.json;
    headers.forEach(request.headers.set);
    request.add(utf8.encode(jsonEncode(body)));
    final response = await request.close();
    final text = await utf8.decoder.bind(response).join();
    if (response.statusCode != 200) {
      throw StateError('POST $url -> HTTP ${response.statusCode}：$text');
    }
    return text;
  } finally {
    client.close();
  }
}

/// 以方法名呼叫 BackendChannel 的 public 方法。時間傳 ISO-8601 字串；
/// 回傳的物件（例如 CreatedStaff）是 Map，可以原樣再傳回去當參數。
Future<dynamic> backend(String method, [List<Object?> args = const []]) async {
  final text = await postJson(
    '$_bridgeUrl/call',
    {'method': method, 'args': args},
    headers: const {'X-Seed-Bridge-Token': _bridgeToken},
  );
  return text.isEmpty ? null : jsonDecode(text);
}

/// 直接查後端資料庫；`?` 依序帶入 [params]。Then 用它確認畫面與後端權威狀態一致。
Future<List<Map<String, dynamic>>> queryRows(String sql, [List<Object?> params = const []]) async {
  final rows = await backend('queryRows', [sql, params]) as List;
  return rows.cast<Map<String, dynamic>>();
}

/// 這次測試用的飯店編號。
Future<Object> tenantId() async => (await backend('ensureTenant')) as Object;

final Map<String, String> _terms = {};

/// 把劇本裡的中文用語換成後端的值，對照表用 BackendChannel 那一份，不在 Dart 另抄一套。
/// [table] 是 BackendChannel 的對照方法名：`dept`、`role`、`taskState`、`taskType`、`poolSource`、
/// `staffState`、`repairTicketState`、`resolutionType`、`hkState`、`reminderStage`。查不到會丟例外。
Future<String> term(String table, String chinese) async =>
    _terms['$table:$chinese'] ??= await backend(table, [chinese]) as String;

/// 帶時區位移的 ISO-8601 字串（例如 `2026-10-22T14:32:00+08:00`），傳給 BackendChannel 的時間參數
/// 與 App 的裝置時鐘都用這個格式。Dart 的 `toIso8601String()` 對本地時間不帶位移，所以自己組。
// 保留毫秒：只留到秒的話，「過了 N 分鐘」會少掉不到一秒，卡在整分鐘邊界時畫面的計時會少 1 分。
String isoWithOffset(DateTime moment) {
  final local = moment.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  final offset = local.timeZoneOffset;
  final sign = offset.isNegative ? '-' : '+';
  final minutes = offset.inMinutes.abs();
  return '${local.year.toString().padLeft(4, '0')}-${two(local.month)}-${two(local.day)}'
      'T${two(local.hour)}:${two(local.minute)}:${two(local.second)}.${local.millisecond.toString().padLeft(3, '0')}'
      '$sign${two(minutes ~/ 60)}:${two(minutes % 60)}';
}
