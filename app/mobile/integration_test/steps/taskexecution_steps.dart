// 「任務執行」模組的步驟。每一句對應 specs/truth/features/ios-app/任務執行/dsl.md 的一列，
// 語意以那一列的「App 實作語意」為準。
//
// 測試跟 App 在同一個行程：按下按鈕後請求還在路上。When 會等這次操作有了結果才結束，
// Then 查後端一律等到符合為止。沒指名房號的任務頁、完成畫面句子，用最近一次打開的那張任務頁
// （World.currentTaskRoomNo）去對後端。
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tms_staff_app/core/api_client.dart';
import 'package:tms_staff_app/core/widgets/tms_motion.dart';
import 'package:tms_staff_app/core/widgets/tms_pill_button.dart';
import 'package:tms_staff_app/core/widgets/tms_step_track.dart';

import '../support/app_hooks.dart';
import '../support/backend.dart';
import '../support/finders.dart';
import '../support/step_registry.dart';
import '../support/world.dart';
import 'taskexecution_support.dart';

void registerTaskExecutionSteps(StepRegistry r) {
  _registerGiven(r);
  _registerWhen(r);
  _registerTaskPageThen(r);
  _registerCelebrateThen(r);
}

const _otherReason = '其他原因';
const _needsMaintenanceReason = '需要工務協助';
const _fillerCharacter = '住';

/// 「需要工務協助」那一句在按下之前記的工務單張數。
const _ticketCountBeforeKey = 'taskexecution.ticketCountBefore';

/// 從完成畫面前往下一步的途中，有沒有哪一刻畫面上只剩首頁。
const _sawHomeAloneKey = 'taskexecution.sawHomeAlone';

// ───────────────────────── Given ─────────────────────────

void _registerGiven(StepRegistry r) {
  // 只把中斷事件與任務時間戳往前推，兩邊的時鐘都不動；worked_sec 與 segment_started_at 不變。
  r.def('{string} 已中斷 {int} 分鐘', (c) async {
    final roomNo = c.arg(0);
    final minutes = int.parse(c.arg(1));
    final before = await c.world.taskRowByRoomNo(roomNo);
    final taskId = before['id'] as Object;
    if (await taskEventCount(taskId, 'interrupted') == 0) {
      throw StateError('後端查無「$roomNo」的中斷事件（task_events.type=interrupted）——劇本是否在還沒中斷的單上說「已中斷 N 分鐘」？');
    }
    await backend('backdateTaskTimeline', [taskId, minutes]);
    final after = await c.world.taskRowByRoomNo(roomNo);
    expect(after['worked_sec'], before['worked_sec'], reason: '把中斷往前推不該動到「$roomNo」的 worked_sec');
    expect(after['segment_started_at'], before['segment_started_at'],
        reason: '把中斷往前推不該動到「$roomNo」的 segment_started_at');
  });

  // 先線上打開任務頁再切離線（App 不支援離線登入），按完成後停在完成畫面；後端不會變。
  r.def('{string} 已在離線時完成 {string}，這一筆還押在手機上', (c) async {
    final t = c.t;
    final who = c.world.staff(c.arg(0));
    final roomNo = c.arg(1);
    await c.world.ensureOnTaskDetail(t, who, roomNo);
    await c.world.goOffline(t);
    final pendingBefore = AppHooks.pendingSyncCount;
    await tapId(t, 'task.primary-button');
    await waitForCelebrate(t);
    await eventually(t, () => AppHooks.pendingSyncCount, greaterThan(pendingBefore),
        reason: '離線完成「$roomNo」之後，App 本機的待送出佇列應該多一筆');
    expect((await c.world.taskRowByRoomNo(roomNo))['state'], 'doing',
        reason: '離線完成不該改到後端，「$roomNo」在後端應該還是 doing');
  });

  r.def('{string} 剛在 App 完成 {string}，完成畫面停在畫面上', (c) async {
    final t = c.t;
    final roomNo = c.arg(1);
    await c.world.ensureOnTaskDetail(t, c.world.staff(c.arg(0)), roomNo);
    await tapId(t, 'task.primary-button');
    await waitForCelebrate(t);
    await eventuallyAsync(t, () async => (await c.world.taskRowByRoomNo(roomNo))['state'], anyOf('done', 'inspected'),
        reason: '在 App 按下「完成」後，後端應把「$roomNo」轉為 done 或 inspected');
    await waitForCelebrate(t);
  });

  r.def('飯店關閉了完成慶祝的氣氛呈現', (c) async {
    await backend('setTenantConfig', [await tenantId(), 'completion_celebration_enabled', false]);
    expect(await _celebrationConfig(), 'false', reason: '租戶設定 completion_celebration_enabled 應落地為 false');
  });

  // 任務由這一句自己建（進行中的退房清潔）；先在後端把該項記成跳過，再以該員工停在任務頁。
  r.def('{string} 已在 App 跳過 {string} 的 SOP 項 {string}', (c) async {
    final who = c.world.staff(c.arg(0));
    final roomNo = c.arg(1);
    final item = c.arg(2);
    final sopItemId = await backend('ensureCleaningSopItemId', [item]) as Object;
    final ids = await c.world.seedTasks(c.arg(0), [
      {'房號': roomNo, '內容': '退房清潔', '類別': '打掃', '狀態': '進行中'},
    ]);
    final taskId = ids[roomNo]!;
    await backend('skipSopItem', [taskId, who, item]);
    expect(await sopItemSkipped(taskId, sopItemId), isTrue, reason: '後端 task_sop_checks 應把「$roomNo」的「$item」記成 skipped');
    await c.world.ensureOnTaskDetail(c.t, who, roomNo);
  });

  r.def('{string} 已在 App 打開 {string} 的任務頁', (c) async {
    await c.world.ensureOnTaskDetail(c.t, c.world.staff(c.arg(0)), c.arg(1));
  });

  r.def('{string} 剛被主管改派給別人，{string} 的畫面還沒更新', (c) async {
    final t = c.t;
    final roomNo = c.arg(0);
    final who = c.world.staff(c.arg(1));
    final before = await c.world.taskRowByRoomNo(roomNo);
    // 等換頁動畫走完再記：動畫期間底下那一頁還算看得到，之後才比會誤判成畫面變了。
    await t.pump(const Duration(milliseconds: 600));
    final screensBefore = visibleScreens();
    if (screensBefore.isEmpty) {
      fail('改派前在「${c.arg(1)}」的畫面上一層頁面都認不出來（認得的頁面根：$screenRootIds），無從確認畫面有沒有跟著後端更新');
    }

    // 接手人與改派的主管只在這一句用到，不放進劇本的員工表（免得影響「唯一的操作者」的推定）。
    final successor = await backend('createFieldStaff', ['改派接手人', who['dept'], 'active']) as Map<String, dynamic>;
    final manager =
        await backend('createManagerLikeStaff', ['改派主管', await term('role', '主管'), 'active']) as Map<String, dynamic>;
    await backend('postTaskAction', [
      before['id'],
      'reassign',
      manager,
      {'assigneeId': successor['id']},
    ]);

    final after = await c.world.taskRowByRoomNo(roomNo);
    expect('${after['assignee_id']}'.toLowerCase(), '${successor['id']}'.toLowerCase(),
        reason: '主管改派後，後端「$roomNo」的 assignee_id 應換成新負責人（改派前是 ${before['assignee_id']}）');
    expect(after['state'], before['state'], reason: '改派只換負責人、不動狀態');

    await t.pump(const Duration(milliseconds: 500));
    expect(visibleScreens(), screensBefore, reason: '改派不該讓「${c.arg(1)}」的畫面跟著更新');
  });

  r.def('{string} 剛被主管作廢，{string} 的畫面還沒更新', (c) async {
    final t = c.t;
    final roomNo = c.arg(0);
    final who = c.world.staff(c.arg(1));
    if (!c.world.onTaskDetail(roomNo)) {
      fail('作廢要發生在「${c.arg(1)}」已經開著「$roomNo」的任務頁之後，但畫面不在那一頁');
    }
    await t.pump(const Duration(milliseconds: 600));
    final screensBefore = visibleScreens();
    final taskId = (await c.world.taskRowByRoomNo(roomNo))['id'];
    await backend('postTaskAction', [
      taskId,
      'cancel',
      who,
      {'reason': 'manager_void'},
    ]);

    final row = await c.world.taskRowByRoomNo(roomNo);
    expect(row['state'], 'cancelled', reason: '主管作廢後，後端「$roomNo」應為 cancelled');
    expect(row['cancel_reason'], 'manager_void', reason: '主管作廢後，後端「$roomNo」的 cancel_reason 應為 manager_void');

    await t.pump(const Duration(milliseconds: 500));
    expect(c.world.onTaskDetail(roomNo), isTrue, reason: '作廢不該讓畫面離開「$roomNo」的任務頁');
    expect(visibleScreens(), screensBefore, reason: '作廢不該讓「${c.arg(1)}」的畫面跟著更新');
    // 畫面還停在作廢前的內容：主按鈕仍是「完成」。
    expect(textNow(t, 'task.primary-button'), isNotNull, reason: '畫面應仍停在作廢前的任務頁（主按鈕還在）');
  });
}

