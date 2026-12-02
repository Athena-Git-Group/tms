// 「系統層」模組的步驟。每一句對應 specs/truth/features/ios-app/系統層/dsl.md 的一列，
// 語意以那一列的「App 實作語意」為準。
//
// 離線是切 App 內的離線開關（不是真的斷網），連線不穩是切 App 內的降級開關：
// 兩者都只改 App 端的判定，後端資料不受影響，App 讀資料的請求照常會通。
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_hooks.dart';
import '../support/backend.dart';
import '../support/finders.dart';
import '../support/step_registry.dart';
import '../support/world.dart';

const _offlineAlert = 'system.offline-blocked-alert';
const _offlineAlertDismiss = 'system.offline-blocked-alert.dismiss-button';
const _sheetCloseButton = 'sheet.close-button';
const _pendingSyncLabel = 'task.pending-sync-label';
const _pendingSyncText = '已離線暫存，連線後自動同步';
const _offlineBar = 'system.offline-bar';
const _offlineBarCount = 'system.offline-bar.pending-count';
const _connectionIssueBar = 'system.connection-issue-bar';
const _failReasonField = 'managerTicket.fail-sheet.reason-field';

/// 離線時嘗試「驗收不通過」寫進面板的原因（dsl.md 指定的文字）。
const _verifyFailReason = '水龍頭仍在滴';

/// 離線時嘗試「認領待認領的單」用的那張單：池子裡沒有就補一張。
const _poolProbeRoomNo = '309';

/// 連線異常時 App 的輪詢間隔是 5 秒；等兩輪再加一點載入時間。
const _pollObserveTimeout = Duration(seconds: 13);

/// 恢復連線後，等離線保存的完成送到後端的時限。
const _syncTimeout = Duration(seconds: 15);

const _staffActions = ['開始任務', '認領待認領的單', '延後任務', '開立新工務單'];
const _managerActions = ['送出查房結果', '驗收通過', '驗收不通過'];

