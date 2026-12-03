// 每個劇本一個 World：劇本裡建立的員工、目前登入的人，以及所有步驟共用的資料準備與導頁動作。
// 模組專屬的暫存狀態放 [World.bag]，不要往這裡加欄位。
//
// 這支檔分五段：重置與重開、員工與登入、資料準備（員工／任務／待認領／工務單／時間）、
// 離線與操作前後的後端快照、導頁（首頁／待認領／任務頁／工務單詳情／主管清單）與後端查詢。
import 'package:flutter_test/flutter_test.dart';
import 'package:tms_staff_app/core/firebase_push_messaging.dart';
import 'package:tms_staff_app/core/test_backdoor.dart';
import 'package:tms_staff_app/features/manager/pool_dept_preference.dart';
import 'package:tms_staff_app/main.dart' as app;

import 'app_hooks.dart';
import 'backend.dart';
import 'finders.dart';
import 'step_registry.dart';

const _backdoorUrl = 'http://127.0.0.1:${TestBackdoor.port}';

/// BackendChannel.CreatedStaff 轉成的 Map：id、name、loginId、password、role、dept。
typedef Staff = Map<String, dynamic>;

/// 公共區域工務單在資料表「房號」欄的寫法（同 BackendChannel.PUBLIC_AREA_ROOM_NO）。
const publicAreaRoomNo = '公共區域';

/// 主管清單的鍵（後端 getManagerQueues 的欄名）對應畫面導覽列標題。
const managerQueueTitles = {'inspection': '待查房', 'verify': '待驗收'};

/// 會蓋住畫面、代表「這次操作被擋下」的對話框：訊息元素的 id。關閉鈕是 `<id>.dismiss-button`。
const blockingAlertIds = [
  'task.busy-alert',
  'system.offline-blocked-alert',
  'celebrate.reassigned-alert',
];

const _doneStates = ['待查房', '已送達', '查房通過', '完成 · 免查房'];

/// 報修面板與開工單面板上的類別名稱 → 後端的類別代碼（也是類別選項 id 的中段）。
const categoryKeyByLabel = {
  '冷氣': 'air_conditioning',
  '水電': 'plumbing_electrical',
  '家具／設備': 'furniture_equipment',
  '門鎖': 'door_lock',
  '其他': 'other',
};

/// 工務單的來源標示 → 任務的來源（tasks.source）。
const ticketSourceByLabel = {'房務報修': 'staff', '櫃檯': 'desk'};

const _ruleHitPrefix = '規則引擎命中：';

/// 切到離線那一刻量到的基準：本機待送出筆數與後端每張單的狀態。
class OfflineBaseline {
  OfflineBaseline(this.pendingCount, this.unitStates);

  final int pendingCount;

  /// 鍵與值的格式見 [World.backendUnitStatesNow]。
  final Map<String, String> unitStates;
}

class World {
  static bool _appStarted = false;

  final Map<String, Staff> staffByName = {};

  /// 目前在 App 登入的人；還沒登入是 null。
  Staff? loggedIn;

  /// 最近一次經 [ensureOnTaskDetail] 打開的任務頁房號；沒指名房號的任務頁步驟用它。
  String? currentTaskRoomNo;

  /// 最近一次用 [openTicketDetail] 打開詳情的單號；還沒開過是 null。
  String? currentTicketNo;

  /// 目前這段離線期間開始時的基準；沒有離線或已恢復連線是 null。
  OfflineBaseline? offlineBaseline;

  /// 最近一次 [markBeforeAction] 記下的後端快照與那個動作的說明。
  ({String action, Map<String, String> unitStates})? beforeAction;

  /// 模組步驟之間傳遞的暫存值（例如「這則推播」的 payload）。
  final Map<String, Object?> bag = {};

  // ───────────────────────── 重置與重開 ─────────────────────────

  /// 每個劇本從「App 剛開、停在登入頁」開場。先清 App 再清後端，順序同 Appium 線：
  /// 反過來的話，上一個劇本畫面上還沒送完的請求會寫進剛清好的資料。
  Future<void> reset(WidgetTester t) async {
    if (_appStarted) {
      // 行程內狀態與路由由後門的 /reset 清（那段程式是私有的，只能經 HTTP 叫）。
      await postJson('$_backdoorUrl/reset', const {});
    }
    await AppHooks.deletePreference(PoolDeptPreference.key);
    await backend('resetBusinessData');
    await backend('resetBackendClock');
    if (_appStarted) {
      await t.pumpWidget(const app.TmsStaffApp());
    } else {
      // 不直接呼叫 app.main()：它為了 Appium 開的 ensureSemantics() 會留下一個沒釋放的
      // SemanticsHandle，測試框架收尾時會判失敗；testWidgets 本身已經開著語意樹。
      await TestBackdoor.maybeStart(navigatorKey: app.rootNavigatorKey);
      installFirebasePushTokenService();
      await t.pumpWidget(const app.TmsStaffApp());
      _appStarted = true;
    }
    await t.pump();
  }