Future<String?> _celebrationConfig() async {
  final rows = await queryRows(
    "SELECT value #>> '{}' AS value FROM tenant_config WHERE tenant_id = ? AND key = 'completion_celebration_enabled'",
    [await tenantId()],
  );
  return rows.isEmpty ? null : '${rows.first['value']}';
}

// ───────────────────────── When ─────────────────────────

void _registerWhen(StepRegistry r) {
  r.def('{string} 在 App 跳過 {string} 的 SOP 項 {string}', (c) async {
    final t = c.t;
    final roomNo = c.arg(1);
    final item = c.arg(2);
    // SOP 清單是進任務頁時載入的，項目要先存在。
    final sopItemId = await backend('ensureCleaningSopItemId', [item]) as Object;
    await c.world.ensureOnTaskDetail(t, c.world.staff(c.arg(0)), roomNo);
    final taskId = (await c.world.taskRowByRoomNo(roomNo))['id'] as Object;
    await c.world.markBeforeAction('跳過 $roomNo 的 SOP 項「$item」');
    await scrollToAndTapId(t, 'task.sop.$item.skip-button');
    await eventuallyAsync(t, () => sopItemSkipped(taskId, sopItemId), isTrue,
        reason: '後端沒有把「$roomNo」的 SOP 項「$item」記成跳過（task_sop_checks.skipped）');
    await t.pump(const Duration(milliseconds: 200));
  });

  // 真的按下置底主按鈕；先確認那顆按鈕現在是「恢復處理」，不是別的動作。
  r.def('{string} 在 App 恢復 {string}', (c) async {
    final t = c.t;
    final roomNo = c.arg(1);
    await c.world.ensureOnTaskDetail(t, c.world.staff(c.arg(0)), roomNo);
    await waitOnScreen(t, 'task.primary-button');
    expect(textOf(t, 'task.primary-button'), '恢復處理', reason: '「$roomNo」任務頁的主按鈕不是「恢復處理」，按下去不會是恢復');
    await c.world.markBeforeAction('恢復 $roomNo');
    await tapId(t, 'task.primary-button');
    await waitForOutcome(t, () async => (await c.world.taskRowByRoomNo(roomNo))['state'] == 'doing');
  });

  r.def('{string} 在 App 從完成畫面前往下一步', (c) async {
    final t = c.t;
    c.world.staff(c.arg(0));
    await waitForCelebrate(t);
    final before = await c.world.backendUnitStatesNow();
    await c.world.markBeforeAction('從完成畫面前往下一步');
    await tapId(t, 'celebrate.next-button');
    c.world.bag[_sawHomeAloneKey] = await _leaveCelebrate(t);
    await c.world.expectBackendUnchangedSince(before, '從完成畫面前往下一步只換畫面');
  });

  r.def('{string} 在 App 從完成畫面回到首頁', (c) async {
    final t = c.t;
    c.world.staff(c.arg(0));
    await waitForCelebrate(t);
    final before = await c.world.backendUnitStatesNow();
    await c.world.markBeforeAction('從完成畫面回到首頁');
    await tapId(t, 'celebrate.back-home-button');
    await _leaveCelebrate(t);
    await c.world.expectBackendUnchangedSince(before, '從完成畫面回到首頁只換畫面');
  });

  // 手機時間與後端時鐘一起往前撥；畫面開著不操作。
  r.def('過了 {int} 分鐘', (c) async {
    await c.world.setClock(deviceNow().add(Duration(minutes: int.parse(c.arg(0)))));
    await c.t.pump();
  });

  r.def('{string} 在 App 為 {string} 選擇延後原因 {string} 並確認', (c) async {
    final roomNo = c.arg(1);
    final reason = c.arg(2);
    await _openHoldSheet(c, c.arg(0), roomNo, 'task.defer-button');
    final blocked = await _pickPresetReason(c, roomNo, reason, '延後', 'deferred');
    if (!blocked) {
      expect((await c.world.taskRowByRoomNo(roomNo))['deferred_by_self'], isTrue,
          reason: '本人延後的「$roomNo」，後端 deferred_by_self 應為 true');
    }
  });

  r.def('{string} 在 App 為 {string} 選擇中斷原因 {string} 並確認', (c) async {
    final unit = c.arg(1);
    if (ticketNoPattern.hasMatch(unit)) {
      // dsl 寫工務單詳情也能中斷，但 App 的工務單詳情沒有「中斷」鈕與中斷面板（lib/features/ticket 沒有用到 HoldSheet）。
      throw UnsupportedError('App 的工務單詳情沒有中斷面板，無法對工務單「$unit」選擇中斷原因；這一句目前只支援房務任務（房號）');
    }
    if (c.arg(2) == _needsMaintenanceReason) {
      throw ArgumentError('「$_needsMaintenanceReason」不送原因，請改用「在 App 為 … 的中斷面板選「需要工務協助」」那一句');
    }
    await _openHoldSheet(c, c.arg(0), unit, 'task.interrupt-button');
    await _pickPresetReason(c, unit, c.arg(2), '中斷', 'interrupted');
  });

  r.def('{string} 在 App 為 {string} 的中斷面板選「需要工務協助」', (c) async {
    final t = c.t;
    await _openHoldSheet(c, c.arg(0), c.arg(1), 'task.interrupt-button');
    c.world.bag[_ticketCountBeforeKey] = await repairTicketCount();
    await c.world.markBeforeAction('在 ${c.arg(1)} 的中斷面板選「$_needsMaintenanceReason」');
    await scrollToAndTapId(t, 'hold.reason.$_needsMaintenanceReason');
    await t.pump(const Duration(milliseconds: 300));
  });

  r.def('{string} 在 App 為 {string} 選擇延後原因「其他原因」，填入 {string} 並確認', (c) async {
    final t = c.t;
    final roomNo = c.arg(1);
    final note = c.arg(2);
    await _typeOtherDeferReason(c, c.arg(0), roomNo, note);
    await c.world.markBeforeAction('以自填原因延後 $roomNo');
    await tapId(t, 'hold.confirm-button');
    final blocked = await _waitHoldSubmitted(c, roomNo, note, '延後', 'deferred');
    if (!blocked) {
      expect((await c.world.taskRowByRoomNo(roomNo))['deferred_by_self'], isTrue,
          reason: '本人延後的「$roomNo」，後端 deferred_by_self 應為 true');
    }
  });

  // 只輸入、不點確認。
  r.def('{string} 在 App 為 {string} 的延後面板選「其他原因」並輸入 {int} 字的說明', (c) async {
    await _typeOtherDeferReason(c, c.arg(0), c.arg(1), _fillerCharacter * int.parse(c.arg(2)));
  });

  // 點單卡本身（不是搶單鈕）進任務頁；該單仍是待認領。
  r.def('{string} 在待認領點開 {string} 的單卡', (c) async {
    final t = c.t;
    final roomNo = c.arg(1);
    c.world.staff(c.arg(0));
    await c.world.waitPoolLoaded(t);
    // 剛被標示的單卡 id 會多一段 --highlighted。
    final cardId = exists('pool.card.$roomNo--highlighted') ? 'pool.card.$roomNo--highlighted' : 'pool.card.$roomNo';
    final before = await c.world.backendUnitStatesNow();
    await scrollToAndTapId(t, cardId);
    await waitOnScreen(t, 'task.screen');
    await waitFor(t, 'task.nav.$roomNo');
    await waitFor(t, 'task.step-track');
    c.world.currentTaskRoomNo = roomNo;
    await c.world.expectBackendUnchangedSince(before, '點開「$roomNo」的單卡只是看任務頁');
  });
}

