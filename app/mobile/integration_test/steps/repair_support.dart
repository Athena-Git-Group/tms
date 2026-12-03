// 「工務單」步驟共用的 helper：對照表、後端讀取、報修面板與拍照、工務單詳情的開啟與讀取。
// 步驟本身在 repair_given_steps.dart、repair_when_steps.dart、repair_then_steps.dart。
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tms_staff_app/core/widgets/tms_category_tile.dart';
import 'package:tms_staff_app/core/widgets/tms_pill_button.dart';

import '../support/backend.dart';
import '../support/finders.dart';
import '../support/step_registry.dart';
import '../support/world.dart';

/// 工務待認領單卡房號方塊上的類別短字 → 後端的類別代碼。
const categoryKeyByShortLabel = {
  '冷氣': 'air_conditioning',
  '水電': 'plumbing_electrical',
  '設備': 'furniture_equipment',
  '門鎖': 'door_lock',
  '其他': 'other',
};

/// 完修回報的處理結果 → 後端的 resolutionType（也是結果選項 id 的結尾）。
const resolutionKeyByLabel = {
  '已修好': 'fixed',
  '暫時處理': 'temporary',
  '無法修復': 'cannot_fix',
  '不需處理': 'no_action_needed',
};

/// 工務待認領的來源分流磚 → 分流磚 id 的中段。
const poolCategoryKeyByLabel = {
  '全部': 'all',
  '急件': 'urgent',
  '房務報修': 'staff',
  '櫃檯': 'desk',
};

/// 分流磚對應到 GET /pool 的查詢參數（同 App 送出的參數）。
const poolQueryByCategoryKey = {
  'all': '',
  'urgent': '&urgent=true',
  'staff': '&source=staff_report',
  'desk': '&source=desk_forward',
};

/// 分流磚對應到 GET /pool 回應 counts 的鍵；「全部」沒有獨立的計數。
const poolCountKeyByCategoryKey = {
  'urgent': 'urgent',
  'staff': 'staffReport',
  'desk': 'deskForward',
};

/// 開工單面板「誰來處理」的選項 → 切換鈕的 id。
const whoSegmentByLabel = {
  '我自己處理': 'repair.who.me.segment',
  '放進待認領': 'repair.who.pool.segment',
};

/// 報修面板（從任務頁進入）與開工單面板的照片格 id 前綴。
const repairPhotoPrefix = 'repair.photo.';

/// 完修回報面板的照片格 id 前綴。
const completionPhotoPrefix = 'completeSheet.photo.';

/// 送出之後等結果的時間。比一般等畫面久：要先上傳照片，後端再開單、改單、排推播。
const submitTimeout = Duration(seconds: 20);

/// 單張照片上傳完成的時限。
const uploadTimeout = Duration(seconds: 15);

const managerPassButton = 'managerTicket.pass-button';
const managerFailButton = 'managerTicket.fail-button';
const managerFailReasonField = 'managerTicket.fail-sheet.reason-field';
const managerFailSubmitButton = 'managerTicket.fail-sheet.submit-button';
const managerResultCard = 'managerTicket.result';
const managerResultBackButton = 'managerTicket.result.back-button';

const _repairRoomKey = 'repair.roomNo';
const _keysBeforeSheetKey = 'repair.unitKeysBeforeSheet';

/// 「在工務首頁點開工單」填了什麼，放在 World.bag 的這個鍵；「App 停在新建工務單的詳情」拿來對後端。
const createdTicketKey = 'repair.createdTicket';

/// 開工單面板上填的內容：地點（房號或「公共區域」）、類別代碼、照片張數、是不是放進待認領。
typedef CreatedTicketInput = ({String location, String category, int photoCount, bool toPool});

/// 「啟用」「禁用」換成布林。
bool enabledFromChinese(String text) => switch (text) {
      '啟用' => true,
      '禁用' => false,
      _ => throw ArgumentError('認不得的按鈕狀態「$text」（只支援 啟用｜禁用）'),
    };

/// 兩個 id（uuid 字串）是不是同一個；任一邊是 null 就不是。
bool sameId(Object? a, Object? b) => a != null && b != null && '$a'.toLowerCase() == '$b'.toLowerCase();

