// 「任務執行」模組步驟共用的 helper：讀畫面文字、計時換算、後端查詢與完成畫面的元件。
// 只給 taskexecution_steps.dart 用；跨模組都會用到的才放 support/。
import 'package:flutter_test/flutter_test.dart';
import 'package:tms_staff_app/features/celebrate/celebrate_screen.dart';

import '../support/app_hooks.dart';
import '../support/backend.dart';
import '../support/finders.dart';
import '../support/step_registry.dart';
import '../support/world.dart';

/// 工務單號的寫法（同共用步驟）。
final ticketNoPattern = RegExp(r'^W-\d{4}$');

/// 認得出來的頁面根 id；用來確認「後端變了、畫面還沒跟著動」。
const screenRootIds = [
  'home.screen',
  'task.screen',
  'pool.screen',
  'ticket.screen',
  'celebrate.screen',
  'notification.screen',
  'me.screen',
];

/// 目前樹上（沒有被不透明的上一頁蓋掉）的頁面根。
List<String> visibleScreens() => [for (final id in screenRootIds) if (exists(id)) id];

/// 元素看得到的文字：有 semantics label 用 label，沒有就取底下 Text 的內容。元素要已經在樹上。
String textOf(WidgetTester t, String id) {
  final label = semanticsOf(t, id).label.trim();
  return label.isNotEmpty ? label : textsUnder(id).join().trim();
}

/// 同 [textOf]，元素不在樹上回 null（給 eventually 輪詢用）。
String? textNow(WidgetTester t, String id) => exists(id) ? textOf(t, id) : null;

/// 最近一次進入的任務頁房號；沒指名房號的任務頁、完成畫面步驟靠它對後端。
String currentRoom(StepContext c) =>
    c.world.currentTaskRoomNo ?? (throw StateError('還沒有打開任何任務頁——劇本是否漏了打開任務頁或完成任務的句子？'));

/// 計時主角的文字（「分:秒」或「時:分:秒」）換成秒。
int timerSeconds(String label) {
  final parts = label.trim().split(':');
  if (parts.length != 2 && parts.length != 3) {
    fail('計時主角的文字不是「分:秒」或「時:分:秒」：讀到「$label」');
  }
  var seconds = 0;
  for (final part in parts) {
    final value = int.tryParse(part.trim()) ?? fail('計時主角的文字裡有不是數字的一段：讀到「$label」');
    seconds = seconds * 60 + value;
  }
  return seconds;
}

/// 橋接服務回傳的時間欄位（ISO-8601 字串，或毫秒數）換成時刻。
DateTime instantOf(Object value) => switch (value) {
      final String text => DateTime.parse(text),
      final num millis => DateTime.fromMillisecondsSinceEpoch(millis.toInt()),
      _ => throw ArgumentError('看不懂的時間欄位：$value（${value.runtimeType}）'),
    };

/// 後端這一筆在 [now] 的已做秒數：契約公式 `worked_sec + (現在 − segment_started_at)`，
/// 正在跑的這一段只算一次；沒有正在跑的段落就是 `worked_sec`。
int backendWorkedSeconds(Map<String, dynamic> row, DateTime now) {
  var seconds = (row['worked_sec'] as num).toInt();
  final segmentStartedAt = row['segment_started_at'];
  if (segmentStartedAt != null) {
    seconds += now.difference(instantOf(segmentStartedAt as Object)).inSeconds;
  }
  return seconds;
}

/// 手機現在的時間（有撥過用撥的），後端時鐘與它一致。
DateTime deviceNow() => AppHooks.deviceNow();

/// 後端 `SELECT count(*) AS n …` 的結果。
Future<int> countRows(String sql, List<Object?> params) async => ((await queryRows(sql, params)).single['n'] as num).toInt();

/// 這張任務在後端有幾筆某種事件。
Future<int> taskEventCount(Object taskId, String type) async => countRows(
      'SELECT count(*) AS n FROM task_events WHERE tenant_id = ? AND task_id = ?::uuid AND type = ?',
      [await tenantId(), taskId, type],
    );

/// 後端現在共有幾張工務單。
Future<int> repairTicketCount() async =>
    countRows('SELECT count(*) AS n FROM repair_tickets WHERE tenant_id = ?', [await tenantId()]);