/// 完成畫面上按了某顆出口之後，等完成畫面消失、換頁動畫走完。
/// 回傳途中有沒有哪一刻畫面上只剩首頁（沒有任務頁）。
Future<bool> _leaveCelebrate(WidgetTester t) async {
  var sawHomeAlone = false;
  void sample() {
    if (onScreen('home.screen') && !exists('task.screen')) sawHomeAlone = true;
  }

  final deadline = DateTime.now().add(screenTimeout);
  while (exists('celebrate.screen')) {
    if (DateTime.now().isAfter(deadline)) fail('按下完成畫面的出口後，完成畫面（celebrate.screen）一直沒有消失');
    await t.pump(const Duration(milliseconds: 50));
    sample();
  }
  // 換頁動畫與下一頁的載入。
  for (var i = 0; i < 16; i++) {
    await t.pump(const Duration(milliseconds: 50));
    sample();
  }
  return sawHomeAlone;
}

/// 以該員工打開 [roomNo] 的任務頁，點 [entryId]（延後或中斷）開啟原因面板。
Future<void> _openHoldSheet(StepContext c, String staffName, String roomNo, String entryId) async {
  await c.world.ensureOnTaskDetail(c.t, c.world.staff(staffName), roomNo);
  await tapUntilVisible(c.t, entryId, 'hold.sheet');
}

/// 點預設原因（點下去就送出，沒有確認鈕），等到後端落地或被擋下。回傳是不是被對話框擋下。
Future<bool> _pickPresetReason(StepContext c, String roomNo, String reason, String verb, String landedState) async {
  if (reason == _otherReason) {
    throw ArgumentError('「$_otherReason」要另外填說明，請改用「選擇$verb原因「其他原因」，填入 … 並確認」那一句');
  }
  await c.world.markBeforeAction('以「$reason」$verb $roomNo');
  await scrollToAndTapId(c.t, 'hold.reason.$reason');
  return _waitHoldSubmitted(c, roomNo, reason, verb, landedState);
}

/// 送出延後或中斷之後：沒有被擋下的話，面板要收起，後端狀態與停住原因要落地。
Future<bool> _waitHoldSubmitted(StepContext c, String roomNo, String reason, String verb, String landedState) async {
  final t = c.t;
  final blocked = await waitForOutcome(t, () async => !exists('hold.sheet'));
  if (blocked) return true;
  await waitGone(t, 'hold.sheet');
  await eventuallyAsync(t, () async {
    final row = await c.world.taskRowByRoomNo(roomNo);
    return '${row['state']}|${row['hold_reason']}';
  }, '$landedState|$reason', reason: '$verb「$roomNo」之後，後端應為 $landedState、hold_reason 等於「$reason」');
  await t.pump(const Duration(milliseconds: 200));
  return false;
}

/// 開延後面板、點「其他原因」、把 [note] 填進說明欄；不點確認。
Future<void> _typeOtherDeferReason(StepContext c, String staffName, String roomNo, String note) async {
  final t = c.t;
  await _openHoldSheet(c, staffName, roomNo, 'task.defer-button');
  await tapUntilVisible(t, 'hold.reason.$_otherReason', 'hold.other-reason-field');
  await enterTextById(t, 'hold.other-reason-field', note);
  await waitFor(t, 'hold.char-count');
}

// ───────────────────────── Then：任務頁與原因面板 ─────────────────────────

/// 計時「正在走」「沒有在走」各觀察多久。
const _timerObserve = Duration(seconds: 5);

/// 畫面的已做秒數與後端公式容許的差距（讀畫面與查後端之間的時間差）。
const _displayBackendToleranceSeconds = 10;

/// 主按鈕文字與後端狀態的對照。
const _primaryButtonByState = {'accepted': '開始', 'deferred': '開始', 'doing': '完成', 'interrupted': '恢復處理'};