/// 後端查回來的時間欄位換成時刻（橋接服務回 ISO-8601 字串；保險起見也收毫秒數）。
DateTime momentOf(Object? value) {
  if (value is num) return DateTime.fromMillisecondsSinceEpoch(value.toInt(), isUtc: true);
  return DateTime.parse('$value');
}

// ───────────────────────── 後端 ─────────────────────────

/// 符合 [condition] 的工務單：repair_tickets 的全部欄位，加上任務的 state、source、urgent、
/// assignee_id 與 task_done_at。[condition] 接在 `rt.tenant_id = ? AND` 後面，`?` 依序帶入 [params]。
Future<List<Json>> ticketRows(String condition, [List<Object?> params = const []]) async => queryRows(
      'SELECT rt.*, t.state, t.source, t.urgent, t.assignee_id, t.done_at AS task_done_at '
      'FROM repair_tickets rt '
      'JOIN tasks t ON t.tenant_id = rt.tenant_id AND t.id = rt.task_id '
      'WHERE rt.tenant_id = ? AND $condition',
      [await tenantId(), ...params],
    );

/// 符合 [condition] 的那一張工務單；不是剛好一張就報錯。
Future<Json> singleTicketRow(String condition, String what, [List<Object?> params = const []]) async {
  final rows = await ticketRows(condition, params);
  if (rows.length != 1) fail('預期剛好一張（$what），後端查到 ${rows.length} 張');
  return rows.single;
}

/// 以單號查工務單（欄位同 [ticketRows]）。
Future<Json> ticketRowByNo(String ticketNo) =>
    singleTicketRow('rt.ticket_no = ?', '單號 $ticketNo 的工務單', [ticketNo]);

/// 畫面上開著的那張工務單：步驟開過詳情就用那一張的單號，否則是本劇本唯一的一張。
Future<Json> currentTicketRow(World world) {
  final ticketNo = openTicketNo(world);
  return ticketNo == null ? singleTicketRow('1 = 1', '本劇本唯一的工務單') : ticketRowByNo(ticketNo);
}

/// 後端 readRepairTicket（GET /repair-tickets/{taskId}）以目前登入者身分讀到的內容。
Future<Json> readTicket(World world, Json row) =>
    world.getJson('/repair-tickets/${row['task_id']}', world.requireLoggedIn());

/// 後端工務待認領（GET /pool?dept=engineering）以目前登入者身分讀到的整份回應；[query] 是分流的查詢參數。
Future<Json> engineeringPool(World world, {String query = ''}) =>
    world.getJson('/pool?dept=engineering$query', world.requireLoggedIn());

/// 後端工務待認領（不分流）裡 [ticketNo] 那一筆 PoolItem；不在池裡就報錯。
Future<Json> engineeringPoolItem(World world, String ticketNo) async {
  final row = await ticketRowByNo(ticketNo);
  final items = ((await engineeringPool(world))['items'] as List? ?? const []).cast<Json>();
  for (final item in items) {
    if (sameId(item['taskId'], row['task_id'])) return item;
  }
  fail('後端工務待認領查不到「$ticketNo」（taskId ${row['task_id']}）');
}

/// 後端現在沒有因為報修面板上的操作多出工務單。基準是打開報修面板那一刻記下的後端快照
/// （沒開過面板就用最近一次操作前的快照）；兩個都沒有時要求後端一張工務單都沒有。
/// 先等一下，讓可能還在路上的開單請求跑完再下結論。
Future<void> expectNoTicketReceived(StepContext c, String why) async {
  await c.t.pump(const Duration(seconds: 1));
  final now = await c.world.backendUnitStatesNow();
  final before = (c.world.bag[_keysBeforeSheetKey] as Set<String>?) ?? c.world.beforeAction?.unitStates.keys.toSet();
  if (before != null) {
    final added = now.keys.where((key) => !before.contains(key)).toList();
    expect(added, isEmpty, reason: '後端不該收到工務單（$why），但多出了：$added');
    return;
  }
  final tickets = now.keys.where((key) => key.startsWith('ticket:')).toList();
  expect(tickets, isEmpty, reason: '後端不該有工務單（$why），實際查到：$tickets');
  final repairTasks = await queryRows("SELECT id FROM tasks WHERE tenant_id = ? AND type = 'repair'", [await tenantId()]);
  expect(repairTasks, isEmpty, reason: '後端不該有修繕任務（$why），實際查到 ${repairTasks.length} 筆');
}