void registerSystemSteps(StepRegistry r) {
  // ───────────────────────── Given ─────────────────────────

  r.def('{string} 已在 App 登入，停在首頁', (c) async {
    await c.world.openHome(c.t, c.world.staff(c.arg(0)));
  });

  r.def('{string} 在離線時嘗試過 {string} 並被擋下', (c) async {
    final t = c.t;
    final action = c.arg(1);
    await c.world.openHome(t, c.world.staff(c.arg(0)));
    await c.world.goOffline(t);
    final baseline = c.world.requireOfflineBaseline();

    await _attemptWhileOffline(c, c.arg(0), action);

    // 這是鋪底：離線提示一定要出現，沒出現代表這個動作根本沒被擋下。
    await waitFor(t, _offlineAlert);
    await tapId(t, _offlineAlertDismiss);
    await waitGone(t, _offlineAlert);
    // 不通過面板這類還開著的面板收掉，停在原畫面；裝置仍離線。
    for (var i = 0; i < 3 && onScreen(_sheetCloseButton); i++) {
      await tapId(t, _sheetCloseButton);
      await t.pump(const Duration(milliseconds: 400));
    }

    expect(AppHooks.isOffline, isTrue, reason: '鋪底完成後手機應該還在離線');
    expect(AppHooks.pendingSyncCount, baseline.pendingCount,
        reason: '「$action」被離線擋下了，本機待送出佇列卻變了：斷網時 ${baseline.pendingCount} 筆');
    await c.world.expectBackendUnchangedSince(baseline.unitStates, '「$action」在離線時被擋下');
  });

  r.def('{string} 的連線目前不穩定', (c) async {
    c.world.staff(c.arg(0));
    AppHooks.setFlakyConnection(true);
    await c.t.pump();
    expect(AppHooks.isOffline, isFalse, reason: '連線不穩定是裝置仍在線的狀態，不該同時是離線');
  });

  // ───────────────────────── When ─────────────────────────

  r.def('{string} 在 App 離線時嘗試 {string}', (c) async {
    await _attemptWhileOffline(c, c.arg(0), c.arg(1));
  });

  // ───────────────────────── Then ─────────────────────────

  r.def('{string} 的完成已保存在手機，畫面標示待同步', (c) async {
    final t = c.t;
    final roomNo = c.arg(0);
    Future<Object?> backendState() async => (await c.world.taskRowByRoomNo(roomNo))['state'];

    // 任務頁有待同步標示。
    await waitFor(t, _pendingSyncLabel);
    await eventually(t, () => labelNow(t, _pendingSyncLabel), _pendingSyncText,
        reason: '任務頁的待同步標示（$_pendingSyncLabel）文字不符');

    // App 本機佇列有這筆完成動作。
    final baseline = c.world.offlineBaseline;
    if (baseline != null) {
      expect(AppHooks.pendingSyncCount, baseline.pendingCount + 1,
          reason: '離線完成「$roomNo」後，本機待送出佇列應比切到離線時（${baseline.pendingCount} 筆）多 1 筆');
    } else {
      expect(AppHooks.pendingSyncCount, greaterThanOrEqualTo(1), reason: '離線完成「$roomNo」後，本機待送出佇列應該有這一筆');
    }

    // 後端該任務狀態還沒有改變。觀察一小段時間：完成如果偷偷送出去了，後端會在這段時間內變。
    await t.pump(const Duration(seconds: 1));
    expect(await backendState(), 'doing', reason: '離線完成不該改到後端，「$roomNo」在後端應該還是進行中');
    expect(AppHooks.isOffline, isTrue, reason: '確認「保存在手機」時手機應該還在離線');

    // 恢復連線後自動送出：佇列清空，後端轉成 done 或 inspected。
    final pendingBefore = baseline?.pendingCount ?? 0;
    await c.world.goOnline(t);
    await eventually(t, () => AppHooks.pendingSyncCount, pendingBefore,
        timeout: _syncTimeout, reason: '恢復連線後，離線保存的「$roomNo」完成沒有從本機待送出佇列送出去');
    await eventuallyAsync(t, backendState, anyOf('done', 'inspected'),
        timeout: _syncTimeout, reason: '恢復連線後「$roomNo」的完成沒有送到後端');
    // 同一筆完成只送一次：送完後待同步標示消失、佇列沒有再長回來。
    await t.pump(const Duration(milliseconds: 500));
    expect(AppHooks.pendingSyncCount, pendingBefore, reason: '「$roomNo」的完成送出後，本機待送出佇列不該再有這一筆');
  });

  r.def('離線列顯示 {string} 與待同步筆數 {int}', (c) async {
    final t = c.t;
    final count = int.parse(c.arg(1));
    await waitFor(t, _offlineBar);
    await eventually(t, () => labelNow(t, _offlineBar), c.arg(0), reason: '離線列（$_offlineBar）的文案不符');
    await eventually(t, () => labelNow(t, _offlineBarCount)?.trim(), '$count',
        reason: '離線列的待同步筆數（$_offlineBarCount）不符');
    // 畫面上的筆數要等於 App 本機待送出佇列的筆數。
    expect(AppHooks.pendingSyncCount, count, reason: 'App 本機待送出佇列的筆數與離線列顯示的 $count 不一致');
    expect(textsUnder(_offlineBarCount).join(), contains('$count 筆待同步'), reason: '離線列看得到的待同步文字不符');
  });

  // 副作用：為了確認首頁還在輪詢，會在後端多建一張任務並等它出現在首頁（見 _expectHomeRepolls）。
  r.def('連線異常列顯示 {string}', (c) async {
    final t = c.t;
    await waitFor(t, _connectionIssueBar);
    await eventually(t, () => labelNow(t, _connectionIssueBar), c.arg(0), reason: '連線異常列（$_connectionIssueBar）的文案不符');

    // 與離線模式不同：不是離線、沒有離線列、不彈離線 Alert、不封鎖操作。
    expect(AppHooks.isOffline, isFalse, reason: '連線異常時 App 不該判定為離線（離線會封鎖操作）');
    expect(exists(_offlineBar), isFalse, reason: '連線異常時不該出現離線列');
    expect(exists(_offlineAlert), isFalse, reason: '連線異常時不該彈離線提示');

    await _expectHomeRepolls(c);
    expect(exists(_offlineAlert), isFalse, reason: '連線異常期間不該彈離線提示');
    await eventually(t, () => labelNow(t, _connectionIssueBar), c.arg(0), reason: '輪詢之後連線異常列應該還在');
  });
}


