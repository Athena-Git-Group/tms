// 跨模組共用的步驟。每一句對應 specs/truth/features/ios-app/dsl.md 的一列，
// 語意以那一列的「App 實作語意」為準。
//
// 測試跟 App 在同一個行程：按下按鈕後 App 的請求還在路上，步驟就會往下走。所以
// When 會等到這次操作有了結果（後端狀態落地，或畫面跳出被擋下的對話框）才結束，
// Then 查後端時一律等到符合為止，不假設請求已經送完。
import 'package:flutter_test/flutter_test.dart';
import 'package:tms_staff_app/core/widgets/tms_repair_ticket_row.dart';
import 'package:tms_staff_app/core/widgets/tms_task_row.dart';
import 'package:tms_staff_app/features/manager/pool_dept_preference.dart';

import '../support/app_hooks.dart';
import '../support/backend.dart';
import '../support/finders.dart';
import '../support/step_registry.dart';
import '../support/world.dart';

void registerCommonSteps(StepRegistry r) {
  _registerGiven(r);
  _registerWhen(r);
  _registerThen(r);
}

// ───────────────────────── Given ─────────────────────────

void _registerGiven(StepRegistry r) {
  r.def('飯店有以下員工：', (c) async {
    for (final row in c.table) {
      await c.world.seedStaff(
        requireCell(row, '姓名'),
        requireCell(row, '部門'),
        roleChinese: cell(row, '角色'),
        floor: intCell(row, '負責樓層'),
        shiftEnd: cell(row, '班次結束'),
        stateChinese: cell(row, '狀態'),
      );
    }
  });

  // 只建後端資料。以這位員工登入 App 留給劇本裡他的第一個操作句：那時才知道操作者是誰，
  // 操作者是別人（主管看他清好的房）時也就不會換登入者。
  r.def('{string} 名下有以下任務：', (c) async {
    await c.world.seedTasks(c.arg(0), c.table);
  });

  r.def('已有以下工務單：', (c) async {
    await c.world.seedRepairTickets(c.table);
  });

  r.def('現在時間是 {string}', (c) async {
    await c.world.setClockToday(c.arg(0));
    await c.t.pump();
  });

  r.def('手機目前離線', (c) async {
    await c.world.goOffline(c.t);
  });

  r.def('{string} 上次在待認領停在 {string}', (c) async {
    final manager = c.world.staff(c.arg(0));
    if (!World.isManager(manager)) {
      throw ArgumentError('只有主管的待認領會記部門，「${c.arg(0)}」的角色是 ${manager['role']}');
    }
    final dept = await term('dept', c.arg(1));
    if (!PoolDeptPreference.isPoolDept(dept)) {
      throw ArgumentError('待認領只有房務、工務兩池，收到：${c.arg(1)}');
    }
    await AppHooks.writePreference(PoolDeptPreference.key, dept);
    await c.world.restartApp(c.t);
    // 登入後停在主管首頁，還沒切到待認領。
    await c.world.ensureLoggedInAs(c.t, manager);
  });

  r.def('房務待認領有以下任務：', (c) async {
    for (final row in c.table) {
      await c.world.seedHousekeepingPoolTask(row);
    }
  });

  r.def('{string} 已在 App 打開待認領', (c) async {
    await c.world.ensureOnPool(c.t, c.world.staff(c.arg(0)));
  });
}

// ───────────────────────── When ─────────────────────────

