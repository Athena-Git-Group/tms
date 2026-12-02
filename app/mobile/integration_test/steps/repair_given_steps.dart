// 「工務單」模組的 Given：對應 specs/truth/features/ios-app/工務單/dsl.md「Given 句型」的每一列。
import 'package:flutter_test/flutter_test.dart';

import '../support/app_hooks.dart';
import '../support/backend.dart';
import '../support/finders.dart';
import '../support/step_registry.dart';
import '../support/world.dart';
import 'repair_support.dart';

/// 「剛送出驗收不通過，結果卡停在畫面上」沒有寫原因時用的預設原因（dsl.md 的預設參數）。
const _defaultVerifyFailReason = '刷卡仍偶爾無反應';

void registerRepairGivenSteps(StepRegistry r) {
  // 只撥手機（與相機拍攝）的時間，不動後端時鐘：這一句給照片浮水印用，日期可能不是今天，
  // 後端時鐘跟著撥到別天的話，今天的任務就不在首頁上了。
  r.def('裝置時間是 {string}', (c) async {
    final match = RegExp(r'^(\d{1,2})/(\d{1,2})\s+(\d{1,2}):(\d{2})$').firstMatch(c.arg(0).trim());
    if (match == null) throw ArgumentError('裝置時間的格式須為 MM/DD HH:mm，實際=${c.arg(0)}');
    int part(int group) => int.parse(match.group(group)!);
    AppHooks.setDeviceClock(isoWithOffset(DateTime(DateTime.now().year, part(1), part(2), part(3), part(4))));
    await c.t.pump();
  });

  r.def('{string} 在 {string} 的報修畫面選了類別 {string}，附了 {int} 張照片', (c) async {
    await openRepairSheet(c, c.arg(0), c.arg(1));
    await chooseRepairCategory(c.t, c.arg(2));
    await addPhotos(c.t, repairPhotoPrefix, int.parse(c.arg(3)), uploadsOnAdd: false);
    await expectNoTicketReceived(c, '這句只準備報修面板，還沒按送出');
  });

  r.def('第 {int} 張照片的上傳會失敗', (c) async {
    AppHooks.failUploadAt(int.parse(c.arg(0)));
  });

  r.def(r'^"([^"]+)" 的手機有 (\d+) 張待送出的 (\S+) 冷氣工務單$', (c) async {
    final count = int.parse(c.arg(1));
    if (count != 1) {
      throw StateError('這一句一次只押得出 1 張待送出的工務單，劇本要求 $count 張。'
          '第一張送出之後手機已經離線，第二張連報修面板都打不開');
    }
    await openRepairSheet(c, c.arg(0), c.arg(2));
    await chooseRepairCategory(c.t, '冷氣');
    await addPhoto(c.t, repairPhotoPrefix, uploadsOnAdd: false);
    await c.world.goOffline(c.t);
    final pendingBefore = AppHooks.pendingSyncCount;
    await tapId(c.t, 'repair.submit-button');
    await eventually(c.t, () => AppHooks.pendingSyncCount, pendingBefore + 1,
        reason: '離線送出的工務單應留在手機的待送出佇列（送出前 $pendingBefore 筆）');
    await expectNoTicketReceived(c, '離線送出的單只會留在手機的待送出佇列');
  });

  // 開單請求送到後端、後端處理完之後才把回應丟掉，App 會用同一把 Idempotency-Key 重送。
  r.def('恢復連線後的前 {int} 次送出會因網路不穩而重送', (c) async {
    AppHooks.dropWriteResponses(int.parse(c.arg(0)), pathPrefix: '/repair-tickets');
  });

  r.def('後端已有 {string} 報的 {string} 冷氣工務單 {string}，狀態為 {string}', (c) async {
    final reporter = c.world.staff(c.arg(0));
    final ticketNo = c.arg(2);
    final state = await term('repairTicketState', c.arg(3));
    await backend('createRepairTicket', [
      ticketNo,
      c.arg(1),
      categoryKeyByLabel['冷氣'],
      state,
      reporter,
      state == 'pool' ? null : c.world.onlyEngineer(),
      null,
      false,
    ]);
    expect((await ticketRowByNo(ticketNo))['state'], state, reason: '後端應已有「$ticketNo」，狀態 $state');
  });

  r.def('{string} 今天是 VIP 房，住客 {string} 入住', (c) async {
    await backend('insertTodayReservation', [c.arg(0), c.arg(1), true]);
  });

  r.def('{string} 已將 {string} 降級為一般件，原因為 {string}', (c) async {
    final manager = c.world.staff(c.arg(0));
    final ticketNo = c.arg(1);
    final reason = c.arg(2);
    final ticket = await c.world.ticketRow(ticketNo);
    await backend('downgradeRepairTicketUrgency', [ticket['task_id'], manager, reason]);
    final after = await ticketRowByNo(ticketNo);
    expect(after['is_urgent'], isFalse, reason: '降級後「$ticketNo」在後端應是一般件');
    expect(after['urgent_downgrade_reason'], reason, reason: '降級後「$ticketNo」在後端應記下降級原因');
  });

  r.def('{string} 手上有 {int} 張維修中的工務單，今天已完修 {int} 張，其中 {int} 張是急件', (c) async {
    final engineer = c.world.staff(c.arg(0));
    final inHand = int.parse(c.arg(1));
    final doneToday = int.parse(c.arg(2));
    final urgent = int.parse(c.arg(3));
    if (urgent > inHand) throw ArgumentError('急件數不能超過手上張數（維修中）：$urgent > $inHand');

    Future<void> create(String state, bool isUrgent) async {
      final serial = await backend('allocateNextRepairTicketNo') as int;
      final ticketNo = 'W-${serial.toString().padLeft(4, '0')}';
      await backend('createRepairTicket', [ticketNo, 'ENG-$ticketNo', 'other', state, engineer, engineer, null, isUrgent]);
    }

    for (var i = 0; i < doneToday; i++) {
      await create('done', false);
    }
    // 一次只能做一張：第一張維修中，其餘待開始；兩種都算在「手上」。
    for (var i = 0; i < inHand; i++) {
      await create(i == 0 ? 'doing' : 'accepted', i < urgent);
    }
  });

  r.def('{string} 已在 App 打開工務待認領', (c) async {
    await ensureOnEngineeringPool(c, c.world.staff(c.arg(0)));
  });

  r.def('{string} 已在 App 打開 {string} 的工務單詳情', (c) async {
    await openTicketDetailAs(c, c.world.staff(c.arg(0)), c.arg(1));
  });

  r.def('{string} 剛被 {string} 驗收，{string} 的畫面還沒更新', (c) async {
    final ticketNo = c.arg(0);
    final other = c.world.staff(c.arg(1));
    requireTicketDetailOpenAs(c.world, c.arg(2));
    final ticket = await c.world.ticketRow(ticketNo);
    await backend('verifyRepairTicket', [ticket['task_id'], other, 'passed', null]);
    final after = await ticketRowByNo(ticketNo);
    expect(after['state'], 'closed', reason: '「$ticketNo」被「${c.arg(1)}」驗收後，後端應已結案');
    expect(sameId(after['verified_by'], other['id']), isTrue, reason: '「$ticketNo」的驗收人應是「${c.arg(1)}」');
    await _expectStillAwaitingVerification(c, c.arg(2));
  });

  r.def('{string} 剛被 {string} 以原因 {string} 判定驗收不通過，{string} 的畫面還沒更新', (c) async {
    final ticketNo = c.arg(0);
    final other = c.world.staff(c.arg(1));
    final reason = c.arg(2);
    requireTicketDetailOpenAs(c.world, c.arg(3));
    final ticket = await c.world.ticketRow(ticketNo);
    await backend('verifyRepairTicket', [ticket['task_id'], other, 'failed', reason]);
    final after = await ticketRowByNo(ticketNo);
    expect(after['state'], anyOf('accepted', 'pool'), reason: '「$ticketNo」被判不通過後，後端應已退回重修（待開始或工務待認領）');
    expect(after['last_verify_failed_reason'], reason, reason: '「$ticketNo」最近一次不通過的原因');
    expect(sameId(after['last_verify_failed_by'], other['id']), isTrue, reason: '「$ticketNo」最近一次不通過的判定人應是「${c.arg(1)}」');
    await _expectStillAwaitingVerification(c, c.arg(3));
  });

  // 後端時鐘撥到今天、所有班別時段之外的時刻，手機時間跟著撥到同一刻。
  r.def('{string} 今天的班已經結束', (c) async {
    c.world.staff(c.arg(0));
    final moment = await backend('setBackendClockOutsideAllShifts') as String;
    AppHooks.setDeviceClock(isoWithOffset(DateTime.parse(moment)));
    await c.t.pump();
  });

  r.def('{string} 剛送出 {string} 的驗收不通過，結果卡停在畫面上', (c) async {
    final manager = c.world.staff(c.arg(0));
    final ticketNo = c.arg(1);
    final state = (await c.world.ticketRow(ticketNo))['task_state'];
    if (state != 'done') throw StateError('「$ticketNo」要是已完修才在待驗收清單上，實際狀態=$state');
    await openTicketDetailAs(c, manager, ticketNo);
    await openFailSheet(c, c.arg(0));
    await enterTextById(c.t, managerFailReasonField, _defaultVerifyFailReason);
    await waitEnabled(c.t, managerFailSubmitButton);
    await c.world.markBeforeAction('送出 $ticketNo 的驗收不通過');
    await tapId(c.t, managerFailSubmitButton);
    await waitOnScreen(c.t, managerResultCard, timeout: submitTimeout);
    await eventuallyAsync(c.t, () async => (await c.world.ticketRow(ticketNo))['task_state'], anyOf('accepted', 'pool'),
        reason: '「$ticketNo」驗收不通過送出後應退回重修（待開始或工務待認領）');
  });

  // 不經 App：App 這一側不重取列表，撞單要的就是員工手上那份已經過時的列表。
  r.def('{string} 已搶先認領 {string}', (c) async {
    final claimer = c.world.staff(c.arg(0));
    final ticketNo = c.arg(1);
    final ticket = await c.world.ticketRow(ticketNo);
    await backend('postTaskAction', [ticket['task_id'], 'claim', claimer]);
    final after = await ticketRowByNo(ticketNo);
    expect(after['state'], 'accepted', reason: '「$ticketNo」被「${c.arg(0)}」認領後應是已接單');
    expect(sameId(after['assignee_id'], claimer['id']), isTrue, reason: '「$ticketNo」的處理人應是「${c.arg(0)}」');
  });
}

/// 別的主管在背後處理完之後，畫面開著的這位看到的仍是已完修、等主管驗收的詳情（通過與不通過都還在）。
Future<void> _expectStillAwaitingVerification(StepContext c, String managerName) async {
  await c.t.pump(const Duration(milliseconds: 300));
  expect(exists(managerPassButton) && exists(managerFailButton), isTrue,
      reason: '「$managerName」的畫面不該自己更新：應仍是已完修、等主管驗收的詳情');
}