// ───────────────────────── 離線時嘗試的動作 ─────────────────────────

/// 在離線狀態下觸發 [action] 對應的畫面操作，等到這次操作有結果（離線提示跳出來，或後端／本機佇列
/// 被改到）才結束。有沒有被擋下由後面的 Then 判定。
Future<void> _attemptWhileOffline(StepContext c, String staffName, String action) async {
  final t = c.t;
  final who = c.world.staff(staffName);
  final allowed = World.isManager(who) ? _managerActions : _staffActions;
  if (!allowed.contains(action)) {
    throw ArgumentError('離線時嘗試的動作只支援員工的 ${_staffActions.join('｜')}，'
        '與主管的 ${_managerActions.join('｜')}；「$staffName」收到：$action');
  }
  final pendingBefore = AppHooks.pendingSyncCount;

  switch (action) {
    case '開始任務':
      await c.world.ensureOnTaskDetail(t, who, await _onlyTaskRoomOnHome(c, who));
      await c.world.markBeforeAction('離線時$action');
      await scrollToAndTapId(t, 'task.primary-button');
    case '認領待認領的單':
      await c.world.ensurePoolTask(_poolProbeRoomNo, '退房清潔');
      await c.world.ensureOnPool(t, who);
      final claimButton = await _onlyPoolClaimButton(t);
      await c.world.markBeforeAction('離線時$action');
      await scrollToAndTapId(t, claimButton);
    case '延後任務':
      await c.world.ensureOnTaskDetail(t, who, await _onlyTaskRoomOnHome(c, who));
      await tapUntilVisible(t, 'task.defer-button', 'hold.reason.請勿打擾');
      await c.world.markBeforeAction('離線時$action');
      await tapId(t, 'hold.reason.請勿打擾');
    case '開立新工務單':
      await c.world.ensureOnTaskDetail(t, who, await _onlyTaskRoomOnHome(c, who));
      await c.world.markBeforeAction('離線時$action');
      await tapId(t, 'task.repair-button');
    case '送出查房結果':
      final roomNo = await _onlyInspectionRoom();
      await c.world.ensureOnManagerQueue(t, who, 'inspection');
      await tapUntilVisible(t, 'manager.queue.row.$roomNo', 'inspect');
      await waitFor(t, 'inspect.submit-button');
      await _passEveryInspectionItem(t);
      await c.world.markBeforeAction('離線時$action');
      await scrollToAndTapId(t, 'inspect.submit-button');
    case '驗收通過':
      final ticketNo = await _firstResolvedTicketNo();
      await c.world.ensureOnManagerQueue(t, who, 'verify');
      await tapUntilVisible(t, 'manager.queue.row.$ticketNo', 'ticket.screen');
      await c.world.markBeforeAction('離線時$action');
      await scrollToAndTapId(t, 'managerTicket.pass-button');
    case '驗收不通過':
      final ticketNo = await _temporaryResolvedTicketNo();
      await c.world.ensureOnManagerQueue(t, who, 'verify');
      await tapUntilVisible(t, 'manager.queue.row.$ticketNo', 'ticket.screen');
      await tapUntilVisible(t, 'managerTicket.fail-button', _failReasonField);
      await enterTextById(t, _failReasonField, _verifyFailReason);
      await c.world.markBeforeAction('離線時$action');
      await tapId(t, 'managerTicket.fail-sheet.submit-button');
  }

  final blocked = await _waitBlockedOrLanded(c, pendingBefore);
  if (blocked && action == '驗收不通過') {
    // 被擋下時，不通過面板裡已寫的原因要保留。提示蓋在面板上，所以直接讀輸入框元件的內容。
    final typed = [
      for (final e in find.byType(EditableText).evaluate()) (e.widget as EditableText).controller.text,
    ];
    expect(typed, contains(_verifyFailReason), reason: '離線送出不通過被擋下後，面板裡已寫的原因應該保留');
  }
}