void _registerWhen(StepRegistry r) {
  r.def('{string} 在 App 打開首頁', (c) async {
    await c.world.openHome(c.t, c.world.staff(c.arg(0)));
  });

  r.def('{string} 在 App 開始 {string}', (c) async {
    final roomNo = c.arg(1);
    await c.world.ensureOnTaskDetail(c.t, c.world.staff(c.arg(0)), roomNo);
    await c.world.markBeforeAction('開始 $roomNo');
    await tapId(c.t, 'task.primary-button');
    await _waitForOutcome(c.t, () async => (await c.world.taskRowByRoomNo(roomNo))['state'] == 'doing');
  });

  r.def('{string} 在 App 打開 {string} 的任務頁', (c) async {
    await c.world.ensureOnTaskDetail(c.t, c.world.staff(c.arg(0)), c.arg(1));
  });

  r.def('{string} 在 App 完成 {string}', (c) async {
    final roomNo = c.arg(1);
    await c.world.ensureOnTaskDetail(c.t, c.world.staff(c.arg(0)), roomNo);
    await c.world.markBeforeAction('完成 $roomNo');
    final pendingBefore = AppHooks.pendingSyncCount;
    await tapId(c.t, 'task.primary-button');
    // 離線時完成會押進手機的待送出佇列，後端不會變；線上則等後端轉成 done 或 inspected。
    await _waitForOutcome(c.t, () async {
      if (AppHooks.pendingSyncCount > pendingBefore) return true;
      final state = (await c.world.taskRowByRoomNo(roomNo))['state'];
      return state == 'done' || state == 'inspected';
    });
  });

  r.def('{string} 的手機恢復連線', (c) async {
    c.world.staff(c.arg(0));
    await c.world.markBeforeAction('恢復連線');
    await c.world.goOnline(c.t);
    await c.world.waitForPendingSyncDrained(c.t);
    await c.t.pump(const Duration(milliseconds: 200));
  });

  // 劇本前面的句子已經把這個人帶到工務待認領（工務員工的待認領，或主管切到工務那一池）。
  r.def('{string} 在 App 認領 {string}', (c) async {
    final who = c.world.staff(c.arg(0));
    final ticketNo = c.arg(1);
    await c.world.waitPoolLoaded(c.t);
    await c.world.markBeforeAction('認領 $ticketNo');
    await scrollToAndTapId(c.t, 'engPool.item.$ticketNo.claim-button');
    await _waitForOutcome(c.t, () async {
      final rows = await queryRows(
        'SELECT t.assignee_id FROM repair_tickets rt '
        'JOIN tasks t ON t.tenant_id = rt.tenant_id AND t.id = rt.task_id '
        'WHERE rt.tenant_id = ? AND rt.ticket_no = ?',
        [await tenantId(), ticketNo],
      );
      return rows.length == 1 && rows.single['assignee_id'] == who['id'];
    });
  });
}

/// 會在操作被擋下時跳出來的對話框：共用的三種，加上工務認領撞單。
const _outcomeAlertIds = [...blockingAlertIds, 'engPool.claim-conflict-alert'];

/// 按下按鈕之後，等這次操作有結果：[landed]（後端或手機佇列已經反映這次操作）成立，
/// 或畫面跳出被擋下的對話框。等不到不在這裡報錯，交給後面的 Then 說清楚哪裡不對。
Future<void> _waitForOutcome(WidgetTester t, Future<bool> Function() landed) async {
  final deadline = DateTime.now().add(screenTimeout);
  while (DateTime.now().isBefore(deadline)) {
    await t.pump(const Duration(milliseconds: 100));
    if (_outcomeAlertIds.any(exists)) break;
    if (await landed()) break;
  }
  // 讓畫面跟上剛拿到的回應。
  await t.pump(const Duration(milliseconds: 200));
}

// ───────────────────────── Then ─────────────────────────

/// 這幾種對話框代表「送出被擋下或被後端拒絕」，後端不該被改動。
/// `celebrate.reassigned-alert` 是導頁時發現單被改派，不是被拒的送出，不在這裡。
const _rejectionAlertIds = ['task.busy-alert', 'system.offline-blocked-alert'];

const _queueKeys = {'待查房清單': 'inspection', '待驗收清單': 'verify'};

final _ticketNoPattern = RegExp(r'^W-\d{4}$');