  /// 主線版的「把 App 關掉再打開」：不關行程，把 App 清回剛開、停在登入頁的狀態。
  /// 行程內的登入身分、離線開關、待送出佇列、待切分頁都清掉；存在手機上的偏好（SharedPreferences）
  /// 與後端資料不動。已經撥過的手機時間會留著，讓裝置時間繼續跟後端時鐘一致。
  /// 先用 [AppHooks.writePreference]／[AppHooks.deletePreference] 改好偏好再呼叫這個。
  Future<void> restartApp(WidgetTester t) async {
    final clock = AppHooks.deviceClockIso;
    await postJson('$_backdoorUrl/reset', const {});
    AppHooks.setDeviceClock(clock);
    loggedIn = null;
    currentTaskRoomNo = null;
    offlineBaseline = null;
    beforeAction = null;
    await t.pump();
    await waitFor(t, 'login.submit-button');
  }

  // ───────────────────────── 員工與登入 ─────────────────────────

  Staff staff(String name) =>
      staffByName[name] ?? (throw StateError('員工「$name」尚未建立——劇本是否漏了「飯店有以下員工」？'));

  void addStaff(Staff created) => staffByName[created['name'] as String] = created;

  static bool isManager(Staff who) => who['role'] == 'manager';

  static bool isEngineering(Staff who) => who['dept'] == 'engineering';

  /// 登入後第一個畫面的 id。主管一律進主管首頁，不看有沒有部門。
  static String landingId(Staff who) {
    if (isManager(who)) return 'manager.home';
    return isEngineering(who) ? 'engHome.screen' : 'home.screen';
  }

  /// 主管首頁有哪幾格：工務主管只有待驗收，其餘主管是待查房與待驗收。
  static List<String> managerQueuesFor(Staff manager) =>
      isEngineering(manager) ? const ['verify'] : const ['inspection', 'verify'];

  /// 沒指名操作者的句子（例如「手機目前離線」）算誰的：劇本只有一位員工就是他，
  /// 否則是唯一一位有部門的現場員工。
  Staff onlyOperator() {
    if (staffByName.length == 1) return staffByName.values.single;
    final field = staffByName.values.where((s) => s['dept'] != null).toList();
    if (field.length != 1) {
      throw StateError('本劇本有 ${field.length} 位現場員工，無法推定操作人');
    }
    return field.single;
  }

  /// 劇本裡唯一的主管。
  Staff onlyManager() {
    final managers = staffByName.values.where(isManager).toList();
    if (managers.length != 1) throw StateError('本劇本有 ${managers.length} 位主管，無法推定是哪一位');
    return managers.single;
  }

  /// 劇本裡唯一一位部門是工務的人。
  Staff onlyEngineer() {
    final engineers = staffByName.values.where(isEngineering).toList();
    if (engineers.length != 1) throw StateError('本劇本有 ${engineers.length} 位工務，無法推定處理人');
    return engineers.single;
  }

  /// 目前登入的人；還沒有人登入就報錯。
  Staff requireLoggedIn() =>
      loggedIn ?? (throw StateError('App 尚未登入——劇本是否漏了打開畫面的 When／Given？'));

  /// 不打字登入：向後端換一份登入結果，經後門交給 App，等到該角色的首頁出現。
  /// 已經是這個人就不動；換人時直接換成新的人。要驗登入畫面本身的劇本不要用這個。
  Future<void> ensureLoggedInAs(WidgetTester t, Staff who) async {
    if (loggedIn != null && loggedIn!['id'] == who['id']) return;
    AppHooks.rememberAccount(null);
    final session = await backend('loginResponse', [who]) as Map<String, dynamic>;
    await postJson('$_backdoorUrl/session', session);
    await waitOnScreen(t, landingId(who));
    loggedIn = who;
  }

  // ───────────────────────── 資料準備 ─────────────────────────

  /// 建一位員工（已經建過同名的就直接回那一位）。[deptChinese] 是 房務／工務／櫃檯／主管；
  /// [roleChinese] 寫「主管」而部門是房務或工務時，建的是被設了部門的主管帳號。
  /// [floor] 有填才排負責樓層，[shiftEnd]（HH:mm）是那一班的結束時間。[stateChinese] 是 在職／待開通／停用。
  Future<Staff> seedStaff(
    String name,
    String deptChinese, {
    String? roleChinese,
    int? floor,
    String? shiftEnd,
    String? stateChinese,
  }) async {
    final existing = staffByName[name];
    if (existing != null) return existing;
    final state = stateChinese == null ? 'active' : await term('staffState', stateChinese);
    final Staff created;
    if (deptChinese == '主管' || deptChinese == '值班經理') {
      created = await backend('createManagerLikeStaff', [name, await term('role', deptChinese), state])
          as Map<String, dynamic>;
    } else {
      final dept = await term('dept', deptChinese);
      final role = roleChinese == '主管' ? await term('role', '主管') : dept;
      created = await backend('createStaff', [name, role, dept, state]) as Map<String, dynamic>;
      if (floor != null) {
        await backend('assignPlanRoom', [created['id'], floor, ?shiftEnd]);
      }
    }
    staffByName[name] = created;
    return created;
  }