/// 後端這張任務的某一項 SOP 是不是已記成跳過。
Future<bool> sopItemSkipped(Object taskId, Object sopItemId) async {
  final rows = await queryRows(
    'SELECT c.skipped FROM task_sop_checks c '
    'JOIN sop_items s ON s.tenant_id = c.tenant_id AND s.item_key = c.item_key '
    'WHERE c.tenant_id = ? AND c.task_id = ?::uuid AND s.id = ?::uuid',
    [await tenantId(), taskId, sopItemId],
  );
  return rows.isNotEmpty && rows.first['skipped'] == true;
}

/// 今天的日期（yyyy-MM-dd），查 `work_date` 用。
String todayDate() {
  final now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${now.year.toString().padLeft(4, '0')}-${two(now.month)}-${two(now.day)}';
}

/// 這位員工名下某幾種狀態的任務房號，依 [orderBy] 排序。[todayOnly] 只算今天（或沒有工作日）的單。
Future<List<String>> roomNosOf(Staff who, List<String> states, String orderBy, {bool todayOnly = false}) async {
  final marks = List.filled(states.length, '?').join(', ');
  final rows = await queryRows(
    'SELECT r.room_no AS room_no, t.state AS state FROM tasks t '
    'JOIN rooms r ON r.id = t.room_id AND r.tenant_id = t.tenant_id '
    'WHERE t.tenant_id = ? AND t.assignee_id = ?::uuid AND t.state IN ($marks) '
    '${todayOnly ? 'AND (t.work_date IS NULL OR t.work_date = ?::date) ' : ''}'
    'ORDER BY $orderBy',
    [await tenantId(), who['id'], ...states, if (todayOnly) todayDate()],
  );
  return [for (final row in rows) row['room_no'] as String];
}

/// 完成畫面的說明該是哪一句：由這次完成的任務類別與免查房決定。
String sublineOf(Map<String, dynamic> row) {
  if (row['type'] != 'cleaning') return '住客會收到完成通知';
  final waived = row['inspection_waived'] == true || row['inspection'] == 'waived';
  return waived ? '免查房，直接完成' : '已通知主管查房';
}

/// 畫面上的完成畫面元件；App 把這次 `tasksComplete` 回應的 nextStep、cleaningDoneToday、
/// celebrationEnabled 原樣交給它，所以從這裡讀得到回應的內容。
CelebrateScreen celebrateWidget(WidgetTester t) => t.widget<CelebrateScreen>(find.byType(CelebrateScreen).first);

/// 等完成畫面出現在最上層。
Future<void> waitForCelebrate(WidgetTester t) async {
  await waitFor(t, 'celebrate.screen');
  await waitOnScreen(t, 'celebrate.title');
}

/// [id] 底下那顆 CupertinoButton 的樣子：[canPress] 按下去有沒有反應、[filled] 是不是實心底色。
/// 以型別名稱找元件、不 import cupertino：`package:flutter/cupertino.dart` 在這版 Flutter 已標成過時。
({bool canPress, bool filled}) buttonUnder(WidgetTester t, String id) {
  final buttons = find
      .descendant(of: byId(id), matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'CupertinoButton'))
      .evaluate();
  if (buttons.isEmpty) fail('$id 底下找不到按鈕元件');
  final dynamic button = buttons.first.widget;
  return (canPress: button.onPressed != null, filled: button.color != null);
}

/// 按下按鈕之後，等這次操作有結果：[landed] 成立，或畫面跳出被擋下的對話框。
/// 回傳是不是被對話框擋下。等不到不在這裡報錯，交給後面的檢查說清楚哪裡不對。
Future<bool> waitForOutcome(WidgetTester t, Future<bool> Function() landed) async {
  final deadline = DateTime.now().add(screenTimeout);
  var blocked = false;
  while (DateTime.now().isBefore(deadline)) {
    await t.pump(const Duration(milliseconds: 100));
    if (blockingAlertIds.any(exists)) {
      blocked = true;
      break;
    }
    if (await landed()) break;
  }
  // 讓畫面跟上剛拿到的回應。
  await t.pump(const Duration(milliseconds: 200));
  return blocked;
}