void _registerThen(StepRegistry r) {
  r.def('畫面提示 {string}', (c) async {
    final message = c.arg(0);
    await waitForText(c.t, message);
    final rejected = _rejectionAlertIds.any((id) => exists(id) && semanticsOf(c.t, id).label.contains(message));
    final before = c.world.beforeAction;
    if (rejected && before != null) {
      await c.world.expectBackendUnchangedSince(before.unitStates, '「${before.action}」被擋下（畫面提示「$message」）');
    }
    await c.world.dismissBlockingAlerts(c.t);
  });

  r.def('{string} 在 App 顯示為 {string}', (c) async {
    if (_ticketNoPattern.hasMatch(c.arg(0))) {
      await _ticketShownAs(c, c.arg(0), c.arg(1));
    } else {
      await _taskShownAs(c, c.arg(0), c.arg(1));
    }
  });

  r.def('這次操作沒有留在手機上等補送', (c) async {
    final baseline = c.world.requireOfflineBaseline();
    final before = baseline.pendingCount;
    // 被擋下的動作如果偷偷進了佇列，會在按下之後不久出現；觀察一段時間再下結論。
    const observe = Duration(seconds: 4);
    final deadline = DateTime.now().add(observe);
    while (AppHooks.pendingSyncCount == before && DateTime.now().isBefore(deadline)) {
      await c.t.pump(const Duration(milliseconds: 200));
    }
    expect(AppHooks.pendingSyncCount, before,
        reason: '這次操作被擋在送出之前，本機待送出佇列的筆數就不該變（操作前 $before 筆）');
    // 畫面上的離線列要說同一件事。目前這一頁沒有離線列時（不是每一頁都放），以上面的佇列筆數為準。
    const countId = 'system.offline-bar.pending-count';
    if (exists(countId)) {
      expect(int.tryParse(semanticsOf(c.t, countId).label.trim()), before,
          reason: '離線列的待同步筆數（$countId）應與操作前相同');
    }
    await c.world.expectBackendUnchangedSince(baseline.unitStates, '這次操作被擋在送出之前');
  });

  r.def('後端沒有對 {string} 送出任何推播', (c) async {
    final who = c.world.staff(c.arg(0));
    // 推播是後端處理完請求才寫出去的；先讓可能還在路上的請求跑完，再確認真的一筆都沒有。
    await c.t.pump(const Duration(seconds: 1));
    final titles = await c.world.pushTitlesSentTo(who);
    expect(titles, isEmpty, reason: '後端對「${c.arg(0)}」送出了 ${titles.length} 筆推播，這個劇本不該有任何一筆');
  });

  r.def('後端已對 {string} 送出推播 {string}', (c) async {
    final who = c.world.staff(c.arg(0));
    final title = c.arg(1);
    var titles = <String>[];
    await eventuallyAsync(c.t, () async {
      titles = await c.world.pushTitlesSentTo(who);
      return titles.where((sent) => sent == title).length;
    }, greaterThanOrEqualTo(1), reason: '後端沒有對「${c.arg(0)}」送出標題為「$title」的推播');
    // 同一事件只該有一筆：再等一下，確認沒有第二筆跟著出來。
    await c.t.pump(const Duration(milliseconds: 500));
    titles = await c.world.pushTitlesSentTo(who);
    expect(titles.where((sent) => sent == title).length, 1,
        reason: '後端對「${c.arg(0)}」送出標題為「$title」的推播應剛好一筆，實際送出的標題：$titles');
  });

  r.def('後端 {string} 的房況為 {string}', (c) async {
    final expected = await term('hkState', c.arg(1));
    await eventuallyAsync(c.t, () async => await backend('roomHkState', [c.arg(0)]), expected,
        reason: '「${c.arg(0)}」的後端房況應為 $expected（${c.arg(1)}）');
  });

  r.def('畫面回到 {string}，{string} 不在清單上', (c) async {
    final queueKey = _queueKey(c.arg(0));
    final unit = c.arg(1);
    await _expectOnQueueWithout(c, queueKey, unit);
    final count = await _expectQueueConsistentWithout(c, queueKey, unit);
    final before = c.world.queueCountBefore(queueKey);
    if (before != null) {
      expect(count, before - 1, reason: '「${c.arg(0)}」的張數應比操作前少 1：操作前 $before，現在 getManagerQueues 回 $count');
    }
    await _expectHomeTileShows(c, queueKey, count);
  });

  r.def('畫面顯示 {string}，並回到 {string}，{string} 不在清單上', (c) async {
    final message = c.arg(0);
    final queueKey = _queueKey(c.arg(1));
    final unit = c.arg(2);
    const alertId = 'manager.conflict-alert';
    await waitFor(c.t, alertId);
    expect(semanticsOf(c.t, alertId).label, contains(message), reason: '$alertId 應顯示「$message」');
    await tapText(c.t, '知道了', withinId: alertId);
    await waitGone(c.t, alertId);

    // 不通過面板開著時收到衝突，面板要一起收起。
    await waitGone(c.t, 'managerTicket.fail-sheet.reason-field');
    await _expectOnQueueWithout(c, queueKey, unit);
    final count = await _expectQueueConsistentWithout(c, queueKey, unit);
    await _expectProcessedExactlyOnce(c, queueKey, unit);
    await _expectHomeTileShows(c, queueKey, count);
  });

  r.def(r'^「我名下的單」依序列出 (.+)，卡片與房務首頁的任務卡一致$', (c) async {
    final viewer = c.world.requireLoggedIn();
    final expected = [for (final roomNo in c.arg(0).split('、')) roomNo.trim()];
    List<Map<String, dynamic>> tasks = [];
    await eventuallyAsync(c.t, () async {
      tasks = ((await c.world.myToday(viewer))['todayTasks'] as List? ?? const []).cast<Map<String, dynamic>>();
      return [for (final task in tasks) task['roomNo']];
    }, expected, reason: '後端 GET /me/today 的 todayTasks 順序與劇本不符');

    const mineId = 'manager.home.mine';
    await waitFor(c.t, mineId);
    for (final roomNo in expected) {
      await waitFor(c.t, 'home.task.$roomNo.card');
    }
    final cardPattern = RegExp(r'^home\.task\.([^.]+)\.card$');
    await eventually(c.t, () => [for (final m in idsMatching(c.t, cardPattern)) m.group(1)], expected,
        reason: '「我名下的單」的任務卡順序與劇本不符');

    // 卡片就是房務首頁那個任務卡元件，而且綁的是後端這一筆的內容與狀態。
    final rows = find.descendant(of: byId(mineId), matching: find.byType(TmsTaskRow));
    final shown = {for (final e in rows.evaluate()) (e.widget as TmsTaskRow).task.roomNo: (e.widget as TmsTaskRow).task};
    for (final task in tasks) {
      final roomNo = task['roomNo'] as String;
      final card = shown[roomNo] ?? fail('「我名下的單」裡 $roomNo 不是房務首頁的任務卡元件');
      expect(semanticsOf(c.t, 'home.task.$roomNo.card').label, '$roomNo ${task['title']}',
          reason: '「我名下的單」裡 $roomNo 那張卡與房務首頁的任務卡不一致');
      expect(card.title, task['title'], reason: '$roomNo 任務卡的內容與 getMyToday 不一致');
      expect(card.state, task['state'], reason: '$roomNo 任務卡的狀態與 getMyToday 不一致');
    }
  });

  r.def('「我名下的單」列出 {string}，卡片與工務首頁的工務單卡一致', (c) async {
    final viewer = c.world.requireLoggedIn();
    final ticketNo = c.arg(0);
    Map<String, dynamic>? ticket;
    await eventuallyAsync(c.t, () async {
      final summary = (await c.world.myToday(viewer))['engineeringSummary'] as Map<String, dynamic>?;
      final tickets = (summary?['tickets'] as List? ?? const []).cast<Map<String, dynamic>>();
      ticket = tickets.where((t) => t['ticketNo'] == ticketNo).firstOrNull;
      return [for (final t in tickets) t['ticketNo']];
    }, contains(ticketNo), reason: '後端 GET /me/today 的 engineeringSummary.tickets 沒有「$ticketNo」');
    final found = ticket!;

    const mineId = 'manager.home.mine';
    final cardId = 'engHome.in-hand.$ticketNo.card';
    await waitFor(c.t, mineId);
    await waitFor(c.t, cardId);
    final rows = find.descendant(of: byId(mineId), matching: find.byType(TmsRepairTicketRow));
    expect(
      rows.evaluate().where((e) => (e.widget as TmsRepairTicketRow).ticket.ticketNo == ticketNo),
      hasLength(1),
      reason: '「我名下的單」裡 $ticketNo 不是工務首頁的工務單卡元件',
    );

    final state = found['state'] as String;
    final status = const {'accepted': '待開始', 'doing': '維修中', 'paused': '已暫停', 'done': '已完修'}[state] ??
        fail('「$ticketNo」在後端是 $state，不是工務首頁手上會有的狀態');
    final place = found['isPublicArea'] == true || found['roomNo'] == null ? publicAreaRoomNo : found['roomNo'] as String;
    final seen = '${semanticsOf(c.t, cardId).label}\n${textsUnder(cardId).join('\n')}';
    for (final text in [
      ticketNo,
      place,
      found['title'] as String? ?? '',
      status,
      if (found['isUrgent'] == true) '急件',
      if (found['verificationReturnReason'] != null) '驗收退回',
    ]) {
      expect(seen, contains(text), reason: '「我名下的單」裡 $ticketNo 那張卡應與工務首頁的工務單卡一致，看得到「$text」');
    }
  });
}

