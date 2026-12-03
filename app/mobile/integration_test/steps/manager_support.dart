// 「主管工作台」步驟共用的 helper：對照表、後端讀取、畫面讀取，以及進清單、進查房畫面、
// 判定、送出這幾個會被好幾句步驟重複用到的動作。步驟本身在 manager_steps.dart。
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tms_staff_app/features/manager/inspection_item_row.dart';
import 'package:tms_staff_app/features/manager/manager_queue_row.dart';

import '../support/backend.dart';
import '../support/finders.dart';
import '../support/step_registry.dart';
import '../support/world.dart';

/// 首頁格子的名稱 → 後端 getManagerQueues 的鍵。
const queueKeyByTile = {'待查房': 'inspection', '待驗收': 'verify'};

/// 清單的名稱 → 後端 getManagerQueues 的鍵。
const queueKeyByListName = {'待查房清單': 'inspection', '待驗收清單': 'verify'};

/// 判定的說法 → 切換鈕 id 的結尾與 App 記的值。
const verdictByChinese = {
  '通過': (suffix: 'pass-button', pass: true),
  '不通過': (suffix: 'fail-button', pass: false),
};

const itemsChangedNotice = '查房項目剛更新，請重新判定';

const _inspectingRoomKey = 'manager.inspectingRoomNo';

/// 送出查房後等結果的時間。比一般等畫面久：後端要寫查房紀錄、改單、改房況、排推播。
const submitTimeout = Duration(seconds: 20);

/// 劇本裡的這個人必須是主管。
Staff managerNamed(World world, String name) {
  final who = world.staff(name);
  if (!World.isManager(who)) throw ArgumentError('「$name」不是主管（role=${who['role']}），這一句只給主管用');
  return who;
}

/// 「在已開著的畫面上操作」的句子：這位主管必須就是目前登入 App 的人。
Staff operatingManager(World world, String name) {
  final who = managerNamed(world, name);
  final loggedIn = world.requireLoggedIn();
  if (loggedIn['id'] != who['id']) {
    throw StateError('這一句要在「$name」已開著的畫面上操作，但目前登入 App 的是「${loggedIn['name']}」');
  }
  return who;
}

// ───────────────────────── 後端 ─────────────────────────

/// 後端現行啟用的查房項目，依排序。
Future<List<({String key, String label})>> activeInspectionItems() async => [
      for (final row in await queryRows(
        "SELECT item_key, label FROM sop_items WHERE tenant_id = ? AND applies_to = 'inspection' "
        'AND active = true ORDER BY sort_order',
        [await tenantId()],
      ))
        (key: '${row['item_key']}', label: '${row['label']}'),
    ];

Future<List<String>> activeInspectionLabels() async => [for (final item in await activeInspectionItems()) item.label];

/// 這張任務在後端的查房紀錄，新的在前：id 與 result。
Future<List<Map<String, dynamic>>> inspectionsOf(Object taskId) async => queryRows(
      'SELECT id, result FROM inspections WHERE tenant_id = ? AND task_id = ?::uuid ORDER BY created_at DESC',
      [await tenantId(), taskId],
    );

/// 某一筆查房紀錄裡判不通過的項目名稱，依項目排序。
Future<List<String>> failedLabelsOf(Object inspectionId) async => [
      for (final row in await queryRows(
        'SELECT s.label FROM inspections i '
        'JOIN LATERAL jsonb_array_elements(i.items) AS it ON true '
        "JOIN sop_items s ON s.tenant_id = i.tenant_id AND s.item_key = it->>'key' "
        "WHERE i.tenant_id = ? AND i.id = ?::uuid AND (it->>'pass')::boolean = false "
        'ORDER BY s.sort_order',
        [await tenantId(), inspectionId],
      ))
        '${row['label']}',
    ];

/// getManagerQueues 回應裡某一類清單的項目。
List<Json> queueItems(Json queues, String queueKey) => (queues[queueKey] as List? ?? const []).cast<Json>();

/// 清單項目在畫面上那一列用的鍵：待驗收是工務單號；待查房是房號，公共區域的單沒有房號，用內容。
String rowKeyOf(String queueKey, Json item) {
  if (queueKey == 'verify') return item['ticketNo'] as String;
  return whereOf(item);
}