// ───────────────────────── 等結果 ─────────────────────────

/// 會在操作被擋下時跳出來的對話框：共用的三種，加上主管驗收衝突與工務認領撞單。
const outcomeAlertIds = [...blockingAlertIds, 'manager.conflict-alert', 'engPool.claim-conflict-alert'];

/// 按下按鈕之後，等這次操作有結果：[landed] 成立，或畫面跳出被擋下的對話框。
/// 等不到不在這裡報錯，交給後面的 Then 說清楚哪裡不對。
Future<void> waitForOutcome(WidgetTester t, FutureOr<bool> Function() landed,
    {Duration timeout = submitTimeout}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await t.pump(const Duration(milliseconds: 100));
    if (outcomeAlertIds.any(exists)) break;
    if (await landed()) break;
  }
  // 讓畫面跟上剛拿到的回應。
  await t.pump(const Duration(milliseconds: 200));
}

/// 等按鈕變成可以按（照片上傳完、房間清單載入完之後才會啟用）。
Future<void> waitEnabled(WidgetTester t, String id, {Duration timeout = uploadTimeout}) async {
  await waitFor(t, id);
  await eventually(t, () => enabledNow(t, id), isTrue, timeout: timeout, reason: '$id 一直沒有變成可以按');
}

/// 點一顆應該是禁用的按鈕：點了要沒有反應，所以不檢查有沒有點中。
Future<void> tapDisabled(WidgetTester t, String id) async {
  await t.tap(byId(id).first, warnIfMissed: false);
  await t.pump(const Duration(milliseconds: 500));
}

// ───────────────────────── 報修面板與拍照 ─────────────────────────

/// 最近一次進過報修面板的房號；急件判定的 Then 用它回頭查後端的訂房。
String repairRoomNo(World world) =>
    world.bag[_repairRoomKey] as String? ??
    (throw StateError('本劇本還沒有進過報修面板——是否漏了「在 X 的報修畫面…」這類句子？'));

/// 讓 [staffName] 停在 [roomNo] 的報修面板：已經開著就不動，否則從任務頁點報修進去。
Future<void> openRepairSheet(StepContext c, String staffName, String roomNo) async {
  c.world.bag[_repairRoomKey] = roomNo;
  if (exists('repair.sheet')) return;
  await c.world.ensureOnTaskDetail(c.t, c.world.staff(staffName), roomNo);
  // 記下開面板前後端有哪些單，之後「後端沒有收到這張工務單」拿它當基準。
  c.world.bag[_keysBeforeSheetKey] = (await c.world.backendUnitStatesNow()).keys.toSet();
  await tapUntilVisible(c.t, 'task.repair-button', 'repair.sheet');
}

/// 在報修面板點選類別，並等開單前檢查回來（急件判定卡出現）。檢查回來時面板會多出幾張卡、
/// 下面的元件跟著往下移，所以等它落定再做下一個動作。
Future<void> chooseRepairCategory(WidgetTester t, String categoryLabel) async {
  final key = lookup(categoryKeyByLabel, categoryLabel, '工務單類別');
  await scrollToAndTapId(t, 'repair.category.$key.chip');
  await eventually(t, () => exists('repair.urgent-judgement.card'), isTrue,
      reason: '選了類別「$categoryLabel」之後，開單前檢查一直沒有回來（急件判定卡沒有出現）');
  await t.pump(const Duration(milliseconds: 200));
}

/// 面板上現在有幾張照片縮圖。[prefix] 是 [repairPhotoPrefix] 或 [completionPhotoPrefix]。
int photoThumbnailCount(WidgetTester t, String prefix) =>
    idsMatching(t, RegExp('^${RegExp.escape(prefix)}(\\d+)\\.watermark-label\$')).length;