// ───────────────────────── 「在 App 顯示為」：房務任務 ─────────────────────────

/// 任務頁上代表某個狀態的元素：[id] 要存在；[title] 是 `<id>.title` 的文字；[step] 是步驟條目前停的那一格。
typedef _TaskPageEvidence = ({String id, String? title, String? step});

const Map<String, _TaskPageEvidence> _taskPageEvidence = {
  '待開始': (id: 'task.step-track', title: null, step: '已接'),
  '退回重做': (id: 'task.status-row.return-info', title: null, step: '已接'),
  '進行中': (id: 'task.step-track', title: null, step: '進行中'),
  '已延後': (id: 'task.status-row.hold-reason', title: null, step: '已接'),
  '已中斷': (id: 'task.status-row.hold-reason', title: null, step: '進行中'),
  '待查房': (id: 'task.status-row.awaiting-inspection', title: '等主管查房', step: '完成'),
  '已送達': (id: 'task.status-row.awaiting-inspection', title: '已送達', step: '送達'),
  '查房通過': (id: 'task.status-row.finished', title: '查房通過', step: null),
  '完成 · 免查房': (id: 'task.status-row.finished', title: '完成 · 免查房', step: null),
  '已取消': (id: 'task.status-row.cancelled', title: '這單已取消', step: null),
};