  /// 在 [staffName] 名下建任務。[rows] 是「名下有以下任務」的資料表：房號、內容、類別、預估分鐘、
  /// 狀態、已做分鐘、停住原因、重做次數、免查房、完成時間。回傳「房號 → task id」。
  /// 只建後端資料，不登入、不導頁。終點是進行中的列排到最後建，避開「一次只做一間」。
  Future<Map<String, String>> seedTasks(String staffName, List<Map<String, String>> rows) async {
    final assignee = staff(staffName);
    final states = {for (final row in rows) row: await term('taskState', requireCell(row, '狀態'))};
    final ordered = [
      ...rows.where((row) => states[row] != 'doing'),
      ...rows.where((row) => states[row] == 'doing'),
    ];
    final today = AppHooks.deviceNow();
    final ids = <String, String>{};
    for (final row in ordered) {
      final roomNo = requireCell(row, '房號');
      final content = requireCell(row, '內容');
      final statusChinese = requireCell(row, '狀態');
      final category = cell(row, '類別');
      final worked = intCell(row, '已做分鐘') ?? 0;
      final id = await backend('createTask', [
        roomNo,
        content,
        category != null
            ? await term('taskType', category)
            : (const ['退房清潔', '續住整理'].contains(content) ? 'cleaning' : 'amenity'),
        'housekeeping',
        intCell(row, '預估分鐘'),
        states[row],
        assignee,
        worked > 0 ? worked : null,
        cell(row, '停住原因'),
        cell(row, '免查房') == '是' || statusChinese == '完成 · 免查房',
      ]) as String;
      ids[roomNo] = id;
      final redo = intCell(row, '重做次數');
      if (redo != null) await backend('setRedoCount', [id, redo]);
      final doneAt = cell(row, '完成時間');
      if (doneAt != null) {
        if (!_doneStates.contains(statusChinese)) {
          throw ArgumentError('「完成時間」只用於已完成的狀態（$_doneStates），「$roomNo」的狀態是「$statusChinese」');
        }
        await backend('setTaskDoneAt', [id, isoWithOffset(parseMoment(doneAt, today))]);
      }
    }
    return ids;
  }

  /// 建一張房務待認領的任務。[row] 的欄：房號（留白是公共區域）、樓層、內容、類別、來源、標記、
  /// 提醒狀態、交代或原因。回傳 task id。
  Future<String> seedHousekeepingPoolTask(Map<String, String> row) async {
    final note = cell(row, '交代或原因');
    final source = await term('poolSource', cell(row, '來源') ?? '住客掃碼');
    String? ruleHit, returnReason, handoverNote;
    if (note != null) {
      if (source == 'system') {
        ruleHit = note.startsWith(_ruleHitPrefix) ? note.substring(_ruleHitPrefix.length) : note;
        returnReason = note;
      } else {
        final cut = note.indexOf('；');
        returnReason = cut < 0 ? note : note.substring(0, cut);
        handoverNote = cut < 0 ? null : note.substring(cut + 1);
      }
    }
    final reminder = cell(row, '提醒狀態');
    return await backend('createHousekeepingPoolTask', [
      cell(row, '房號'),
      intCell(row, '樓層'),
      requireCell(row, '內容'),
      await term('taskType', cell(row, '類別') ?? '其他'),
      source,
      cell(row, '標記') == '優先通知',
      returnReason,
      handoverNote,
      ruleHit,
      reminder == null ? null : await term('reminderStage', reminder),
    ]) as String;
  }

