// 「工務單」模組的 When：對應 specs/truth/features/ios-app/工務單/dsl.md「When 句型」的每一列。
//
// 測試跟 App 在同一個行程：按下按鈕後請求還在路上。會送出動作的 When 先記下操作前的後端快照
// （markBeforeAction），按下去之後等這次操作有了結果（後端落地、畫面換頁，或跳出被擋下的對話框）才結束。
import '../support/app_hooks.dart';
import '../support/finders.dart';
import '../support/step_registry.dart';
import '../support/world.dart';
import 'repair_support.dart';

void registerRepairWhenSteps(StepRegistry r) {
  r.def('{string} 在 {string} 的報修畫面拍 {int} 張照片', (c) async {
    await openRepairSheet(c, c.arg(0), c.arg(1));
    await addPhotos(c.t, repairPhotoPrefix, int.parse(c.arg(2)), uploadsOnAdd: false);
  });

  // 結果有四種：送出成功（面板關掉）、離線（押進手機的待送出佇列）、有照片上傳失敗（留在面板上）、
  // 送出鈕本來就禁用（什麼都不會發生，等到逾時由後面的 Then 判斷）。
  r.def('{string} 送出工務單', (c) async {
    c.world.staff(c.arg(0));
    await waitFor(c.t, 'repair.sheet');
    await c.world.markBeforeAction('送出工務單');
    final pendingBefore = AppHooks.pendingSyncCount;
    await scrollToAndTapId(c.t, 'repair.submit-button');
    await waitForOutcome(c.t, () {
      if (!exists('repair.sheet')) return true;
      if (AppHooks.pendingSyncCount > pendingBefore) return true;
      return idsMatching(c.t, RegExp(r'^repair\.photo\.\d+\.retry-button$')).isNotEmpty;
    });
  });

  r.def('{string} 在 {string} 的報修畫面選擇類別 {string}', (c) async {
    await openRepairSheet(c, c.arg(0), c.arg(1));
    await chooseRepairCategory(c.t, c.arg(2));
  });

  r.def('{string} 在 App 打開 {string} 的工務單詳情', (c) async {
    await openTicketDetailAs(c, c.world.staff(c.arg(0)), c.arg(1));
  });

  r.def('{string} 在 App 打開工務首頁', (c) async {
    final who = c.world.staff(c.arg(0));
    if (World.isManager(who) || !World.isEngineering(who)) {
      throw ArgumentError('工務首頁只有工務員工有，「${c.arg(0)}」是 role=${who['role']}、dept=${who['dept']}');
    }
    await c.world.openHome(c.t, who);
  });

  r.def('{string} 在 App 打開工務待認領', (c) async {
    await ensureOnEngineeringPool(c, c.world.staff(c.arg(0)));
  });

  r.def('{string} 點選工務待認領分類 {string}', (c) async {
    c.world.staff(c.arg(0));
    final key = lookup(poolCategoryKeyByLabel, c.arg(1), '工務待認領分類');
    await c.world.waitPoolLoaded(c.t);
    await scrollToAndTapId(c.t, 'engPool.category.$key.chip');
    await c.world.waitPoolLoaded(c.t);
  });

  r.def('{string} 在工務單詳情點「放回待認領」', (c) async {
    final ticketNo = await openInHandTicketDetail(c, c.arg(0));
    await c.world.markBeforeAction('把 $ticketNo 放回待認領');
    await scrollToAndTapId(c.t, 'ticket.release-to-pool-button');
    await waitForOutcome(c.t, () async => (await c.world.ticketRow(ticketNo))['task_state'] == 'pool');
  });

  r.def('{string} 在工務單詳情完修，回報結果 {string}，附 {int} 張照片', (c) async {
    final ticketNo = await fillCompletionSheet(c, c.arg(0), c.arg(1), int.parse(c.arg(2)));
    await waitEnabled(c.t, 'completeSheet.submit-button');
    await c.world.markBeforeAction('送出 $ticketNo 的完修回報');
    await tapId(c.t, 'completeSheet.submit-button');
    // 後端收到完修（已完修或直接結案），面板收起、詳情重新載入之後才算送完。
    await waitForOutcome(c.t, () async {
      final state = (await c.world.ticketRow(ticketNo))['task_state'];
      return state != 'doing' && !exists('completeSheet.sheet') && exists('ticket.status-summary-card');
    });
  });

  r.def('{string} 在工務單詳情打開完修回報，選結果 {string}，附 {int} 張照片', (c) async {
    await fillCompletionSheet(c, c.arg(0), c.arg(1), int.parse(c.arg(2)));
  });

  // 結果有三種：成功（從待驗收清單進來的會回清單，其他入口留在詳情、主管動作消失）、
  // 後端回 409（跳出「這張單已被處理」）、離線（跳出離線擋下的對話框）。
  r.def('{string} 在工務單詳情按通過', (c) async {
    requireTicketDetailOpenAs(c.world, c.arg(0));
    await c.world.markBeforeAction('驗收通過');
    await tapId(c.t, managerPassButton);
    await waitForOutcome(c.t, () => !exists(managerPassButton));
  });

  r.def('{string} 在工務單詳情按不通過，寫下原因 {string} 並送出', (c) async {
    final reason = c.arg(1);
    if (reason.trim().isEmpty) {
      throw ArgumentError('這句的原因不能是空白；原因留空的案例請用「打開不通過面板，不寫原因」');
    }
    await openFailSheet(c, c.arg(0));
    await enterTextById(c.t, managerFailReasonField, reason);
    await waitEnabled(c.t, managerFailSubmitButton);
    await c.world.markBeforeAction('送出驗收不通過');
    await tapId(c.t, managerFailSubmitButton);
    await waitForOutcome(c.t, () => exists(managerResultCard));
  });

  r.def('{string} 在工務單詳情打開不通過面板，不寫原因', (c) async {
    await openFailSheet(c, c.arg(0));
  });

  r.def('{string} 從驗收結果卡回到待驗收清單', (c) async {
    final who = c.world.staff(c.arg(0));
    if (!sameId(c.world.loggedIn?['id'], who['id'])) {
      throw StateError('畫面上登入的不是「${c.arg(0)}」——劇本是否漏了讓該主管送出驗收不通過、停在結果卡的那一句？');
    }
    await waitOnScreen(c.t, managerResultCard);
    await tapUntilVisible(c.t, managerResultBackButton, 'manager.queue');
  });

  r.def('{string} 在工務首頁點「開工單」，填寫以下資訊並送出：', (c) async {
    final rows = c.table;
    if (rows.length != 1) throw ArgumentError('「開工單」一次只開一張，資料表應恰有 1 列資料，收到 ${rows.length}');
    final row = rows.single;
    final who = c.world.staff(c.arg(0));
    final location = cell(row, '房間或公共區域') ?? publicAreaRoomNo;
    final publicArea = location == publicAreaRoomNo;
    final category = lookup(categoryKeyByLabel, requireCell(row, '類別'), '工務單類別');
    final photoCount = intCell(row, '照片張數') ?? (throw ArgumentError('資料表缺少必填欄位「照片張數」：$row'));
    final whoLabel = cell(row, '處理人');
    if (whoLabel != null && !publicArea) {
      throw ArgumentError('「處理人」只有公共區域的單可以選；客房的單一律由開單的人自己處理');
    }

    await c.world.openHome(c.t, who);
    await tapUntilVisible(c.t, 'engHome.create-ticket-fab', 'repair.create-sheet');
    if (publicArea) {
      await tapId(c.t, 'repair.public-area-toggle');
    } else {
      await tapId(c.t, 'repair.room-type-toggle');
      await enterTextById(c.t, 'repair.room-field', location);
    }
    await scrollToAndTapId(c.t, 'repair.category.$category.chip');
    await addPhotos(c.t, repairPhotoPrefix, photoCount, uploadsOnAdd: true);
    if (whoLabel != null) {
      await scrollToAndTapId(c.t, lookup(whoSegmentByLabel, whoLabel, '處理人'));
    }
    c.world.bag[createdTicketKey] = (
      location: location,
      category: category,
      photoCount: photoCount,
      toPool: whoLabel == '放進待認領',
    );

    // 客房要等 GET /rooms 回來、房號換得到房間 id，送出鈕才會啟用。
    await waitEnabled(c.t, 'repair.submit-button');
    await c.world.markBeforeAction('開工單');
    await tapId(c.t, 'repair.submit-button');
    await waitForOutcome(c.t, () => onScreen('ticket.screen') || exists('repair.create-failure-note'));
  });
}