/// 查房結果畫面對每個狀態的說法。
const _inspectionResultText = {
  '查房通過': ['查房通過'],
  '待開始': ['退回重做', '名下'],
  '待認領': ['退回重做', '房務待認領'],
};

Future<void> _taskShownAs(StepContext c, String roomNo, String state) async {
  final t = c.t;
  final viewer = c.world.requireLoggedIn();
  await _expectBackendTaskState(c, roomNo, state, wait: true);

  if (World.isManager(viewer)) {
    await _managerSeesTaskAs(c, viewer, roomNo, state);
  } else {
    final evidence = _taskPageEvidence[state] ?? (throw ArgumentError('找不到「$state」在任務頁狀態呈現對照表中的寫法'));
    Future<void> expectEvidence(String when) async {
      await waitFor(t, evidence.id);
      if (evidence.title case final title?) {
        await eventually(t, () => labelNow(t, '${evidence.id}.title'), title, reason: '$when「$roomNo」的狀態列標題不符');
      }
      if (evidence.step case final step?) {
        await eventually(t, () => labelNow(t, 'task.step-track'), step,
            reason: '$when「$roomNo」的步驟條不符：狀態「$state」應該停在「$step」');
      }
    }

    await c.world.dismissBlockingAlerts(t);
    // 完成畫面蓋著任務頁，或畫面不在這間房的任務頁時，從首頁的任務卡重新進去。
    var enteredFresh = false;
    if (exists('celebrate.screen') || !c.world.onTaskDetail(roomNo)) {
      await c.world.ensureOnHome(t, viewer);
      await c.world.ensureOnTaskDetail(t, viewer, roomNo);
      enteredFresh = true;
    }
    await expectEvidence('');

    // 重新進入畫面後仍一致。離線時 App 不會重新向後端取任務，面板蓋著任務頁時退不出去，這兩種情況不重進。
    if (!enteredFresh && !AppHooks.isOffline && onScreen('nav.back-button')) {
      await c.world.ensureOnHome(t, viewer);
      await c.world.ensureOnTaskDetail(t, viewer, roomNo);
      await expectEvidence('重新進入任務頁後，');
    }
  }
  // 畫面確認完再對一次後端：晚到的請求不該在這段時間把狀態改掉。
  await _expectBackendTaskState(c, roomNo, state, wait: false);
}