void _registerTaskPageThen(StepRegistry r) {
  r.def('任務頁顯示已做 {int} 分鐘，且計時正在走', (c) async {
    final t = c.t;
    final minutes = int.parse(c.arg(0));
    const id = 'task.hero.running-elapsed';
    await waitFor(t, id);
    final first = semanticsOf(t, id).label;
    final readAt = deviceNow();
    final firstSeconds = timerSeconds(first);
    // 從準備資料到讀畫面會過幾秒，剛好跨過整分時容許多 1 分；少於預期或多到兩倍都不行。
    expect(firstSeconds ~/ 60, anyOf(minutes, minutes + 1),
        reason: '任務頁的已做時間不符：預期 $minutes 分鐘，實際讀到「$first」——顯示約兩倍代表正在跑的這一段被重複累計');

    final row = await c.world.taskRowByRoomNo(currentRoom(c));
    expect(row['state'], 'doing', reason: '計時要在走，後端這一筆的狀態就得是 doing');
    expect(row['segment_started_at'], isNotNull, reason: '後端這一筆沒有正在累計的段落（segment_started_at 是空的），計時不可能在走');
    final backendSeconds = backendWorkedSeconds(row, readAt);
    expect(backendSeconds ~/ 60, anyOf(minutes, minutes + 1),
        reason: '後端算出的已做時間不符：預期 $minutes 分鐘，實際 $backendSeconds 秒（worked_sec 加上正在走的這一段）'
            '——恢復之後要從中斷前的累計接著走，中斷那段時間不計入');
    expect((firstSeconds - backendSeconds).abs(), lessThanOrEqualTo(_displayBackendToleranceSeconds),
        reason: '畫面的已做時間與後端公式對不上：畫面「$first」（$firstSeconds 秒）、'
            '後端 worked_sec + (現在 − segment_started_at) = $backendSeconds 秒');

    await eventually(t, () => exists(id) ? timerSeconds(semanticsOf(t, id).label) : firstSeconds, greaterThan(firstSeconds),
        timeout: _timerObserve + const Duration(seconds: 3), reason: '任務頁的計時沒有在走：一直停在「$first」');
  });

  r.def('任務頁顯示已做 {int} 分鐘，且計時沒有在走', (c) async {
    final t = c.t;
    final minutes = int.parse(c.arg(0));
    const id = 'task.hero.paused-elapsed';
    await waitFor(t, id);
    final shown = semanticsOf(t, id).label;
    final shownSeconds = timerSeconds(shown);
    expect(shownSeconds ~/ 60, minutes, reason: '任務頁的已做時間不符：預期 $minutes 分鐘，實際讀到「$shown」');

    final row = await c.world.taskRowByRoomNo(currentRoom(c));
    final workedSeconds = (row['worked_sec'] as num).toInt();
    expect(workedSeconds ~/ 60, minutes, reason: '後端累計的已做時間不符：預期 $minutes 分鐘，實際 $workedSeconds 秒');
    expect(row['segment_started_at'], isNull, reason: '停住的單在後端不該有正在累計的段落（segment_started_at 不是空的）');
    expect(shownSeconds, workedSeconds, reason: '畫面的已做時間「$shown」與後端累計的 $workedSeconds 秒不一致');

    final deadline = DateTime.now().add(_timerObserve);
    while (DateTime.now().isBefore(deadline)) {
      await t.pump(const Duration(milliseconds: 250));
      expect(textNow(t, id), shown, reason: '任務頁的已做時間還在走：從「$shown」變了');
    }
  });

  r.def('{string} 的面板換成工務單表單，原任務還沒有被中斷', (c) async {
    final t = c.t;
    final roomNo = c.arg(0);
    await waitOnScreen(t, 'repair.sheet');
    await waitFor(t, 'repair.description-field');
    await waitGone(t, 'hold.sheet');
    expect(idsMatching(t, RegExp(r'^hold\.reason\.')), isEmpty, reason: '工務單表單出現了，中斷原因清單卻還在畫面上');
    expect(c.world.onTaskDetail(roomNo), isTrue, reason: '面板是原地換成工務單表單，畫面應仍在「$roomNo」的任務頁，沒有換頁');

    final row = await c.world.taskRowByRoomNo(roomNo);
    expect(row['state'], 'doing', reason: '選「$_needsMaintenanceReason」只是換一張表單，原任務不該在這一步就被動到');
    expect(await taskEventCount(row['id'] as Object, 'interrupted'), 0, reason: '「$roomNo」在後端不該有 interrupted 事件');
    final ticketsBefore = c.world.bag[_ticketCountBeforeKey] as int? ?? 0;
    expect(await repairTicketCount(), ticketsBefore, reason: '表單還沒送出，後端不該多出工務單（選之前 $ticketsBefore 張）');
  });

  r.def('任務頁不再顯示停住原因', (c) async {
    final t = c.t;
    await waitFor(t, 'task.screen');
    await waitGone(t, 'task.status-row.hold-reason');
    final roomNo = currentRoom(c);
    await eventuallyAsync(t, () async => (await c.world.taskRowByRoomNo(roomNo))['hold_reason'], isNull,
        reason: '後端「$roomNo」的停住原因還留著，恢復處理之後這一欄要清成空的');
    expect(exists('task.status-row.hold-reason'), isFalse, reason: '任務頁上還有停住原因那一塊');
  });

  r.def('完成被擋下，畫面顯示後端拒絕的原因', (c) async {
    final t = c.t;
    const alertId = 'task.busy-alert';
    await waitFor(t, alertId);
    final shown = semanticsOf(t, alertId).label.trim();
    expect(shown, isNotEmpty, reason: '拒絕提示出現了，但上面沒有任何文字——員工還是不知道為什麼完不成');

    final roomNo = currentRoom(c);
    final taskId = (await c.world.taskRowByRoomNo(roomNo))['id'] as Object;
    final rejection =
        (await backend('taskActionRejection', [taskId, 'complete', c.world.requireLoggedIn()]) as Map).cast<String, dynamic>();
    final backendMessage = '${rejection['message'] ?? ''}'.trim();
    expect(backendMessage, isNotEmpty, reason: '後端的拒絕回應沒有 message，無從比對提示文字：$rejection');
    expect(shown, backendMessage, reason: '提示文字與後端的拒絕原因不一致——原因是後端說了算，App 不自己湊話');

    await tapId(t, '$alertId.dismiss-button');
    await waitGone(t, alertId);
    await t.pump(const Duration(milliseconds: 300));
    expect(exists('celebrate.screen'), isFalse, reason: '完成被後端拒收了，畫面上卻出現完成畫面——被拒的完成不該慶祝');

    final row = await c.world.taskRowByRoomNo(roomNo);
    expect(row['state'], isNot(anyOf('done', 'inspected')), reason: '後端把「$roomNo」標成完成了，被拒的完成不該落地');
    expect(await taskEventCount(taskId, 'completed'), 0, reason: '被拒的完成不該在後端留下任何 completed 事件');
    final before = c.world.beforeAction;
    if (before != null) {
      await c.world.expectBackendUnchangedSince(before.unitStates, '「${before.action}」被後端拒絕');
    }
  });

  r.def('任務頁顯示打掃步驟條，目前停在 {string}', (c) async {
    final row = await c.world.taskRowByRoomNo(currentRoom(c));
    expect(row['type'], 'cleaning', reason: '這一筆不是打掃類任務');
    final waived = row['inspection_waived'] == true || row['inspection'] == 'waived';
    await _expectStepTrack(c, ['已接', '進行中', '完成', waived ? '免查房' : '查房'], c.arg(0), row);
  });

  r.def('任務頁顯示備品步驟條，目前停在 {string}', (c) async {
    final row = await c.world.taskRowByRoomNo(currentRoom(c));
    expect(row['type'], 'amenity', reason: '這一筆不是備品類任務');
    await _expectStepTrack(c, const ['已接', '進行中', '送達'], c.arg(0), row);
  });

  r.def('任務頁的步驟條還沒有目前步驟，標示 {string}', (c) async {
    final t = c.t;
    final label = c.arg(0);
    final row = await c.world.taskRowByRoomNo(currentRoom(c));
    expect(row['state'], 'pool', reason: '後端這一筆應該還在待認領（pool）');
    expect(row['assignee_id'], isNull, reason: '後端這一筆應該還沒有負責人');

    const trackId = 'task.step-track';
    await waitFor(t, trackId);
    await eventually(t, () => textNow(t, trackId), label, reason: '步驟條應標示「$label」');
    final steps = _stepTrackSteps(t);
    expect(steps, isNotEmpty, reason: '步驟條上一步都沒有');
    for (final step in steps) {
      expect(step.status, TmsStepStatus.pending,
          reason: '還在待認領的單，步驟條每一步都該是未到；「${step.label}」卻是 ${step.status.name}');
    }
  });

  r.def('任務頁只顯示一個主按鈕，文字為 {string}', (c) async {
    final t = c.t;
    final expected = c.arg(0);
    const id = 'task.primary-button';
    await waitFor(t, id);
    expect(byId(id).evaluate(), hasLength(1), reason: '任務頁的主按鈕應該只有一顆');
    await eventually(t, () => textNow(t, id), expected, reason: '主按鈕文字不符');
    // 延後、中斷是外框的次要按鈕；實心的主按鈕只能有這一顆。
    final filled = find
        .descendant(of: byId('task.screen'), matching: find.byType(TmsPillButton))
        .evaluate()
        .where((e) => (e.widget as TmsPillButton).style == TmsPillButtonStyle.filled);
    expect(filled, hasLength(1), reason: '任務頁上實心的主按鈕應該只有一顆');

    final state = (await c.world.taskRowByRoomNo(currentRoom(c)))['state'];
    expect(_primaryButtonByState[state], expected, reason: '主按鈕文字與後端狀態（$state）的對照不符');
  });

  r.def('{string} 的 SOP 進度顯示 {string}', (c) async {
    final t = c.t;
    final roomNo = c.arg(0);
    final keyword = c.arg(1);
    expect(c.world.onTaskDetail(roomNo), isTrue, reason: '畫面不在「$roomNo」的任務頁');
    const id = 'task.sop.progress';
    await waitFor(t, id);
    await eventually(t, () => textNow(t, id) ?? '', contains(keyword), reason: '「$roomNo」的 SOP 進度文字不含「$keyword」');
    final shown = RegExp(r'^\s*(\d+)\s*/\s*(\d+)').firstMatch(textOf(t, id)) ??
        fail('「$roomNo」的 SOP 進度文字不是「x / y · …」的寫法：「${textOf(t, id)}」');

    final tenant = await tenantId();
    final taskId = (await c.world.taskRowByRoomNo(roomNo))['id'];
    // dsl：x 是已勾選的項數（跳過的不計入），y 是啟用中的打掃 SOP 總項數。
    final handled = await countRows(
      'SELECT count(*) AS n FROM task_sop_checks WHERE tenant_id = ? AND task_id = ?::uuid AND checked',
      [tenant, taskId],
    );
    final total = await countRows(
      "SELECT count(*) AS n FROM sop_items WHERE tenant_id = ? AND applies_to = 'cleaning' AND active",
      [tenant],
    );
    expect(int.parse(shown.group(1)!), handled,
        reason: '「$roomNo」的 SOP 進度分子不符：後端已勾選的是 $handled 項（跳過的不計入），畫面是「${shown.group(0)}」');
    expect(int.parse(shown.group(2)!), total, reason: '「$roomNo」的 SOP 進度分母應為打掃 SOP 總項數 $total');
  });

  r.def('任務頁顯示 {string}', (c) async {
    final t = c.t;
    final text = c.arg(0);
    const id = 'task.hero.overtime-chip';
    await waitFor(t, id);
    await eventually(t, () => textNow(t, id), text,
        reason: '任務頁計時區的超時提示沒有變成「$text」——徽章是不是停在進頁或上次向後端取資料那一刻的已做時間？');

    final row = await c.world.taskRowByRoomNo(currentRoom(c));
    final estMinutes = (row['est_min'] as num?)?.toInt() ?? fail('這一筆沒有預估分鐘，不該有超時提示');
    final workedMinutes = backendWorkedSeconds(row, deviceNow()) ~/ 60;
    expect('超時 ${workedMinutes - estMinutes} 分', text,
        reason: '超時分鐘數與後端算出來的不符：目前已做 $workedMinutes 分、預估 $estMinutes 分');
  });

  r.def('畫面停在 {string} 的任務頁', (c) async {
    final t = c.t;
    final roomNo = c.arg(0);
    await waitOnScreen(t, 'task.screen');
    final navId = 'task.nav.$roomNo';
    await waitFor(t, navId);
    await waitGone(t, 'celebrate.screen');
    await eventually(t, () => textsUnder(navId).any((text) => text.contains(roomNo)) || textVisible(t, roomNo), isTrue,
        reason: '「$roomNo」任務頁的導覽列看不到房號');
    expect(c.world.bag[_sawHomeAloneKey], isNot(true), reason: '前往「$roomNo」的任務頁途中，畫面曾經只剩首頁——應該直接開啟那一間，不經過首頁');
    c.world.currentTaskRoomNo = roomNo;
  });

  r.def('畫面停在待認領', (c) async {
    final t = c.t;
    await waitOnScreen(t, World.poolMarkerId(c.world.requireLoggedIn()));
    await waitGone(t, 'celebrate.screen');
    await waitGone(t, 'task.screen');
  });

  r.def('畫面停在首頁', (c) async {
    final t = c.t;
    await waitOnScreen(t, World.landingId(c.world.requireLoggedIn()));
    await waitGone(t, 'celebrate.screen');
    await waitGone(t, 'task.screen');
  });

  r.def('任務頁顯示停住原因 {string}', (c) async {
    final t = c.t;
    final reason = c.arg(0);
    await eventuallyAsync(
      t,
      () async => (await queryRows('SELECT id FROM tasks WHERE tenant_id = ? AND hold_reason = ?', [await tenantId(), reason]))
          .length,
      1,
      reason: '後端停住原因是「$reason」的任務應該剛好一筆',
    );
    final roomNo = c.world.currentTaskRoomNo;
    if (roomNo != null) {
      expect((await c.world.taskRowByRoomNo(roomNo))['hold_reason'], reason, reason: '後端「$roomNo」的 hold_reason 不符');
    }
    const id = 'task.status-row.hold-reason';
    await waitFor(t, id);
    await eventually(t, () => textNow(t, id), reason, reason: '任務頁的停住原因不符');
  });

  r.def('延後面板的送出鈕為 {string}', (c) async {
    final t = c.t;
    final expected = switch (c.arg(0)) {
      '啟用' => true,
      '禁用' => false,
      _ => throw ArgumentError('送出鈕狀態只收「啟用」或「禁用」，收到：${c.arg(0)}'),
    };
    const id = 'hold.confirm-button';
    await waitFor(t, id);
    expect(await isEnabled(t, id), expected, reason: '延後面板送出鈕的狀態不符：預期「${c.arg(0)}」');
    if (!expected) {
      // 禁用時真的按下去也送不出去：面板還在、後端沒變。
      final before = await c.world.backendUnitStatesNow();
      await t.tap(byId(id).first, warnIfMissed: false);
      await t.pump(const Duration(seconds: 1));
      expect(exists('hold.sheet') && exists('hold.other-reason-field'), isTrue, reason: '送出鈕是禁用的，按下去面板卻收起來了');
      expect(blockingAlertIds.any(exists), isFalse, reason: '送出鈕是禁用的，按下去不該有任何送出的反應');
      await c.world.expectBackendUnchangedSince(before, '延後面板的送出鈕是禁用的，按下去');
    }
  });

  r.def('延後面板顯示字數 {string}', (c) async {
    const id = 'hold.char-count';
    await waitFor(c.t, id);
    await eventually(c.t, () => textNow(c.t, id), c.arg(0), reason: '延後面板的字數提示不符');
  });
}