/// 按下按鈕之後等結果：離線提示跳出來回 true；後端或本機待送出佇列被改到（沒被擋下）或逾時回 false。
/// 逾時不在這裡報錯，交給後面的 Then 說清楚哪裡不對。
Future<bool> _waitBlockedOrLanded(StepContext c, int pendingBefore) async {
  final t = c.t;
  final before = c.world.beforeAction!.unitStates;
  final deadline = DateTime.now().add(screenTimeout);
  var blocked = false;
  while (DateTime.now().isBefore(deadline)) {
    await t.pump(const Duration(milliseconds: 100));
    if (exists(_offlineAlert)) {
      blocked = true;
      break;
    }
    if (AppHooks.pendingSyncCount != pendingBefore) break;
    final now = await c.world.backendUnitStatesNow();
    if (before.entries.any((entry) => now[entry.key] != entry.value)) break;
  }
  // 讓畫面跟上（對話框的進場動畫）。
  await t.pump(const Duration(milliseconds: 300));
  return blocked;
}

/// 房務首頁上唯一一張任務卡的房號：劇本沒指名房號，以畫面上那一筆為準。
Future<String> _onlyTaskRoomOnHome(StepContext c, Staff who) async {
  final t = c.t;
  await c.world.openHome(t, who);
  final cardPattern = RegExp(r'^home\.task\.([^.]+)\.card$');
  List<String> rooms() => [for (final m in idsMatching(t, cardPattern)) m.group(1)!];
  await eventually(t, () => rooms().length, greaterThanOrEqualTo(1), reason: '首頁上沒有任何任務卡，無法指認劇本說的那一筆');
  final found = rooms();
  if (found.length != 1) {
    throw StateError('首頁上有 ${found.length} 張任務卡，無法指認劇本說的那一筆：$found');
  }
  return found.single;
}


/// 待認領裡唯一一張單卡的「認領這單」按鈕 id。
Future<String> _onlyPoolClaimButton(WidgetTester t) async {
  final buttonPattern = RegExp(r'^pool\.card\.[^.]+\.claim-button$');
  List<String> buttons() => [for (final m in idsMatching(t, buttonPattern)) m.group(0)!];
  await eventually(t, () => buttons().length, greaterThanOrEqualTo(1), reason: '待認領裡沒有任何單卡，無從認領');
  final found = buttons();
  if (found.length != 1) {
    throw StateError('待認領裡有 ${found.length} 張單卡，無法指認要認領哪一張：$found');
  }
  return found.single;
}

/// 把查房畫面的每個項目都判通過。項目多到要捲動時，捲下去才出現的項目也會判到。
Future<void> _passEveryInspectionItem(WidgetTester t) async {
  final passPattern = RegExp(r'^inspect\.item\..+\.pass-button$');
  List<String> buttons() => [for (final m in idsMatching(t, passPattern)) m.group(0)!];
  // 等查房項目載完：畫面上的項目數要等於後端啟用中的查房項目數。劇本沒有設定查房項目時是 0 項，
  // 這時「所有項目都判通過」不用點任何東西，送出鈕本來就可以按。
  final expected = ((await queryRows(
    "SELECT count(*) AS n FROM sop_items WHERE tenant_id = ? AND applies_to = 'inspection' AND active",
    [await tenantId()],
  ))
          .single['n'] as num)
      .toInt();
  await eventually(t, () => buttons().length, expected, reason: '查房畫面載出的項目數與後端啟用中的查房項目數不符');
  final tapped = <String>{};
  while (true) {
    final fresh = buttons().where((id) => !tapped.contains(id)).toList();
    if (fresh.isEmpty) break;
    for (final id in fresh) {
      await scrollToAndTapId(t, id);
      tapped.add(id);
    }
    await t.pump(const Duration(milliseconds: 100));
  }
}