/// 清單項目的地點：房號，公共區域的單顯示內容（地點說明）。
String whereOf(Json item) =>
    item['isPublicArea'] == true || item['roomNo'] == null ? item['title'] as String : item['roomNo'] as String;

List<String> queueKeysOf(Json queues, String queueKey) =>
    [for (final item in queueItems(queues, queueKey)) rowKeyOf(queueKey, item)];

/// 等到後端某一類清單裡有 [unit]，回傳那一筆。
Future<Json> queueItemOf(StepContext c, String queueKey, String unit) async {
  final viewer = c.world.requireLoggedIn();
  Json? found;
  var keys = <String>[];
  await eventuallyAsync(c.t, () async {
    final queues = await c.world.managerQueues(viewer);
    keys = queueKeysOf(queues, queueKey);
    found = queueItems(queues, queueKey).where((item) => rowKeyOf(queueKey, item) == unit).firstOrNull;
    return found != null;
  }, isTrue, reason: '後端 getManagerQueues.$queueKey 裡沒有「$unit」：$keys');
  return found!;
}

// ───────────────────────── 畫面 ─────────────────────────

/// 目前清單畫面上的列，由上到下。
List<ManagerQueueRowData> queueRowsOnScreen() =>
    [for (final e in find.byType(ManagerQueueRow).evaluate()) (e.widget as ManagerQueueRow).data];

List<String> queueRowKeysOnScreen() => [for (final row in queueRowsOnScreen()) row.key];

/// 目前查房畫面上的項目列，由上到下。
List<InspectionItemRow> inspectionRowsOnScreen() =>
    [for (final e in find.byType(InspectionItemRow).evaluate()) e.widget as InspectionItemRow];

/// 目前開著的是哪一類清單（看導覽列標題）；不在清單畫面就報錯。
Future<String> currentQueue(StepContext c) async {
  await waitOnScreen(c.t, 'manager.queue');
  for (final key in managerQueueTitles.keys) {
    if (c.world.onManagerQueue(key)) return key;
  }
  throw StateError('清單畫面的標題不是 ${managerQueueTitles.values.toList()} 其中之一');
}

/// 清單畫面已經是 [queueKey] 那一類，而且內容畫出來了（有列，或有空狀態說明）。
Future<void> waitQueueShown(StepContext c, String queueKey) async {
  await waitOnScreen(c.t, 'manager.queue');
  await eventually(c.t, () => c.world.onManagerQueue(queueKey), isTrue,
      reason: '清單的標題不是「${managerQueueTitles[queueKey]}」');
  await eventually(c.t, () => queueRowsOnScreen().isNotEmpty || exists('manager.queue.empty'), isTrue,
      reason: '「${managerQueueTitles[queueKey]}」清單沒有列也沒有空狀態說明');
}

/// 在已開著的主管首頁點某一格進清單。點之前把那一格的數字記成「操作前的張數」。
Future<void> tapHomeTile(StepContext c, Staff manager, String queueKey) async {
  if (!World.managerQueuesFor(manager).contains(queueKey)) {
    throw ArgumentError('「${manager['name']}」的主管首頁沒有「${managerQueueTitles[queueKey]}」格');
  }
  await waitOnScreen(c.t, 'manager.home');
  await c.world.waitManagerHomeLoaded(c.t, manager);
  c.world.rememberQueueCount(c.t, queueKey);
  await tapUntilVisible(c.t, 'manager.home.tile.$queueKey', 'manager.queue');
  await waitQueueShown(c, queueKey);
}

/// 以 [manager] 登入、回主管首頁等資料載完，再點那一格進清單。
Future<void> openQueue(StepContext c, Staff manager, String queueKey) async {
  await c.world.openHome(c.t, manager);
  await tapHomeTile(c, manager, queueKey);
}

/// 最近一次打開查房畫面的房號；還沒打開過就報錯。
String inspectingRoomNo(World world) =>
    world.bag[_inspectingRoomKey] as String? ??
    (throw StateError('這個劇本還沒打開任何查房畫面——是否漏了「已從待查房清單打開 …」？'));