  /// 建工務單。[rows] 是「已有以下工務單」的資料表：單號、房號（或「公共區域」）、類別、說明、狀態、
  /// 報修人、處理人、急件、來源、處理結果、處理說明、照片張數、完修照片張數、完修時間、驗收人、
  /// 不通過原因、不通過判定人、不通過時間。報修人不在員工表裡時補建成房務員工，驗收人與判定人補建成主管；
  /// 處理人必須已經建好。報修與完修照片由 BackendChannel 以報修人或處理人身分真的上傳。
  /// 報修人是房務、單又在房內時，那間房沒有任務就補一張待開始的退房清潔（報修人才有地方打開這張單）。
  /// 回傳「單號 → 工務單的 task id」。
  Future<Map<String, String>> seedRepairTickets(List<Map<String, String>> rows) async {
    final today = AppHooks.deviceNow();
    final ids = <String, String>{};
    for (final row in rows) {
      final ticketNo = requireCell(row, '單號');
      final roomNo = requireCell(row, '房號');
      final publicArea = roomNo == publicAreaRoomNo;
      final sourceChinese = cell(row, '來源');
      final scheduled = sourceChinese == '定期保養';

      final reporterName = cell(row, '報修人');
      if (reporterName == null && !scheduled) {
        throw ArgumentError('工務單「$ticketNo」缺報修人：只有來源為定期保養的單可以留空');
      }
      final reporter = reporterName == null ? null : await seedStaff(reporterName, '房務');
      final assigneeName = cell(row, '處理人');
      final assignee = assigneeName == null ? null : staff(assigneeName);
      Future<Staff?> managerCell(String column) async {
        final name = cell(row, column);
        return name == null ? null : seedStaff(name, '主管');
      }

      final resolution = cell(row, '處理結果');
      final doneAt = cell(row, '完修時間');
      final failedAt = cell(row, '不通過時間');
      final taskId = await backend('createRepairTicket', [
        {
          'ticketNo': ticketNo,
          'roomNo': roomNo,
          'publicArea': publicArea,
          'categoryCode': _lookup(categoryKeyByLabel, requireCell(row, '類別'), '工務單類別'),
          'stateCode': await term('repairTicketState', requireCell(row, '狀態')),
          'reporter': reporter,
          'assignee': assignee,
          'description': cell(row, '說明'),
          'urgent': cell(row, '急件') == '是',
          'origin': scheduled ? 'scheduled' : 'reported',
          'resolutionType': resolution == null ? null : await term('resolutionType', resolution),
          'resolutionNote': cell(row, '處理說明'),
          'completionPhotoCount': intCell(row, '完修照片張數'),
          'doneAt': doneAt == null ? null : isoWithOffset(parseMoment(doneAt, today)),
          'verifier': await managerCell('驗收人'),
          'verifyFailedReason': cell(row, '不通過原因'),
          'verifyFailedBy': await managerCell('不通過判定人'),
          'verifyFailedAt': failedAt == null ? null : isoWithOffset(parseMoment(failedAt, today)),
        },
      ]) as String;
      ids[ticketNo] = taskId;
      await backend('insertReportPhotos', [taskId, (reporter ?? assignee)!['id'], intCell(row, '照片張數') ?? 1]);

      if (sourceChinese != null && !scheduled) {
        await backend('setTaskSource', [taskId, _lookup(ticketSourceByLabel, sourceChinese, '工務單來源')]);
      }
      if (reporter != null && reporter['dept'] == 'housekeeping' && !publicArea) {
        final existing = await queryRows(
          'SELECT t.id FROM tasks t JOIN rooms r ON r.tenant_id = t.tenant_id AND r.id = t.room_id '
          "WHERE t.tenant_id = ? AND r.room_no = ? AND t.type <> 'repair'",
          [await tenantId(), roomNo],
        );
        if (existing.isEmpty) {
          await backend('createTask', [roomNo, '退房清潔', 'cleaning', 'housekeeping', null, 'accepted', reporter, null, null]);
        }
      }
    }
    return ids;
  }

  static String _lookup(Map<String, String> table, String chinese, String what) =>
      table[chinese] ?? (throw ArgumentError('找不到「$chinese」在$what對照表中的值（合法值：${table.keys.toList()}）'));

  /// 「今天 HH:mm」或「昨天 HH:mm」換成時刻；[today] 通常給 [AppHooks.deviceNow]。
  static DateTime parseMoment(String text, DateTime today) {
    final parts = text.trim().split(RegExp(r'\s+'));
    if (parts.length != 2) throw ArgumentError('時刻格式須為「今天 HH:mm」或「昨天 HH:mm」，實際=$text');
    final daysAgo = switch (parts[0]) {
      '今天' => 0,
      '昨天' => 1,
      _ => throw ArgumentError('時刻的日期只收「今天」或「昨天」，實際=$text'),
    };
    final (hour, minute) = _parseHhmm(parts[1]);
    return DateTime(today.year, today.month, today.day - daysAgo, hour, minute);
  }

  static (int, int) _parseHhmm(String hhmm) {
    final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(hhmm.trim());
    if (match == null) throw ArgumentError('時刻格式須為 HH:mm，實際=$hhmm');
    return (int.parse(match.group(1)!), int.parse(match.group(2)!));
  }

  /// 把後端時鐘與手機時間一起撥到 [moment]，兩邊永遠一致。
  Future<void> setClock(DateTime moment) async {
    final iso = isoWithOffset(moment);
    await backend('setBackendClock', [iso]);
    AppHooks.setDeviceClock(iso);
  }