/// 拍一張照片：點加入照片、在選單選拍照（測試版回固定的測試照片），等縮圖出現。
/// 已經滿 3 張時報修面板不跳選單，直接把加入照片的按鈕收掉，這時什麼都不會加進去。
/// [uploadsOnAdd]：完修回報與開工單面板一拍完就上傳，等到上傳有結果才算拍完；
/// 從任務頁進的報修面板要到送出時才上傳。
Future<void> addPhoto(WidgetTester t, String prefix, {required bool uploadsOnAdd}) async {
  final addButton = '${prefix}add-button';
  const camera = 'photoMenu.camera-button';
  final before = photoThumbnailCount(t, prefix);
  await scrollToAndTapId(t, addButton);
  await eventually(t, () => onScreen(camera) || !exists(addButton), isTrue,
      reason: '點了 $addButton 之後沒有跳出拍照／從相簿選擇的選單');
  if (!onScreen(camera)) return;
  await tapId(t, camera);
  await eventually(t, () => photoThumbnailCount(t, prefix), before + 1,
      reason: '拍照之後照片縮圖沒有多一張（原本 $before 張）');
  if (uploadsOnAdd) {
    final statusId = '$prefix${before + 1}.upload-status';
    await eventually(t, () => labelNow(t, statusId), anyOf('已上傳', '上傳失敗'),
        timeout: uploadTimeout, reason: '第 ${before + 1} 張照片一直停在上傳中');
  }
}

/// 連拍 [count] 張。
Future<void> addPhotos(WidgetTester t, String prefix, int count, {required bool uploadsOnAdd}) async {
  for (var i = 0; i < count; i++) {
    await addPhoto(t, prefix, uploadsOnAdd: uploadsOnAdd);
  }
}

// ───────────────────────── 工務單詳情 ─────────────────────────

/// 步驟最近一次打開詳情的單號（[World.openTicketDetail] 記的）；還沒開過是 null。
String? openTicketNo(World world) => world.currentTicketNo;

/// 等工務單詳情載入完成：頁面在最上層，而且內容已經畫出來（房務版有進度時間軸，工務與主管版有步驟條）。
Future<void> waitTicketDetailLoaded(WidgetTester t) async {
  await waitOnScreen(t, 'ticket.screen');
  await eventually(t, () => exists('ticket.timeline') || exists('ticket.step-track'), isTrue,
      reason: '工務單詳情一直沒有載入完成');
}

/// 以 [who] 登入後從首頁、清單或通知打開 [ticketNo] 的詳情，等內容載入完成。
Future<void> openTicketDetailAs(StepContext c, Staff who, String ticketNo) async {
  await c.world.openTicketDetail(c.t, who, ticketNo);
  await waitTicketDetailLoaded(c.t);
}

/// 「在已開著的工務單詳情上操作」的句子：這個人必須就是目前登入的人，而且詳情開著。
Staff requireTicketDetailOpenAs(World world, String staffName) {
  final who = world.staff(staffName);
  if (!sameId(world.loggedIn?['id'], who['id']) || !exists('ticket.screen')) {
    throw StateError('「$staffName」的工務單詳情還沒開著——劇本是否漏了「已在 App 打開 … 的工務單詳情」那一句？');
  }
  return who;
}

/// 句子沒帶單號時，進這位工務名下唯一一張進行中（待開始或維修中）工務單的詳情；回傳單號。
/// 詳情已經開著同一張單就不重開。
Future<String> openInHandTicketDetail(StepContext c, String staffName) async {
  final who = c.world.staff(staffName);
  final rows = await ticketRows(
    "t.assignee_id = ?::uuid AND t.state IN ('accepted', 'doing') ORDER BY rt.created_at",
    [who['id']],
  );
  if (rows.length != 1) {
    throw StateError('「$staffName」名下的進行中工務單應恰有 1 張，實際 ${rows.length} 張——句子沒帶單號，無法判斷要進哪張單的詳情');
  }
  final ticketNo = rows.single['ticket_no'] as String;
  final alreadyOpen = sameId(c.world.loggedIn?['id'], who['id']) &&
      openTicketNo(c.world) == ticketNo &&
      onScreen('ticket.screen') &&
      !exists(managerResultCard);
  if (!alreadyOpen) await openTicketDetailAs(c, who, ticketNo);
  return ticketNo;
}