/// 在已開著的待查房清單點 [roomNo] 那一列，等查房畫面把後端現行啟用的項目都載出來。
Future<void> tapQueueRowIntoInspection(StepContext c, String roomNo) async {
  await waitQueueShown(c, 'inspection');
  await tapUntilVisible(c.t, 'manager.queue.row.$roomNo', 'inspect');
  // 送出鈕在項目載完才畫出來（沒有項目時也會畫）。
  await waitFor(c.t, 'inspect.submit-button');
  for (final item in await activeInspectionItems()) {
    await waitFor(c.t, 'inspect.item.${item.key}');
  }
  c.world.bag[_inspectingRoomKey] = roomNo;
}

Future<void> openInspection(StepContext c, Staff manager, String roomNo) async {
  await openQueue(c, manager, 'inspection');
  await tapQueueRowIntoInspection(c, roomNo);
}

/// [managerName] 的查房畫面必須正開著（給「畫面開著時後端被別人改了」的 Given 用）。
void requireInspectionOpen(World world, String managerName) {
  operatingManager(world, managerName);
  inspectingRoomNo(world);
  if (!onScreen('inspect')) {
    throw StateError('「$managerName」的查房畫面還沒開著——劇本是否漏了「已從待查房清單打開 …」那一句？');
  }
}

/// 在已開著的查房畫面把名稱是 [label] 的項目判成 [verdictChinese]（通過／不通過），等那一列反映判定。
Future<void> judge(WidgetTester t, String label, String verdictChinese) async {
  final verdict = verdictByChinese[verdictChinese.trim()] ??
      (throw ArgumentError('認不得的判定「$verdictChinese」（合法值：${verdictByChinese.keys.toList()}）'));
  await waitOnScreen(t, 'inspect');
  final rows = inspectionRowsOnScreen().where((row) => row.label == label).toList();
  if (rows.length != 1) {
    throw StateError('查房畫面上名稱是「$label」的項目有 ${rows.length} 列，無法指認；'
        '畫面上的項目：${[for (final row in inspectionRowsOnScreen()) row.label]}');
  }
  final key = rows.single.itemKey;
  await scrollToAndTapId(t, 'inspect.item.$key.${verdict.suffix}');
  await eventually(
    t,
    () => inspectionRowsOnScreen().where((row) => row.itemKey == key).firstOrNull?.verdict,
    verdict.pass,
    reason: '點了「$label」的「$verdictChinese」，那一列沒有變成已判「$verdictChinese」',
  );
}

/// 點底部「送出查房結果」，等這次送出有了結果：結果畫面、「這張單已被處理」對話框、
/// 「查房項目剛更新」的提示，或離線被擋下的對話框。等不到不在這裡報錯，交給後面的 Then 說清楚。
Future<void> submitInspection(StepContext c) async {
  final t = c.t;
  await waitOnScreen(t, 'inspect');
  await c.world.markBeforeAction('送出查房');
  await scrollToAndTapId(t, 'inspect.submit-button');
  final notice = find.text(itemsChangedNotice);
  final deadline = DateTime.now().add(submitTimeout);
  while (DateTime.now().isBefore(deadline)) {
    await t.pump(const Duration(milliseconds: 100));
    if (exists('inspect.result') ||
        exists('manager.conflict-alert') ||
        blockingAlertIds.any(exists) ||
        notice.evaluate().isNotEmpty) {
      break;
    }
  }
  // 讓換頁動畫與對話框跑完。
  await t.pump(const Duration(milliseconds: 400));
}

/// 畫面上（含文字欄位以外的任何元素）不該出現含 [text] 的字。
void expectNoText(WidgetTester t, String text, String why) {
  if (textVisible(t, text)) {
    final hits = labelsOnScreen(t).where((label) => label.contains(text)).toList();
    fail('$why：畫面上有含「$text」的元素${hits.isEmpty ? '' : '（$hits）'}');
  }
}

void expectAbsent(String id, String why) {
  if (exists(id)) fail('$why：畫面上有 $id');
}

/// 畫面上所有可以輸入文字的欄位。
Finder get editableFields => find.byType(EditableText);