  /// 把後端時鐘與手機時間一起撥到今天的 [hhmm]。
  Future<void> setClockToday(String hhmm) {
    final (hour, minute) = _parseHhmm(hhmm);
    final now = DateTime.now();
    return setClock(DateTime(now.year, now.month, now.day, hour, minute));
  }

  // ───────────────────────── 離線與操作前後的後端快照 ─────────────────────────

  /// 後端現在每張單的狀態，用來比對「這次操作有沒有改到後端」。
  /// 鍵：房務任務是 `task:<房號>`、工務單的任務是 `task:<task id>`、工務單另有 `ticket:<單號>`；
  /// 值：任務是 state，工務單是 `state|verified_by=…|verified_at=…`。
  Future<Map<String, String>> backendUnitStatesNow() async {
    final tenant = await tenantId();
    final states = <String, String>{};
    for (final row in await queryRows(
      'SELECT t.id, t.state, t.type, r.room_no FROM tasks t '
      'JOIN rooms r ON r.tenant_id = t.tenant_id AND r.id = t.room_id '
      'WHERE t.tenant_id = ? ORDER BY t.created_at, t.id',
      [tenant],
    )) {
      states[row['type'] == 'repair' ? 'task:${row['id']}' : 'task:${row['room_no']}'] = '${row['state']}';
    }
    for (final row in await queryRows(
      'SELECT rt.ticket_no, t.state, rt.verified_by, rt.verified_at FROM repair_tickets rt '
      'JOIN tasks t ON t.tenant_id = rt.tenant_id AND t.id = rt.task_id '
      'WHERE rt.tenant_id = ? ORDER BY rt.ticket_no',
      [tenant],
    )) {
      states['ticket:${row['ticket_no']}'] =
          '${row['state']}|verified_by=${row['verified_by']}|verified_at=${row['verified_at']}';
    }
    return states;
  }

  /// 確認 [before] 裡的每張單在後端都還是當時的狀態；有變就報錯，訊息帶上 [why]。
  Future<void> expectBackendUnchangedSince(Map<String, String> before, String why) async {
    final now = await backendUnitStatesNow();
    for (final entry in before.entries) {
      if (now[entry.key] != entry.value) {
        fail('$why，後端「${entry.key}」就不該變：操作前是「${entry.value}」，現在是「${now[entry.key]}」');
      }
    }
  }

  /// When 步驟在按下會送出動作的按鈕之前呼叫，記下後端現在的狀態。
  /// 之後「畫面提示」看到的是代表被拒的對話框時，會拿這份快照確認後端沒有被改動。
  Future<void> markBeforeAction(String action) async {
    beforeAction = (action: action, unitStates: await backendUnitStatesNow());
  }

  /// 切到離線（App 內的離線開關，不是真的斷網）。App 不支援離線登入，還沒有人登入時先以
  /// [onlyOperator] 登入。第一次切的時候記下 [offlineBaseline]，連切兩次不會重量。
  Future<void> goOffline(WidgetTester t) async {
    if (loggedIn == null) await ensureLoggedInAs(t, onlyOperator());
    AppHooks.setOffline(true);
    await t.pump();
    offlineBaseline ??= OfflineBaseline(AppHooks.pendingSyncCount, await backendUnitStatesNow());
  }

  /// 切回有網路；App 會自己開始補送待送出佇列。要等補送完用 [waitForPendingSyncDrained]。
  Future<void> goOnline(WidgetTester t) async {
    AppHooks.setOffline(false);
    offlineBaseline = null;
    await t.pump();
  }

  /// 等 App 本機的待送出佇列清空。
  Future<void> waitForPendingSyncDrained(WidgetTester t, {Duration timeout = const Duration(seconds: 20)}) =>
      eventually(t, () => AppHooks.pendingSyncCount, 0, timeout: timeout, reason: 'App 本機待送出佇列沒有在時限內清空');

  /// 目前離線期間的基準；不在離線期間就報錯。
  OfflineBaseline requireOfflineBaseline() =>
      offlineBaseline ??
      (throw StateError('目前沒有離線期間的基準可比對：手機還沒切到離線，或切過之後又恢復連線了'));

  // ───────────────────────── 導頁 ─────────────────────────

  /// 把畫面上代表「被擋下」的對話框（[blockingAlertIds]）按掉；有按到任何一個回 true。
  Future<bool> dismissBlockingAlerts(WidgetTester t) async {
    var dismissed = false;
    for (final alert in blockingAlertIds) {
      final button = '$alert.dismiss-button';
      if (onScreen(button)) {
        await tapId(t, button);
        await waitGone(t, button);
        dismissed = true;
      }
    }
    return dismissed;
  }