/// 步驟條元件上的每一步（標籤與已完成／目前／未到）。
List<TmsStepTrackStep> _stepTrackSteps(WidgetTester t) {
  final tracks = find.descendant(of: byId('task.step-track'), matching: find.byType(TmsStepTrack)).evaluate();
  if (tracks.isEmpty) fail('task.step-track 底下找不到步驟條元件');
  return (tracks.first.widget as TmsStepTrack).steps;
}

String _stepOfState(Object? state, List<String> steps) => switch (state) {
      'doing' || 'interrupted' => '進行中',
      'done' => steps[2],
      'inspected' => steps.last,
      _ => steps.first,
    };

Future<void> _expectStepTrack(StepContext c, List<String> expectedSteps, String step, Map<String, dynamic> row) async {
  final t = c.t;
  if (!expectedSteps.contains(step)) {
    throw ArgumentError('步驟「$step」不在這種任務的步驟條裡：$expectedSteps');
  }
  const trackId = 'task.step-track';
  await waitFor(t, trackId);
  await eventually(t, () => textNow(t, trackId), step, reason: '步驟條目前停的步驟不符');
  for (final expected in expectedSteps) {
    await waitFor(t, '$trackId.$expected');
  }
  final shownSteps = _stepTrackSteps(t);
  expect([for (final s in shownSteps) s.label], expectedSteps, reason: '步驟條的步驟與順序不符');
  // 全部結案（inspected）時每一步都是已完成，沒有「目前」那一格。
  final current = shownSteps.firstWhere((s) => s.label == step);
  expect(current.status, row['state'] == 'inspected' ? TmsStepStatus.done : TmsStepStatus.current,
      reason: '步驟條上「$step」那一格的樣子與後端狀態（${row['state']}）不符');

  final fromBackend = _stepOfState(row['state'], expectedSteps);
  expect(fromBackend, step, reason: '步驟條與後端狀態對不上：後端 state 是 ${row['state']}，對照出來的步驟是「$fromBackend」');
}