Future<void> _expectBackendTaskState(StepContext c, String roomNo, String state, {required bool wait}) async {
  final expected = await term('taskState', state);
  Future<Object?> read() async => (await c.world.taskRowByRoomNo(roomNo))['state'];
  final reason = '「$roomNo」的後端狀態應為 $expected（$state）';
  if (wait) {
    await eventuallyAsync(c.t, read, expected, reason: reason);
  } else {
    expect(await read(), expected, reason: reason);
  }
  final row = await c.world.taskRowByRoomNo(roomNo);
  final inspection = const {'查房通過': 'passed', '完成 · 免查房': 'waived'}[state];
  if (inspection != null) {
    expect(row['inspection'], inspection, reason: '「$roomNo」的後端查房結果不符');
  }
  final cleaning = const {'待查房': true, '已送達': false}[state];
  if (cleaning != null) {
    expect(row['type'] == 'cleaning', cleaning, reason: '「$roomNo」的任務類別（${row['type']}）與狀態用語「$state」不搭');
  }
}

/// 主管沒有別人那張單的任務頁：結果畫面還開著看結果畫面，查房畫面還開著（送出被拒）看查房畫面，
/// 其他時候到待查房清單確認。
Future<void> _managerSeesTaskAs(StepContext c, Staff manager, String roomNo, String state) async {
  final t = c.t;
  if (exists('inspect.result')) {
    final expected = _inspectionResultText[state] ?? fail('查房結果畫面不會出現狀態「$state」的單「$roomNo」');
    await eventually(t, () => labelNow(t, 'inspect.result') ?? '', allOf([contains(roomNo), ...expected.map(contains)]),
        reason: '「$roomNo」的查房結果畫面說法不符');
    return;
  }
  if (exists('inspect')) {
    expect(state, '待查房', reason: '主管還停在「$roomNo」的查房畫面，但預期狀態是「$state」');
    return;
  }
  await c.world.ensureOnManagerQueue(t, manager, 'inspection');
  final rowId = 'manager.queue.row.$roomNo';
  if (state == '待查房') {
    await waitFor(t, rowId);
  } else {
    await waitGone(t, rowId);
  }
}

// ───────────────────────── 「在 App 顯示為」：工務單 ─────────────────────────

const _ticketStatusText = {
  '待認領': '等工務接單',
  '待開始': '已接單',
  '已接單': '已接單',
  '維修中': '維修中',
  '已完修': '已完修',
  '已結案': '已結案',
  '退回重修': '退回重修',
};

Future<void> _ticketShownAs(StepContext c, String ticketNo, String state) async {
  final t = c.t;
  final expectedState = await term('repairTicketState', state);
  Future<Object?> readState() async => (await c.world.ticketRow(ticketNo))['task_state'];
  final reason = '「$ticketNo」的後端狀態應為 $expectedState（$state）';
  await eventuallyAsync(t, readState, expectedState, reason: reason);
  final row = await c.world.ticketRow(ticketNo);

  await c.world.dismissBlockingAlerts(t);
  final viewer = c.world.requireLoggedIn();
  final manager = World.isManager(viewer);
  if (manager) {
    // 主管一律從首頁重新打開這張單的詳情，確認重新進入後看到的也是這個狀態。
    await c.world.openTicketDetail(t, viewer, ticketNo);
  }
  await waitFor(t, 'ticket.screen');

  final String expectedText;
  if (!manager && !World.isEngineering(viewer) && state == '已完修') {
    // 報修的房務員工看到的說法。
    expectedText = '已修好 · 等主管驗收';
  } else if (row['last_verify_failed_at'] != null && const ['待開始', '已接單', '維修中'].contains(state)) {
    expectedText = _ticketStatusText['退回重修']!;
  } else if (manager && state == '已完修') {
    expectedText = '已完修 · 等主管驗收';
  } else {
    expectedText = _ticketStatusText[state] ?? (throw ArgumentError('找不到「$state」在工務單詳情狀態呈現對照表中的寫法'));
  }
  const summaryId = 'ticket.status-summary-card';
  await eventually(
    t,
    () => labelNow(t, summaryId) ?? '',
    manager && state == '已結案' ? startsWith(expectedText) : contains(expectedText),
    reason: '「$ticketNo」的工務單詳情狀態列不符',
  );
  expect(await readState(), expectedState, reason: reason);
}