  /// 回到登入後的第一個畫面（各角色的首頁分頁）。會按掉擋路的對話框、完成畫面、結果畫面，
  /// 一路按返回，最後切回「首頁」分頁；還是回不去才直接把導覽堆疊退到底。只保證畫面在首頁，
  /// 首頁資料載完了沒要用 [openHome]。
  Future<void> ensureOnHome(WidgetTester t, [Staff? who]) async {
    final person = who ?? requireLoggedIn();
    await ensureLoggedInAs(t, person);
    final home = landingId(person);
    // 導覽列內建的返回鈕（主管清單這類沒有自訂返回鈕的頁面）。
    final nativeBack = find.byWidgetPredicate((w) => w.runtimeType.toString() == 'CupertinoNavigationBarBackButton');
    for (var i = 0; i < 8 && !onScreen(home); i++) {
      if (await dismissBlockingAlerts(t)) {
        // 對話框關掉後再看一次畫面
      } else if (onScreen('celebrate.screen')) {
        await tapId(t, 'celebrate.back-home-button');
      } else if (onScreen('inspect.result.back-button')) {
        await tapId(t, 'inspect.result.back-button');
      } else if (onScreen('managerTicket.result.back-button')) {
        await tapId(t, 'managerTicket.result.back-button');
      } else if (onScreen('nav.back-button')) {
        await tapId(t, 'nav.back-button');
      } else if (nativeBack.hitTestable().evaluate().isNotEmpty) {
        await tapWhenHittable(t, nativeBack);
      } else if (tabOnScreen('首頁')) {
        await tapTab(t, '首頁');
      } else {
        break;
      }
      await t.pump(const Duration(milliseconds: 300));
    }
    if (!onScreen(home)) {
      app.rootNavigatorKey.currentState?.popUntil((route) => route.isFirst);
      await t.pump(const Duration(milliseconds: 500));
      if (!onScreen(home) && tabOnScreen('首頁')) await tapTab(t, '首頁');
    }
    await waitOnScreen(t, home);
  }

  /// 以 [who] 登入、回到依角色分流的首頁，並等首頁資料載入完成：房務等今日進度、工務等工務今日進度、
  /// 主管等每一格的數字與「我名下的單」。主管的每格數字順便記成「操作前的格數」（見 [queueCountBefore]）。
  Future<void> openHome(WidgetTester t, Staff who) async {
    await ensureOnHome(t, who);
    if (isManager(who)) {
      await waitManagerHomeLoaded(t, who);
    } else if (isEngineering(who)) {
      await waitFor(t, 'engHome.progress.in-hand-count');
    } else {
      await waitFor(t, 'home.progress.cleaned-ratio');
    }
  }

  /// 主管首頁的格子數字（getManagerQueues）與「我名下的單」（getMyToday）都載完。畫面要已經在主管首頁。
  Future<void> waitManagerHomeLoaded(WidgetTester t, Staff manager) async {
    for (final queue in managerQueuesFor(manager)) {
      final countId = 'manager.home.tile.$queue.count';
      await waitFor(t, countId);
      await eventually(t, () => int.tryParse(semanticsOf(t, countId).label.trim()), isNotNull,
          reason: '主管首頁 $countId 一直沒有載出數字');
      // 副作用：每次呼叫都把「操作前的格數」覆寫成當下畫面上的數字，操作之後再呼叫會蓋掉操作前記的值。
      recordQueueCountBefore(queue, int.parse(semanticsOf(t, countId).label.trim()));
    }
    await waitFor(t, 'manager.home.mine');
    final mineTitle = find.descendant(of: byId('manager.home.mine'), matching: find.text('我名下的單'));
    await eventually(t, () => mineTitle.evaluate().isNotEmpty, isTrue, reason: '主管首頁「我名下的單」一直沒有載入');
  }

  /// 記下主管某一格在操作前的張數；[queueKey] 是 inspection 或 verify。
  void recordQueueCountBefore(String queueKey, int count) => bag['manager.queueCountBefore.$queueKey'] = count;

  /// 主管某一格在操作前的張數；沒記過是 null。
  int? queueCountBefore(String queueKey) => bag['manager.queueCountBefore.$queueKey'] as int?;

  /// 畫面在主管首頁時，把某一格現在顯示的數字記成操作前的張數。主管步驟在點格子進清單之前呼叫。
  void rememberQueueCount(WidgetTester t, String queueKey) {
    final countId = 'manager.home.tile.$queueKey.count';
    if (!exists(countId)) return;
    final shown = int.tryParse(semanticsOf(t, countId).label.trim());
    if (shown != null) recordQueueCountBefore(queueKey, shown);
  }

  /// 畫面現在是不是主管的某一類清單（導覽列標題相符）。
  bool onManagerQueue(String queueKey) =>
      exists('manager.queue') &&
      find.descendant(of: byId('manager.queue'), matching: find.text(managerQueueTitles[queueKey]!)).evaluate().isNotEmpty;