// ───────────────────────── Then：完成畫面 ─────────────────────────

const _sublines = ['免查房，直接完成', '已通知主管查房', '住客會收到完成通知'];

void _registerCelebrateThen(StepRegistry r) {
  r.def('完成畫面顯示這次用時 {int} 分、當初預估 {int} 分', (c) async {
    final t = c.t;
    final actual = int.parse(c.arg(0));
    final estimate = int.parse(c.arg(1));
    await waitForCelebrate(t);
    const id = 'celebrate.actual-minutes';
    await waitFor(t, id);
    final tile = textOf(t, id);
    final shown = RegExp(r'^(\d+)\s*/\s*(\d+)\s*分$').firstMatch(tile) ??
        fail('完成畫面的用時區塊應同時顯示這次用時 $actual 與當初預估 $estimate，實際讀到「$tile」');
    expect(int.parse(shown.group(1)!), actual, reason: '完成畫面的這次用時不符，實際讀到「$tile」');
    expect(int.parse(shown.group(2)!), estimate, reason: '完成畫面的當初預估不符，實際讀到「$tile」');

    // 實際是主要數字、預估是附註：同一塊裡兩段字的樣式不是同一級。
    final spans = _statTileSpans(id);
    expect(spans.value.text, '$actual', reason: '用時區塊的主要數字應該是這次用時');
    expect(spans.tail?.toPlainText() ?? '', contains('$estimate'), reason: '用時區塊的附註應該帶出當初預估');
    expect(spans.tail?.style, isNot(spans.value.style), reason: '這次用時與當初預估不該是同一級的樣式');
    expect(spans.value.style?.fontSize ?? 0, greaterThan(spans.tail?.style?.fontSize ?? 0),
        reason: '這次用時是主要數字，字級應該比當初預估大');

    final row = await c.world.taskRowByRoomNo(currentRoom(c));
    expect(backendWorkedSeconds(row, deviceNow()) ~/ 60, actual, reason: '後端記的實際時間不符（worked_sec=${row['worked_sec']}）');
    expect(row['est_min'], estimate, reason: '後端記的預估時間不符');
  });

  r.def('完成畫面只顯示這次用時 {int} 分', (c) async {
    final t = c.t;
    final actual = int.parse(c.arg(0));
    await waitForCelebrate(t);
    const id = 'celebrate.actual-minutes';
    await waitFor(t, id);
    final tile = textOf(t, id);
    final shown = RegExp(r'^(\d+)\s*分$').firstMatch(tile) ?? fail('完成畫面的用時區塊應只顯示這次用時 $actual 分，實際讀到「$tile」');
    expect(int.parse(shown.group(1)!), actual, reason: '完成畫面的這次用時不符，實際讀到「$tile」');
    expect(textsUnder(id).where((text) => text.contains('預估')), isEmpty, reason: '這一筆沒有預估分鐘，用時區塊不該出現預估欄位');
    expect(exists('celebrate.estimate-minutes'), isFalse, reason: '沒有預估分鐘時，預估欄位必須整個不存在，不是留著顯示空白或 0');
    expect(celebrateWidget(t).estimateMinutes, isNull, reason: '完成畫面不該拿到預估分鐘');

    final row = await c.world.taskRowByRoomNo(currentRoom(c));
    expect(backendWorkedSeconds(row, deviceNow()) ~/ 60, actual, reason: '後端記的實際時間不符（worked_sec=${row['worked_sec']}）');
    expect(row['est_min'], isNull, reason: '這一句只用於沒有預估分鐘的任務');
  });

  r.def('完成畫面的標題帶出房號 {string}', (c) async {
    final t = c.t;
    final roomNo = c.arg(0);
    final completed = currentRoom(c);
    if (completed != roomNo) {
      throw ArgumentError('句子裡的房號「$roomNo」不是這次完成的那一間，剛完成的是「$completed」');
    }
    await eventuallyAsync(t, () async => (await c.world.taskRowByRoomNo(completed))['state'], anyOf('done', 'inspected'),
        reason: '房號「$completed」的任務在後端還沒結案，標題帶出的房號無從對應剛完成的那張單');
    await waitForCelebrate(t);
    expect(textOf(t, 'celebrate.title'), contains(completed), reason: '完成畫面的標題沒有帶出房號「$completed」');
    expect(celebrateWidget(t).roomNo, completed, reason: '完成畫面拿到的房號不是這次完成的那一間');
  });

  r.def('完成畫面說明 {string}', (c) async {
    final t = c.t;
    final subline = c.arg(0);
    if (!_sublines.contains(subline)) {
      throw ArgumentError('完成畫面的說明只有三種說法：$_sublines，收到：$subline');
    }
    await waitForCelebrate(t);
    const id = 'celebrate.subline';
    await waitFor(t, id);
    expect(textOf(t, id), subline, reason: '完成畫面的說明不符');

    final row = await c.world.taskRowByRoomNo(currentRoom(c));
    expect(sublineOf(row), subline,
        reason: '完成畫面的說明與後端對不上：後端 type 是 ${row['type']}、inspection_waived 是 ${row['inspection_waived']}');
  });

  r.def('完成畫面的下一步指向 {string}', (c) async {
    final t = c.t;
    final roomNo = c.arg(0);
    await waitForCelebrate(t);
    const id = 'celebrate.next-button';
    await waitFor(t, id);
    expect(textOf(t, id), contains(roomNo), reason: '完成畫面的實心主按鈕文字應該含下一間的房號「$roomNo」');
    // 完成畫面拿到的 nextStep 就是這次 tasksComplete 回應的那一份（離線時是手機自己推算的）。
    final nextStep = celebrateWidget(t).nextStep;
    expect(nextStep?.roomNo, roomNo, reason: 'nextStep.roomNo 應為「$roomNo」');
    expect(nextStep?.kind, isNot(TaskNextStepKind.allClear), reason: '下一步指向某一間房時，nextStep.kind 不該是 all_clear');

    final viewer = c.world.requireLoggedIn();
    final accepted = await roomNosOf(
        viewer, const ['accepted'], "t.redo_count DESC, CASE WHEN t.type = 'cleaning' THEN 1 ELSE 0 END, r.room_no");
    final String expected;
    final String group;
    if (accepted.isNotEmpty) {
      expected = accepted.first;
      group = '待開始';
    } else {
      final unfinished = await roomNosOf(viewer, const ['doing', 'interrupted', 'deferred'],
          "array_position(ARRAY['doing', 'interrupted', 'deferred'], t.state), r.room_no",
          todayOnly: true);
      // 離線完成時，剛完成的這一間在後端還是 doing，不算在「還沒做完」裡。
      final others = AppHooks.isOffline ? unfinished.where((room) => room != c.world.currentTaskRoomNo).toList() : unfinished;
      if (others.isEmpty) fail('後端這位員工名下既沒有待開始、也沒有還沒做完的單，下一步不該指向「$roomNo」');
      expected = others.first;
      group = '還沒做完';
    }
    expect(roomNo, expected, reason: '下一步指向的房號與後端對不上：後端$group的第一張是「$expected」');
  });

  r.def('完成畫面提示今天排定的房都清完了，下一步是去待認領', (c) async {
    final t = c.t;
    await waitForCelebrate(t);
    const noteId = 'celebrate.all-done-note';
    await waitFor(t, noteId);
    expect(textOf(t, noteId), contains('都清完了'), reason: '完成畫面的提示句應該講「都清完了」');

    const buttonId = 'celebrate.next-button';
    await waitFor(t, buttonId);
    expect(await isEnabled(t, buttonId), isTrue, reason: '前往待認領的主按鈕應該還能按——這一版不是把主按鈕拿掉，而是把它改成去待認領');
    expect(buttonUnder(t, buttonId).canPress, isTrue, reason: '前往待認領的主按鈕按下去要有反應');
    final buttonText = textOf(t, buttonId);
    expect(buttonText, contains('待認領'), reason: '主按鈕文字應該講「待認領」');
    expect(RegExp(r'\d{2,}').hasMatch(buttonText), isFalse, reason: '主按鈕文字「$buttonText」裡出現了房號——下一步是待認領，不該指向某一間房');
    expect(celebrateWidget(t).nextStep?.kind, TaskNextStepKind.allClear, reason: 'tasksComplete 回應的 nextStep.kind 應為 all_clear');

    final leftovers = await roomNosOf(
        c.world.requireLoggedIn(), const ['accepted', 'doing', 'interrupted', 'deferred'], 'r.room_no',
        todayOnly: true);
    final others = AppHooks.isOffline ? leftovers.where((room) => room != c.world.currentTaskRoomNo).toList() : leftovers;
    expect(others, isEmpty, reason: '完成畫面說今天排定的房都清完了，但這位員工今天還有沒做完的任務');
  });

  r.def('完成畫面顯示今日進度為第 {int} 單', (c) async {
    final t = c.t;
    final ordinal = int.parse(c.arg(0));
    final roomNo = currentRoom(c);
    final viewer = c.world.requireLoggedIn();
    var row = await c.world.taskRowByRoomNo(roomNo);
    expect(row['type'], 'cleaning', reason: '今日進度只數打掃單，「$roomNo」不適用；非打掃類走「完成畫面不顯示今日進度」');

    await waitForCelebrate(t);
    const id = 'celebrate.today-progress';
    await waitFor(t, id);
    final tile = textOf(t, id);
    expect(RegExp('(?<!\\d)$ordinal(?!\\d)').hasMatch(tile), isTrue, reason: '完成畫面的今日進度磚應該顯示第 $ordinal 單，實際讀到「$tile」');
    expect(celebrateWidget(t).todayNth, ordinal, reason: '完成畫面拿到的 cleaningDoneToday 應為 $ordinal');

    // 離線完成時這一筆還押在手機上，後端這時候應該剛好少一張。
    if (!AppHooks.isOffline) {
      await eventuallyAsync(t, () async => (await c.world.taskRowByRoomNo(roomNo))['state'], anyOf('done', 'inspected'),
          reason: '「$roomNo」在後端還沒結案');
    }
    row = await c.world.taskRowByRoomNo(roomNo);
    final landed = row['state'] == 'done' || row['state'] == 'inspected';
    final expectedOnBackend = landed ? ordinal : ordinal - 1;
    expect(row['work_date'], isNotNull, reason: '「$roomNo」這一筆打掃單沒有工作日（work_date 是空的），無從重算今天的已結案張數');

    final recounted = await countRows(
      'SELECT count(*) AS n FROM tasks WHERE tenant_id = ? AND assignee_id = ?::uuid '
      'AND work_date = (SELECT work_date FROM tasks WHERE tenant_id = ? AND id = ?::uuid) '
      "AND type = 'cleaning' AND state IN ('done', 'inspected')",
      [await tenantId(), viewer['id'], await tenantId(), row['id']],
    );
    expect(recounted, expectedOnBackend,
        reason: '完成畫面說今天做到第 $ordinal 單，但後端重算今天已結案的打掃單是 $recounted 張'
            '${landed ? '' : '（「$roomNo」還押在待送出佇列裡，後端這時候應該是 $expectedOnBackend 張）'}');

    final cleaningDone = (await c.world.myToday(viewer))['cleaningDone'];
    expect(cleaningDone, expectedOnBackend,
        reason: '完成畫面的今日進度與首頁的已清完間數對不上：同一時刻 GET /me/today 的 cleaningDone 是 $cleaningDone'
            '${landed ? '' : '（押著的「$roomNo」還沒送到後端）'}');
  });

  r.def('完成畫面不顯示今日進度', (c) async {
    await waitForCelebrate(c.t);
    await c.t.pump(const Duration(milliseconds: 300));
    expect(exists('celebrate.today-progress'), isFalse, reason: '完成畫面上出現了今日進度那一塊；這一句要求整塊不存在，不是留著顯示 0 或空白');
    expect(textsUnder('celebrate.screen').where((text) => text.contains('今日進度')), isEmpty, reason: '完成畫面上還看得到「今日進度」');
  });

  r.def('完成畫面說明這一筆還沒送出', (c) async {
    final t = c.t;
    await waitForCelebrate(t);
    const noteId = 'celebrate.queued-note';
    await waitFor(t, noteId);
    final note = textOf(t, noteId);
    expect(note, contains('手機'), reason: '完成畫面的說明應該講這一筆已先記錄在手機');
    expect(note, allOf(contains('連線'), contains('自動送出')), reason: '完成畫面的說明應該講恢復連線後會自動送出');
    expect(celebrateWidget(t).queued, isTrue, reason: '完成畫面應該是「還沒送出」的那一版');

    final roomNo = currentRoom(c);
    expect((await c.world.taskRowByRoomNo(roomNo))['state'], 'doing', reason: '離線完成不該改到後端，「$roomNo」在後端應該還是 doing');

    expect(AppHooks.pendingSyncCount, greaterThanOrEqualTo(1), reason: '完成畫面說這一筆已記在手機，但 App 本機的待送出佇列是空的');
    const countId = 'system.offline-bar.pending-count';
    await waitFor(t, countId);
    expect(int.tryParse(semanticsOf(t, countId).label.trim()), AppHooks.pendingSyncCount,
        reason: '離線列的待同步筆數（$countId）應與本機待送出佇列一致');
  });

  r.def('完成畫面蓋在 {string} 的任務頁上', (c) async {
    final t = c.t;
    final roomNo = c.arg(0);
    final completed = c.world.currentTaskRoomNo;
    if (completed != null && completed != roomNo) {
      throw ArgumentError('句子裡的房號「$roomNo」不是這次完成的那一間，剛完成的是「$completed」');
    }
    await waitForCelebrate(t);

    // 底下那一頁要還在畫（被不透明的路由蓋掉的頁面不會留在可見的樹上），而且看得到房號。
    final navId = 'task.nav.$roomNo';
    expect(exists('task.screen'), isTrue,
        reason: '完成畫面出現了，但底下那張「$roomNo」的任務頁（task.screen）已經不在畫面上——完成畫面必須疊在任務頁之上，不是取代它');
    expect(exists(navId), isTrue, reason: '遮罩底下那一頁的導覽列（$navId）不在畫面上');
    final nav = t.renderObject(byId(navId).first);
    expect(nav.attached && nav is RenderBox && nav.hasSize && !nav.size.isEmpty, isTrue, reason: '遮罩底下那一頁的導覽列沒有真的畫出來');
    final roomTexts = find.descendant(of: byId('task.screen'), matching: find.textContaining(roomNo)).evaluate().where(
        (e) => find.descendant(of: byId('celebrate.screen'), matching: find.byWidget(e.widget)).evaluate().isEmpty);
    expect(roomTexts, isNotEmpty, reason: '遮罩底下那一頁看不到房號「$roomNo」');

    // 完成畫面是半透明的遮罩：最外層那塊底色不能是不透明的，否則底下那一頁等於看不到。
    final scrims = find.descendant(of: byId('celebrate.screen'), matching: find.byType(ColoredBox)).evaluate();
    expect(scrims, isNotEmpty, reason: '完成畫面沒有遮罩底色');
    final scrim = (scrims.first.widget as ColoredBox).color;
    expect(scrim.a, allOf(greaterThan(0), lessThan(1)), reason: '完成畫面的遮罩應該是半透明的（alpha=${scrim.a}）');
    // 兩者在同一個路由裡：完成畫面是任務頁上的覆蓋層，不是另外推一頁。
    expect(find.descendant(of: byId('task.screen'), matching: byId('celebrate.screen')).evaluate(), isNotEmpty,
        reason: '完成畫面應該是疊在這張任務頁上的覆蓋層');
    expect(onScreen('celebrate.title'), isTrue, reason: '完成畫面的標題不在最上層，覆蓋層沒有真的疊上去');
  });

  r.def('完成畫面不出現慶祝的氣氛', (c) async {
    final t = c.t;
    await waitForCelebrate(t);
    await t.pump(const Duration(milliseconds: 300));
    expect(exists('celebrate.celebration'), isFalse, reason: '關閉氣氛呈現時，頂部飾帶與彩屑（celebrate.celebration）必須整個不存在');
    expect(find.descendant(of: byId('celebrate.screen'), matching: find.byType(TmsMotionView)).evaluate(), isEmpty,
        reason: '關閉氣氛呈現時，完成畫面不該有入場動態');

    final roomNo = currentRoom(c);
    expect(textOf(t, 'celebrate.title'), contains(roomNo), reason: '關閉氣氛呈現後，完成畫面的標題仍要帶出房號「$roomNo」');
    for (final keptId in const ['celebrate.subline', 'celebrate.actual-minutes']) {
      await waitFor(t, keptId);
      expect(textOf(t, keptId), isNotEmpty, reason: '關閉氣氛呈現後，$keptId 這一塊仍要有文字');
    }
    await waitFor(t, 'celebrate.next-button');
    expect(await isEnabled(t, 'celebrate.next-button'), isTrue, reason: '關閉氣氛呈現後，下一步按鈕仍要能按——這一鍵只關氣氛，不關接力');

    expect(await _celebrationConfig(), 'false', reason: '租戶設定 completion_celebration_enabled 應該落地為 false；設定沒關卻沒有氣氛，不是這一句要驗的事');
    expect(celebrateWidget(t).celebrationEnabled, isFalse, reason: 'tasksComplete 回應的 celebrationEnabled 應為 false');
  });

  r.def('完成畫面底部有回到首頁的出口，且它不是最強調的動作', (c) async {
    final t = c.t;
    await waitForCelebrate(t);
    const nextId = 'celebrate.next-button';
    const backId = 'celebrate.back-home-button';
    await waitFor(t, nextId);
    await waitFor(t, backId);
    expect(await isEnabled(t, nextId), isTrue, reason: '完成畫面的實心主按鈕應該能按');
    expect(await isEnabled(t, backId), isTrue, reason: '完成畫面的「回到首頁」出口應該能按');
    expect(textOf(t, backId), contains('回到首頁'), reason: '完成畫面底部那顆出口的文字應該是「回到首頁」');

    final next = buttonUnder(t, nextId);
    final back = buttonUnder(t, backId);
    expect(next.canPress, isTrue, reason: '實心主按鈕按下去要有反應');
    expect(back.canPress, isTrue, reason: '「回到首頁」按下去要有反應');
    // 兩顆不是同一種樣式：下一步是實心底色，回到首頁是沒有底色的文字按鈕。
    expect(next.filled, isTrue, reason: '前往下一步應該是實心主按鈕');
    expect(back.filled, isFalse, reason: '「回到首頁」應該是文字按鈕，不是實心的');

    final nextRect = t.getRect(byId(nextId).first);
    final backRect = t.getRect(byId(backId).first);
    expect(backRect.top, greaterThanOrEqualTo(nextRect.bottom),
        reason: '「回到首頁」應該收在實心主按鈕下方（主按鈕底 y=${nextRect.bottom}、回到首頁頂 y=${backRect.top}）');
    expect(nextRect.height, greaterThanOrEqualTo(backRect.height), reason: '實心主按鈕不該比「回到首頁」矮');
  });
}

/// 完成畫面統計磚裡那一行字：主要數字與後面的附註。
({TextSpan value, InlineSpan? tail}) _statTileSpans(String id) {
  for (final e in find.descendant(of: byId(id), matching: find.byType(Text)).evaluate()) {
    final span = (e.widget as Text).textSpan;
    if (span is TextSpan) {
      return (value: span, tail: span.children?.firstOrNull);
    }
  }
  fail('$id 底下找不到主要數字那一行');
}