// ───────────────────────── 主管清單 ─────────────────────────

String _queueKey(String chinese) =>
    _queueKeys[chinese] ?? (throw ArgumentError('清單只接受 ${_queueKeys.keys.toList()}，拿到：$chinese'));

/// 目前畫面是主管的這一類清單（導覽列標題相符），而且 [unit] 不在列上。
Future<void> _expectOnQueueWithout(StepContext c, String queueKey, String unit) async {
  await waitFor(c.t, 'manager.queue');
  await eventually(c.t, () => c.world.onManagerQueue(queueKey), isTrue,
      reason: '畫面應回到標題為「${managerQueueTitles[queueKey]}」的清單');
  await waitGone(c.t, 'manager.queue.row.$unit');
}

/// 後端 getManagerQueues 的這一類清單沒有 [unit]，而且 counts 與陣列長度一致；回傳張數。
Future<int> _expectQueueConsistentWithout(StepContext c, String queueKey, String unit) async {
  final queues = await c.world.managerQueues(c.world.requireLoggedIn());
  final items = (queues[queueKey] as List? ?? const []).cast<Map<String, dynamic>>();
  for (final item in items) {
    if (item['roomNo'] == unit || item['ticketNo'] == unit) {
      fail('「$unit」仍在 getManagerQueues 的 $queueKey 陣列裡');
    }
  }
  final count = (queues['counts'] as Map?)?[queueKey];
  expect(count, items.length, reason: 'getManagerQueues 的 counts.$queueKey 與 $queueKey 陣列長度不一致');
  return count as int;
}

/// 回到主管首頁時那一格顯示同一個數字；看完再點那一格回到清單，讓畫面留在劇本說的清單上。
Future<void> _expectHomeTileShows(StepContext c, String queueKey, int count) async {
  final manager = c.world.requireLoggedIn();
  await c.world.ensureOnHome(c.t, manager);
  final countId = 'manager.home.tile.$queueKey.count';
  await eventually(c.t, () => labelNow(c.t, countId)?.trim(), '$count', reason: '主管首頁 $countId 應顯示 $count');
  c.world.recordQueueCountBefore(queueKey, count);
  await tapUntilVisible(c.t, 'manager.home.tile.$queueKey', 'manager.queue');
}

/// 這張單在後端是「別人處理過」的狀態，而且處理紀錄只有別人那一筆：後到的這次沒有改到它。
Future<void> _expectProcessedExactlyOnce(StepContext c, String queueKey, String unit) async {
  final tenant = await tenantId();
  if (queueKey == 'inspection') {
    final task = await c.world.taskRowByRoomNo(unit);
    expect(task['state'], isNot('done'), reason: '「$unit」在後端仍是待查房，不是被別人處理過的狀態');
    final inspections = await queryRows(
      'SELECT id FROM inspections WHERE tenant_id = ? AND task_id = ?::uuid',
      [tenant, task['id']],
    );
    expect(inspections, hasLength(1), reason: '「$unit」的查房紀錄應剛好一筆（別人那一次）');
  } else {
    final ticket = await c.world.ticketRow(unit);
    expect(ticket['task_state'], isNot('done'), reason: '「$unit」在後端仍是已完修、等主管驗收，不是被別人處理過的狀態');
    final verifications = await queryRows(
      'SELECT type FROM task_events WHERE tenant_id = ? AND task_id = ?::uuid '
      "AND type IN ('repair_verified', 'repair_verification_failed')",
      [tenant, ticket['task_id']],
    );
    expect(verifications, hasLength(1), reason: '「$unit」的驗收紀錄（通過或不通過）應剛好一筆（別人那一次），實際：$verifications');
  }
}