/// 後端唯一一間待查房的房間（Given 裡那張待查房的單）。
Future<String> _onlyInspectionRoom() async {
  final rows = await queryRows(
    'SELECT r.room_no FROM tasks t '
    'JOIN rooms r ON r.tenant_id = t.tenant_id AND r.id = t.room_id '
    "WHERE t.tenant_id = ? AND t.type = 'cleaning' AND t.state = 'done'",
    [await tenantId()],
  );
  if (rows.length != 1) throw StateError('後端待查房的房間應恰有 1 間，實際 ${rows.length} 間：$rows');
  return '${rows.single['room_no']}';
}

/// Given 裡第一張已完修的工務單（依單號排序）。
Future<String> _firstResolvedTicketNo() async {
  final rows = await _resolvedTicketRows('');
  if (rows.isEmpty) throw StateError('後端沒有已完修的工務單，無從驗收通過');
  return '${rows.first['ticket_no']}';
}

/// Given 裡處理結果為暫時處理的那張已完修工務單。
Future<String> _temporaryResolvedTicketNo() async {
  final rows = await _resolvedTicketRows(" AND rt.resolution_type = 'temporary'");
  if (rows.length != 1) {
    throw StateError('後端完修結果為暫時處理的已完修工務單應恰有 1 張，實際 ${rows.length} 張：$rows');
  }
  return '${rows.single['ticket_no']}';
}

Future<List<Map<String, dynamic>>> _resolvedTicketRows(String extraCondition) async => queryRows(
      'SELECT rt.ticket_no FROM repair_tickets rt '
      'JOIN tasks t ON t.tenant_id = rt.tenant_id AND t.id = rt.task_id '
      "WHERE rt.tenant_id = ? AND t.state = 'done'$extraCondition ORDER BY rt.ticket_no",
      [await tenantId()],
    );

// ───────────────────────── 連線異常時的輪詢 ─────────────────────────

/// 確認連線異常期間畫面資料會自己重新輪詢：在後端直接替登入者多建一張任務（不經 API，所以不會有
/// 即時通知），不碰畫面，等房務首頁在兩輪輪詢內自己長出那張任務卡。
/// 只有登入者是房務員工、畫面停在房務首頁時做得到；其他畫面沒有可以這樣觀察的清單，不做這一項。
Future<void> _expectHomeRepolls(StepContext c) async {
  final t = c.t;
  final viewer = c.world.loggedIn;
  if (viewer == null || World.isManager(viewer) || World.isEngineering(viewer) || !onScreen('home.screen')) {
    return;
  }
  final used = {
    for (final row in await queryRows(
      'SELECT r.room_no FROM tasks t JOIN rooms r ON r.tenant_id = t.tenant_id AND r.id = t.room_id '
      'WHERE t.tenant_id = ?',
      [await tenantId()],
    ))
      '${row['room_no']}',
  };
  final roomNo = ['399', '398', '397', '396'].firstWhere((no) => !used.contains(no));
  final cardId = 'home.task.$roomNo.card';
  expect(exists(cardId), isFalse, reason: '輪詢檢查用的房號 $roomNo 不該已經在首頁上');
  await backend('createTask', [roomNo, '補備品', 'amenity', 'housekeeping', null, 'accepted', viewer, null, null]);
  await waitFor(t, cardId, timeout: _pollObserveTimeout);
}