/// 打開完修回報面板、拍 [photoCount] 張照片、選處理結果，停在面板上不送出。回傳單號。
Future<String> fillCompletionSheet(StepContext c, String staffName, String resolutionLabel, int photoCount) async {
  final resolution = lookup(resolutionKeyByLabel, resolutionLabel, '完修處理結果');
  final ticketNo = await openInHandTicketDetail(c, staffName);
  await tapUntilVisible(c.t, 'ticket.complete-button', 'completeSheet.sheet');
  await waitFor(c.t, '${completionPhotoPrefix}add-button');
  await addPhotos(c.t, completionPhotoPrefix, photoCount, uploadsOnAdd: true);
  await scrollToAndTapId(c.t, 'completeSheet.result.$resolution');
  await c.t.pump(const Duration(milliseconds: 200));
  return ticketNo;
}

/// 主管在已開著的詳情點「不通過」，等不通過面板升起。
Future<void> openFailSheet(StepContext c, String managerName) async {
  requireTicketDetailOpenAs(c.world, managerName);
  await tapUntilVisible(c.t, managerFailButton, managerFailReasonField);
  await waitOnScreen(c.t, managerFailSubmitButton);
}

/// 以 [who] 登入後停在工務待認領並等列表載入完成。工務員工是自己的待認領分頁；
/// 主管的待認領有部門切換，切到工務那一池。
Future<void> ensureOnEngineeringPool(StepContext c, Staff who) async {
  await c.world.ensureOnPool(c.t, who);
  if (World.isManager(who)) {
    await tapId(c.t, 'pool.dept-switch.engineering');
    await c.world.waitPoolLoaded(c.t);
  }
  await eventually(c.t, () => exists('engPool.category.all.chip'), isTrue, reason: '工務待認領的分流磚沒有出現');
}

/// 工務待認領現在選的是哪一塊分流磚（all、urgent、staff、desk）。
String selectedPoolCategoryKey() {
  for (final key in poolCategoryKeyByLabel.values) {
    final tiles = find.descendant(of: byId('engPool.category.$key.chip'), matching: find.byType(TmsCategoryTile));
    if (tiles.evaluate().any((e) => (e.widget as TmsCategoryTile).selected)) return key;
  }
  fail('工務待認領沒有任何一塊分流磚是選取狀態');
}

/// 分流磚上的筆數徽章；沒有徽章回 null（筆數是 0，或這塊磚本來就不顯示筆數）。
int? poolCategoryBadgeCount(String key) {
  final badges = find.descendant(of: byId('engPool.category.$key.chip'), matching: find.byType(TmsCountBadge));
  final found = badges.evaluate();
  return found.isEmpty ? null : (found.first.widget as TmsCountBadge).count;
}

/// 工務待認領列表上現在的單卡單號，由上到下。
List<String> poolCardTicketNos(WidgetTester t) => [
      for (final m in idsMatching(t, RegExp(r'^engPool\.item\.(.+)\.card(--highlighted)?$'))) m.group(1)!,
    ];

/// 是不是 CupertinoButton。用型別名稱比，不 import cupertino 函式庫。
bool isCupertinoButton(Widget widget) => widget.runtimeType.toString() == 'CupertinoButton';

/// 畫面上所有按鈕的文字裡，符合 [matches] 的那些（看有沒有不該出現的按鈕）。
/// 按鈕指 App 的膠囊按鈕與一般的 CupertinoButton；文字取按鈕的 label 與它底下的 Text。
List<String> buttonTextsWhere(bool Function(String text) matches) {
  final found = <String>{};
  void collect(Element element) {
    final widget = element.widget;
    if (widget is Text) {
      final value = widget.data ?? widget.textSpan?.toPlainText() ?? '';
      if (matches(value)) found.add(value);
    }
    element.visitChildren(collect);
  }

  for (final button in find.byType(TmsPillButton).evaluate()) {
    final label = (button.widget as TmsPillButton).label;
    if (matches(label)) found.add(label);
  }
  for (final button in find.byWidgetPredicate(isCupertinoButton).evaluate()) {
    button.visitChildren(collect);
  }
  return found.toList();
}