  /// 讓主管停在某一類清單：已經在就不動，否則回主管首頁點那一格進去。
  Future<void> ensureOnManagerQueue(WidgetTester t, Staff manager, String queueKey) async {
    await ensureLoggedInAs(t, manager);
    if (onManagerQueue(queueKey) && onScreen('manager.queue')) return;
    await ensureOnHome(t, manager);
    await waitManagerHomeLoaded(t, manager);
    await tapUntilVisible(t, 'manager.home.tile.$queueKey', 'manager.queue');
    await eventually(t, () => onManagerQueue(queueKey), isTrue, reason: '清單的標題不是「${managerQueueTitles[queueKey]}」');
  }

  /// 以 [who] 登入後切到待認領分頁並等列表載入完成。房務員工是房務待認領、工務員工是工務待認領、
  /// 主管是帶部門切換的待認領（停在他上次選的部門，不幫他切）。
  Future<void> ensureOnPool(WidgetTester t, Staff who) async {
    await ensureLoggedInAs(t, who);
    final marker = poolMarkerId(who);
    if (!onScreen(marker)) {
      await ensureOnHome(t, who);
      await tapTab(t, '待認領');
      await waitOnScreen(t, marker);
    }
    await waitPoolLoaded(t);
  }

  /// 待認領分頁開好了的記號：主管看部門切換、工務看 engPool.screen、房務看 pool.screen。
  static String poolMarkerId(Staff who) {
    if (isManager(who)) return 'pool.dept-switch';
    return isEngineering(who) ? 'engPool.screen' : 'pool.screen';
  }

  /// 待認領切分類或部門後會重新載入；載入中就操作，晚到的舊回應可能蓋掉新畫面
  /// （App 的產品問題，見 implement-notes.md），所以一律等載入圈消失。房務池與工務池都適用。
  Future<void> waitPoolLoaded(WidgetTester t) async {
    await t.pump();
    final loading = find.byWidgetPredicate((w) => w.runtimeType.toString() == 'PoolLoading');
    final deadline = DateTime.now().add(screenTimeout);
    while (loading.evaluate().isNotEmpty) {
      if (DateTime.now().isAfter(deadline)) fail('待認領一直在載入');
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  /// 畫面現在是不是 [roomNo] 的任務頁。
  bool onTaskDetail(String roomNo) => exists('task.screen') && exists('task.nav.$roomNo');

  /// 以 [who] 登入後，從首頁點任務卡進 [roomNo] 的任務頁；已經在那一頁就不動。
  /// 房務員工與房務主管（「我名下的單」用同一種任務卡）都適用。
  Future<void> ensureOnTaskDetail(WidgetTester t, Staff who, String roomNo) async {
    await ensureLoggedInAs(t, who);
    // 剛退回首頁時，退場動畫還沒走完的任務頁仍在樹上；首頁已經在最上層就不算還在任務頁。
    if (!onTaskDetail(roomNo) || onScreen(landingId(who))) {
      await ensureOnHome(t, who);
      await scrollToAndTapId(t, 'home.task.$roomNo.card');
      await waitOnScreen(t, 'task.screen');
      await waitFor(t, 'task.nav.$roomNo');
    }
    currentTaskRoomNo = roomNo;
  }

  /// 以 [who] 登入後從首頁打開 [ticketNo] 的工務單詳情，等到詳情頁出現。
  /// 工務員工點手上的單；房務員工從那間房的任務頁點「工務單」（同房不只一張時再點清單上那一列）；
  /// 主管看已完修的單走待驗收清單，其他狀態的單沒有清單可進，改成先替他建一則指到這張單的通知再點開。
  Future<void> openTicketDetail(WidgetTester t, Staff who, String ticketNo) async {
    await ensureOnHome(t, who);
    if (isManager(who)) {
      final ticket = await ticketRow(ticketNo);
      if (ticket['task_state'] == 'done') {
        await waitManagerHomeLoaded(t, who);
        await tapUntilVisible(t, 'manager.home.tile.verify', 'manager.queue');
        await tapUntilVisible(t, 'manager.queue.row.$ticketNo', 'ticket.screen');
      } else {
        final notificationId = await backend('createNotification', [
          who['id'],
          'repair_urgent',
          '${await roomNoOfTicket(ticketNo)} $ticketNo',
          isoWithOffset(DateTime.now()),
          false,
          {'kind': 'ticket', 'taskId': '${ticket['task_id']}'},
        ]) as String;
        await tapTab(t, '通知');
        await waitOnScreen(t, 'notification.screen');
        await tapUntilVisible(t, 'notification.item.$notificationId.title', 'ticket.screen');
      }
    } else if (isEngineering(who)) {
      await tapUntilVisible(t, 'engHome.in-hand.$ticketNo.card', 'ticket.screen');
    } else {
      final roomNo = await roomNoOfTicket(ticketNo);
      await tapUntilVisible(t, 'home.task.$roomNo.card', 'task.screen');
      currentTaskRoomNo = roomNo;
      await scrollToAndTapId(t, 'task.info-row.repair-tickets');
      final sameRoom = await queryRows(
        'SELECT rt.ticket_no FROM repair_tickets target '
        'JOIN repair_tickets rt ON rt.tenant_id = target.tenant_id AND rt.room_id = target.room_id '
        'JOIN tasks t ON t.tenant_id = rt.tenant_id AND t.id = rt.task_id '
        "WHERE target.tenant_id = ? AND target.ticket_no = ? AND t.state <> 'cancelled'",
        [await tenantId(), ticketNo],
      );
      if (sameRoom.length > 1) {
        await waitOnScreen(t, 'room-info.repair-tickets.screen');
        await scrollToAndTapId(t, 'room-info.repair-ticket.$ticketNo.row');
      }
    }
    await waitOnScreen(t, 'ticket.screen');
    currentTicketNo = ticketNo;
  }

  /// 房務待認領裡沒有 [roomNo] 的單就補一張，內容是 [content]（只建後端資料，不動畫面）。
  Future<void> ensurePoolTask(String roomNo, String content) async {
    final existing = await queryRows(
      'SELECT t.id FROM tasks t JOIN rooms r ON r.tenant_id = t.tenant_id AND r.id = t.room_id '
      "WHERE t.tenant_id = ? AND r.room_no = ? AND t.state = 'pool'",
      [await tenantId(), roomNo],
    );
    if (existing.isNotEmpty) return;
    await backend('createTask', [roomNo, content, 'other', 'housekeeping', null, 'pool', null, null, null]);
  }

  // ───────────────────────── 後端查詢 ─────────────────────────

  /// 以房號查唯一一張任務（不含工務單）的整列：id、state、assignee_id、type、inspection、est_min、
  /// worked_sec、hold_reason…（tasks 的全部欄位，欄名同資料表）。
  Future<Map<String, dynamic>> taskRowByRoomNo(String roomNo) async {
    final rows = await queryRows(
      'SELECT t.* FROM tasks t '
      'JOIN rooms r ON r.tenant_id = t.tenant_id AND r.id = t.room_id '
      "WHERE t.tenant_id = ? AND r.room_no = ? AND t.type <> 'repair'",
      [await tenantId(), roomNo],
    );
    if (rows.length != 1) throw StateError('房號「$roomNo」在後端有 ${rows.length} 筆任務，無法以房號唯一指認');
    return rows.single;
  }

  /// 以單號查工務單：repair_tickets 的全部欄位，加上 task_state（任務狀態）與 task_urgent。
  /// 工務單的 task id 在 `task_id`。
  Future<Map<String, dynamic>> ticketRow(String ticketNo) async =>
      (await backend('repairTicketRow', [ticketNo]) as Map).cast<String, dynamic>();

  /// 工務單所在的房號（公共區域的單回公共區域那間房的房號）。
  Future<String> roomNoOfTicket(String ticketNo) async {
    final rows = await queryRows(
      'SELECT r.room_no FROM repair_tickets rt '
      'JOIN rooms r ON r.tenant_id = rt.tenant_id AND r.id = rt.room_id '
      'WHERE rt.tenant_id = ? AND rt.ticket_no = ?',
      [await tenantId(), ticketNo],
    );
    if (rows.length != 1) throw StateError('單號「$ticketNo」在後端應恰有 1 張工務單，實際 ${rows.length} 張');
    return rows.single['room_no'] as String;
  }

  /// 以 [viewer] 的身分讀後端 API（[path] 接在 /api/v1 後面，例如 `/me/today`），回傳解析後的 JSON。
  Future<Map<String, dynamic>> getJson(String path, Staff viewer) async =>
      (await backend('getJson', [path, viewer]) as Map).cast<String, dynamic>();

  /// 後端 getManagerQueues（GET /me/manager-queues）以 [manager] 身分讀到的內容。
  Future<Map<String, dynamic>> managerQueues(Staff manager) => getJson('/me/manager-queues', manager);

  /// 後端 getMyToday（GET /me/today）以 [viewer] 身分讀到的內容。
  Future<Map<String, dynamic>> myToday(Staff viewer) => getJson('/me/today', viewer);

  /// 後端對這位員工送出的推播標題（outbox 裡 kind 是 push 的資料），新的在前。
  Future<List<String>> pushTitlesSentTo(Staff who) async =>
      (await backend('pushTitlesSentTo', [who['id']]) as List).cast<String>();
}
