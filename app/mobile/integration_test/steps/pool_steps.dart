// 「待認領」模組的步驟。每一句對應 specs/truth/features/ios-app/待認領/dsl.md 的一列，
// 語意以那一列的「App 實作語意」為準。
//
// 待認領有兩種池：房務池（單卡 id 是 `pool.card.<房號>`）與工務池（`engPool.item.<單號>.card`）。
// 員工只看自己部門那一池；主管的待認領多一個部門切換，停在哪一池記在手機本機的偏好裡。
// 列表是邊捲邊建的，排在後面的單卡一開始不在畫面的元素樹上，所以讀整份列表或找某張單卡時會先捲過一遍。
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tms_staff_app/features/manager/pool_dept_preference.dart';
import 'package:tms_staff_app/features/pool/pool_widgets.dart';

import '../support/app_hooks.dart';
import '../support/backend.dart';
import '../support/finders.dart';
import '../support/step_registry.dart';
import '../support/world.dart';

void registerPoolSteps(StepRegistry r) {
  _registerGiven(r);
  _registerWhen(r);
  _registerThen(r);
}

const _housekeeping = PoolDeptPreference.housekeeping;
const _engineering = PoolDeptPreference.engineering;

/// 每一池的分類磚：分類的鍵（id 中間那一段）對應磚上的字。
const _chipLabels = {
  _housekeeping: {'all': '全部', 'amenity': '備品', 'cleaning': '打掃', 'other': '其他'},
  _engineering: {'all': '全部', 'urgent': '急件', 'staff': '房務報修', 'desk': '櫃檯'},
};

/// 工務池的分類磚換成後端 listDeptPool 的查詢參數（房務池一律是 `category=<鍵>`）。
const _engineeringFilterQuery = {
  'urgent': 'urgent=true',
  'staff': 'source=staff_report',
  'desk': 'source=desk_forward',
};

/// 房務單卡資訊表的「項目」：單卡上那個元素的 id 尾段，以及後端 listDeptPool 該筆的對應欄位。
const _cardFields = {
  '來源': (suffix: 'subtitle', backendField: 'source'),
  '原因': (suffix: 'return-reason', backendField: 'returnReason'),
  '接手進度': (suffix: 'handoff-progress', backendField: 'handoverNote'),
  '說明': (suffix: 'rule-hit-tag', backendField: 'returnReason'),
};

const _ruleHitPrefix = '規則引擎命中：';

/// 未接超時標籤：畫面文字對應單卡上的 id 尾段與後端的提醒階段。
const _reminderTags = {
  '未接 · 已提醒同仁': (suffix: 'status-tag--unaccepted-notified-peer', stage: 'staff_reminded'),
  '未接 · 已通知主管': (suffix: 'status-tag--unaccepted-notified-manager', stage: 'manager_notified'),
};

const _claimButtonText = '認領這單';

// ───────────────────────── 兩種池的 id ─────────────────────────

String _idPrefix(String dept) => dept == _engineering ? 'engPool' : 'pool';

String _chipId(String dept, String key) => '${_idPrefix(dept)}.category.$key.chip';

String _emptyStateId(String dept) => '${_idPrefix(dept)}.empty-state';

/// 單卡底下各元素的 id 前綴（不含醒目標示的後綴）。[key] 是房號或工務單號。
String _cardChildPrefix(String dept, String key) => dept == _engineering ? 'engPool.item.$key' : 'pool.card.$key';

String _claimButtonId(String dept, String key) => '${_cardChildPrefix(dept, key)}.claim-button';

/// 比對單卡本身的 id，第一組是房號或工務單號。被通知帶過來、醒目標示的單卡 id 多一段 `--highlighted`。
RegExp _cardPattern(String dept) => dept == _engineering
    ? RegExp(r'^engPool\.item\.([^.]+)\.card(?:--highlighted)?$')
    : RegExp(r'^pool\.card\.(?!common-area-label$)([^.]+?)(?:--highlighted)?$');

final _sameFloorTagPattern = RegExp(r'^pool\.card\.([^.]+)\.same-floor-tag$');

String _itemKey(Map<String, dynamic> item, String dept) =>
    (dept == _engineering ? item['ticketNo'] : item['roomNo']) as String;

// ───────────────────────── 目前的部門、分類與後端回應 ─────────────────────────

/// 目前待認領看的是哪一池：員工是自己的部門；主管是手機本機記的那一池，還沒記過是房務。
Future<String> _currentDept(StepContext c) async {
  final viewer = c.world.requireLoggedIn();
  if (!World.isManager(viewer)) return viewer['dept'] as String;
  return await AppHooks.readPreference(PoolDeptPreference.key) ?? _housekeeping;
}

List<PoolFilterChip> _chipsOnScreen() =>
    [for (final e in find.byType(PoolFilterChip).evaluate()) e.widget as PoolFilterChip];

/// 畫面上選中的分類磚的鍵（`pool.category.<鍵>.chip` 中間那一段）；還沒畫出分類磚是 null。
String? _selectedCategoryKey() {
  final selected = _chipsOnScreen().where((chip) => chip.selected).toList();
  return selected.length == 1 ? selected.single.id.split('.')[2] : null;
}

/// 以目前登入者的身分讀後端 listDeptPool（GET /pool），帶上畫面現在選的分類；主管明帶 `dept`。
/// [dept] 省略時用 [_currentDept]。
Future<Map<String, dynamic>> _poolResponse(StepContext c, {String? dept}) async {
  final viewer = c.world.requireLoggedIn();
  final poolDept = dept ?? await _currentDept(c);
  final category = _selectedCategoryKey();
  final query = [
    if (World.isManager(viewer)) 'dept=$poolDept',
    if (category != null && category != 'all')
      poolDept == _engineering
          ? (_engineeringFilterQuery[category] ?? (throw StateError('工務池沒有分類「$category」')))
          : 'category=$category',
  ];
  return c.world.getJson(query.isEmpty ? '/pool' : '/pool?${query.join('&')}', viewer);
}

Future<List<Map<String, dynamic>>> _poolItems(StepContext c, {String? dept}) async =>
    ((await _poolResponse(c, dept: dept))['items'] as List? ?? const []).cast<Map<String, dynamic>>();

/// 以房號（沒有房號的單寫內容）指認一張房務任務：回傳單卡的鍵（房號，公共區域的單是「公共區域」）、
/// task id 與所在房間的類型。先當房號找，找不到再當內容找；同名不只一張時取還在待認領的那一張。
Future<({String key, String taskId, String? roomType})> _resolveHousekeepingCard(String task) async {
  final rows = await queryRows(
    'SELECT t.id, t.title, t.state, r.room_no, r.room_type FROM tasks t '
    'JOIN rooms r ON r.tenant_id = t.tenant_id AND r.id = t.room_id '
    "WHERE t.tenant_id = ? AND t.dept = 'housekeeping' AND (r.room_no = ? OR t.title = ?)",
    [await tenantId(), task, task],
  );
  var matched = rows.where((row) => row['room_no'] == task).toList();
  if (matched.isEmpty) matched = rows;
  if (matched.length > 1) matched = matched.where((row) => row['state'] == 'pool').toList();
  if (matched.length != 1) {
    throw StateError('「$task」在後端對到 ${matched.length} 張房務任務，無法以房號或內容唯一指認（查到：$rows）');
  }
  final row = matched.single;
  return (key: row['room_no'] as String, taskId: '${row['id']}', roomType: row['room_type'] as String?);
}

/// 後端 listDeptPool 回應裡 task id 是 [taskId] 的那一筆；等到它出現在回應裡為止。
Future<Map<String, dynamic>> _poolItemOf(StepContext c, String task, String taskId) async {
  Map<String, dynamic>? found;
  await eventuallyAsync(c.t, () async {
    found = (await _poolItems(c)).where((item) => item['taskId'] == taskId).firstOrNull;
    return found;
  }, isNotNull, reason: '後端 GET /pool 的回應裡沒有「$task」這張單');
  return found!;
}

// ───────────────────────── 捲動與讀畫面 ─────────────────────────

/// 待認領列表的捲動位置；畫面上沒有待認領列表是 null。
ScrollPosition? _poolScroll(WidgetTester t) {
  final scrollables = find.descendant(of: find.byType(PoolScrollView), matching: find.byType(Scrollable));
  if (scrollables.evaluate().isEmpty) return null;
  return t.state<ScrollableState>(scrollables.first).position;
}

/// 把待認領列表捲回最上面（分類磚、部門切換都在最上面）。
Future<void> _scrollPoolToTop(WidgetTester t) async {
  final position = _poolScroll(t);
  if (position != null && position.pixels > 0) {
    position.jumpTo(0);
    await t.pump();
  }
}

/// 從最上面一段一段往下捲，每停一次呼叫 [onStop]；[onStop] 回 true 就停在那裡，捲到底也停。
Future<void> _sweepPool(WidgetTester t, bool Function() onStop) async {
  final position = _poolScroll(t);
  if (position == null) {
    onStop();
    return;
  }
  position.jumpTo(0);
  await t.pump();
  for (var i = 0; i < 60; i++) {
    if (onStop() || position.pixels >= position.maxScrollExtent) return;
    position.jumpTo(math.min(position.pixels + position.viewportDimension * 0.7, position.maxScrollExtent));
    await t.pump();
  }
}

/// 整份列表裡 id 符合 [pattern] 的元素，取第一組（房號或單號），由上到下、不重複。讀完捲回最上面。
Future<List<String>> _keysInPool(WidgetTester t, RegExp pattern) async {
  final keys = <String>[];
  await _sweepPool(t, () {
    for (final match in idsMatching(t, pattern)) {
      final key = match.group(1)!;
      if (!keys.contains(key)) keys.add(key);
    }
    return false;
  });
  await _scrollPoolToTop(t);
  return keys;
}

/// 讓 [id] 出現在元素樹上：不在就往下捲著找，捲完還沒有就再等它一段時間（列表可能還在載入）。
Future<void> _reveal(WidgetTester t, String id) async {
  if (!exists(id)) await _sweepPool(t, () => exists(id));
  await waitFor(t, id);
}

/// 把 [key] 那張單卡捲進元素樹；整份列表都沒有就報錯。
Future<void> _revealCard(WidgetTester t, String dept, String key) async {
  final pattern = _cardPattern(dept);
  bool present() => idsMatching(t, pattern).any((match) => match.group(1) == key);
  final deadline = DateTime.now().add(screenTimeout);
  while (true) {
    await _sweepPool(t, present);
    if (present()) return;
    if (DateTime.now().isAfter(deadline)) {
      await _scrollPoolToTop(t);
      fail('待認領列表上找不到「$key」的單卡；畫面上有 ${await _keysInPool(t, pattern)}');
    }
    await t.pump(const Duration(milliseconds: 200));
  }
}


/// 等到 [id] 的文字含 [expected]。
Future<void> _expectLabelContains(WidgetTester t, String id, String expected) =>
    eventually(t, () => labelNow(t, id) ?? '', contains(expected), reason: '$id 應顯示含「$expected」的文字');


// ───────────────────────── 導頁 ─────────────────────────

/// 主管在已開著的待認領切到 [dept] 那一池，等列表以該部門載入完成。已經在那一池就不點。
Future<void> _switchDept(WidgetTester t, World world, String dept) async {
  await _scrollPoolToTop(t);
  final allChip = _chipId(dept, 'all');
  if (!exists(allChip)) {
    await tapId(t, 'pool.dept-switch.$dept');
  }
  await waitFor(t, allChip);
  await world.waitPoolLoaded(t);
}

/// 以 [who] 登入後打開房務部門的待認領並等載入完成；主管是切到待認領分頁再把部門切到房務。
Future<void> _openHousekeepingPool(StepContext c, Staff who) async {
  await c.world.ensureOnPool(c.t, who);
  if (World.isManager(who)) await _switchDept(c.t, c.world, _housekeeping);
}

void _requireManager(Staff who, String name, String why) {
  if (!World.isManager(who)) throw ArgumentError('$why，「$name」的角色是 ${who['role']}');
}

Future<String> _poolDeptKey(String chinese) async {
  final dept = await term('dept', chinese.trim());
  if (!PoolDeptPreference.isPoolDept(dept)) throw ArgumentError('待認領只有房務、工務兩池，收到：$chinese');
  return dept;
}

List<String> _splitList(String text) => [for (final part in text.trim().split('、')) part.trim()];

// ───────────────────────── Given ─────────────────────────

void _registerGiven(StepRegistry r) {
  r.def('{string} 已停用', (c) async {
    await backend('deactivateStaff', [c.world.staff(c.arg(0))['id']]);
  });

  // 主線不關行程：刪掉本機的部門選擇後讓 App 回到剛開、停在登入頁的狀態，再以這位主管登入。
  r.def('{string} 第一次在這台手機打開待認領', (c) async {
    final manager = c.world.staff(c.arg(0));
    _requireManager(manager, c.arg(0), '只有主管的待認領會記部門');
    await AppHooks.deletePreference(PoolDeptPreference.key);
    await c.world.restartApp(c.t);
    // 登入後停在主管首頁，還沒切到待認領。
    await c.world.ensureLoggedInAs(c.t, manager);
    expect(await AppHooks.readPreference(PoolDeptPreference.key), isNull,
        reason: '還沒打開待認領之前，這台手機不該有任何待認領部門紀錄');
  });
}

// ───────────────────────── When ─────────────────────────

void _registerWhen(StepRegistry r) {
  r.def('{string} 在 App 打開待認領', (c) async {
    await c.world.ensureOnPool(c.t, c.world.staff(c.arg(0)));
  });

  r.def('{string} 在 App 打開房務待認領', (c) async {
    await _openHousekeepingPool(c, c.world.staff(c.arg(0)));
  });

  r.def('{string} 在待認領切到 {string}', (c) async {
    final manager = c.world.staff(c.arg(0));
    _requireManager(manager, c.arg(0), '只有主管的待認領有部門切換');
    final dept = await _poolDeptKey(c.arg(1));
    await c.world.ensureOnPool(c.t, manager);
    await _switchDept(c.t, c.world, dept);
    // 不改後端；App 本機的部門選擇寫成該部門。
    await eventuallyAsync(c.t, () => AppHooks.readPreference(PoolDeptPreference.key), dept,
        reason: '切到「${c.arg(1)}」後，App 本機的部門選擇應寫成 $dept');
  });

  r.def('{string} 點選待認領分類 {string}', (c) async {
    await c.world.ensureOnPool(c.t, c.world.staff(c.arg(0)));
    final dept = await _currentDept(c);
    final labels = _chipLabels[dept]!;
    final key = labels.keys.where((k) => labels[k] == c.arg(1)).firstOrNull ??
        (throw ArgumentError('這一池沒有分類「${c.arg(1)}」（有：${labels.values.toList()}）'));
    await _scrollPoolToTop(c.t);
    await tapId(c.t, _chipId(dept, key));
    await eventually(c.t, _selectedCategoryKey, key, reason: '分類磚沒有停在「${c.arg(1)}」');
    await c.world.waitPoolLoaded(c.t);
  });

  r.def('{string} 點待認領空狀態的動作鈕', (c) async {
    await c.world.ensureOnPool(c.t, c.world.staff(c.arg(0)));
    final dept = await _currentDept(c);
    await tapId(c.t, '${_emptyStateId(dept)}.action');
    // 這顆按鈕就是把分類切回全部。
    await eventually(c.t, _selectedCategoryKey, 'all', reason: '按了空狀態的動作鈕，分類應切回「全部」');
    await c.world.waitPoolLoaded(c.t);
  });

  r.def('{string} 在 App 認領房務待認領的 {string}', (c) async {
    final t = c.t;
    final who = c.world.staff(c.arg(0));
    final task = c.arg(1);
    await _openHousekeepingPool(c, who);
    final card = await _resolveHousekeepingCard(task);
    final tenant = await tenantId();
    Future<Map<String, dynamic>> taskRow() async => (await queryRows(
          'SELECT state, assignee_id FROM tasks WHERE tenant_id = ? AND id = ?::uuid',
          [tenant, card.taskId],
        ))
            .single;
    Future<int> claimedByWho() async => (await queryRows(
          "SELECT id FROM task_events WHERE tenant_id = ? AND task_id = ?::uuid AND type = 'claimed' "
          'AND actor_id = ?::uuid',
          [tenant, card.taskId, who['id']],
        ))
            .length;

    final buttonId = _claimButtonId(_housekeeping, card.key);
    await _reveal(t, buttonId);
    final before = await taskRow();
    final claimedBefore = await claimedByWho();
    await c.world.markBeforeAction('認領 $task');
    await scrollToAndTapId(t, buttonId);

    // 等這次認領有結果：後端這張單離開待認領，或畫面跳出被擋下的對話框（離線）。
    // 按之前就已經被別人認領走的單，後端不會再變，等一小段讓這次請求跑完。
    final deadline = DateTime.now().add(before['state'] == 'pool' ? screenTimeout : const Duration(seconds: 2));
    while (DateTime.now().isBefore(deadline)) {
      await t.pump(const Duration(milliseconds: 100));
      if (blockingAlertIds.any(exists)) break;
      if (before['state'] == 'pool' && (await taskRow())['state'] != 'pool') break;
    }
    await t.pump(const Duration(milliseconds: 200));

    final after = await taskRow();
    if (before['state'] == 'pool' && after['assignee_id'] == who['id']) {
      // 成功：pool 轉為 accepted、負責人是他，並寫入一筆 claimed 事件。
      expect(after['state'], 'accepted', reason: '「$task」被「${c.arg(0)}」認領後，後端狀態應為 accepted');
      expect(await claimedByWho(), claimedBefore + 1, reason: '「$task」被「${c.arg(0)}」認領後，後端應多一筆他的 claimed 事件');
    } else {
      // 沒認領到（被擋下，或單早就是別人的）：任務與事件都不變。
      expect(after, before, reason: '「${c.arg(0)}」沒有認領到「$task」，後端這張單就不該變');
      expect(await claimedByWho(), claimedBefore, reason: '「${c.arg(0)}」沒有認領到「$task」，後端不該多出他的 claimed 事件');
    }
    if (!blockingAlertIds.any(exists)) await c.world.waitPoolLoaded(t);
  });
}

// ───────────────────────── Then ─────────────────────────

void _registerThen(StepRegistry r) {
  r.def(r'^待認領列表依序為 (.+)$', (c) async {
    final expected = _splitList(c.arg(0));
    final dept = await _currentDept(c);
    await c.world.waitPoolLoaded(c.t);
    await eventuallyAsync(c.t, () async => [for (final item in await _poolItems(c)) _itemKey(item, dept)], expected,
        reason: '後端 GET /pool（dept=$dept）的順序與劇本不符');
    await eventuallyAsync(c.t, () => _keysInPool(c.t, _cardPattern(dept)), expected, reason: '畫面單卡順序與劇本不符');
  });

  r.def('待認領目前的部門為 {string}', (c) async {
    final t = c.t;
    final dept = await _poolDeptKey(c.arg(0));
    final otherDept = dept == _engineering ? _housekeeping : _engineering;
    await c.world.waitPoolLoaded(t);
    await _scrollPoolToTop(t);

    // 標題下方有部門切換，而且停在這個部門。
    await waitFor(t, 'pool.dept-switch');
    await waitFor(t, 'pool.dept-switch.$dept');
    await eventually(t, () => isSelected(t, 'pool.dept-switch.$dept'), isTrue, reason: '部門切換沒有停在「${c.arg(0)}」');
    expect(isSelected(t, 'pool.dept-switch.$otherDept'), isFalse, reason: '部門切換不該同時選中另一個部門');

    // 分類磚是這個部門那一組，另一個部門的不在畫面上。
    final expectedChips = {for (final entry in _chipLabels[dept]!.entries) _chipId(dept, entry.key): entry.value};
    await eventually(t, () => {for (final chip in _chipsOnScreen()) chip.id: chip.label}, expectedChips,
        reason: '「${c.arg(0)}」待認領的分類磚不是該部門那一組');
    for (final chipId in expectedChips.keys) {
      await waitFor(t, chipId);
    }
    for (final key in _chipLabels[otherDept]!.keys) {
      expect(exists(_chipId(otherDept, key)), isFalse, reason: '畫面上不應出現另一個部門的分類磚 ${_chipId(otherDept, key)}');
    }

    // 列表內容與後端帶該部門 dept 的回應一致。
    final backendOrder = [for (final item in await _poolItems(c, dept: dept)) _itemKey(item, dept)];
    await eventuallyAsync(t, () => _keysInPool(t, _cardPattern(dept)), backendOrder,
        reason: '畫面列表與後端 GET /pool?dept=$dept 不一致');

    // App 本機的部門選擇等於該部門。
    await eventuallyAsync(t, () => AppHooks.readPreference(PoolDeptPreference.key), dept,
        reason: 'App 本機的部門選擇應為 $dept');
  });

  r.def('{string} 的單卡沒有搶單鈕', (c) async {
    final t = c.t;
    final task = c.arg(0);
    final dept = await _currentDept(c);
    await c.world.waitPoolLoaded(t);
    await _revealCard(t, dept, task);
    expect(exists(_claimButtonId(dept, task)), isFalse, reason: '「$task」的單卡不該有搶單鈕 ${_claimButtonId(dept, task)}');
    // 這一池整份列表都沒有任何可觸發認領的操作。
    var claimable = false;
    await _sweepPool(t, () {
      claimable = find.byType(PoolClaimButton).evaluate().isNotEmpty || textVisible(t, _claimButtonText);
      return claimable;
    });
    expect(claimable, isFalse, reason: '這個池不該有任何可觸發認領的操作，畫面上卻有「$_claimButtonText」');
    await _scrollPoolToTop(t);
    await _expectStillUnclaimed(dept, task);
  });

  r.def('{string} 的單卡有搶單鈕', (c) async {
    final t = c.t;
    final task = c.arg(0);
    final dept = await _currentDept(c);
    await c.world.waitPoolLoaded(t);
    final buttonId = _claimButtonId(dept, task);
    await _reveal(t, buttonId);
    expect(textsUnder(buttonId), contains(_claimButtonText), reason: '$buttonId 的文字應為「$_claimButtonText」');
    await _expectStillUnclaimed(dept, task);
  });

  r.def(r'^待認領列表中標示同樓層的單為 (.+)$', (c) async {
    final expected = _splitList(c.arg(0))..sort();
    await c.world.waitPoolLoaded(c.t);
    await eventuallyAsync(
        c.t,
        () async => [
              for (final item in await _poolItems(c))
                if (item['sameFloor'] == true) item['roomNo'] as String,
            ]..sort(),
        expected,
        reason: '後端 GET /pool 的 sameFloor 與劇本不符');
    await eventuallyAsync(c.t, () async => (await _keysInPool(c.t, _sameFloorTagPattern))..sort(), expected,
        reason: '畫面上有同樓層標示的單卡與劇本不符');
  });

  r.def('{string} 的單卡顯示以下資訊：', (c) async {
    final t = c.t;
    final task = c.arg(0);
    await c.world.waitPoolLoaded(t);
    final card = await _resolveHousekeepingCard(task);
    final item = await _poolItemOf(c, task, card.taskId);
    for (final row in c.table) {
      final field = requireCell(row, '項目');
      final value = requireCell(row, '值');
      final spec = _cardFields[field] ?? (throw ArgumentError('單卡資訊表的「項目」只支援 ${_cardFields.keys.toList()}，收到：$field'));
      final id = '${_cardChildPrefix(_housekeeping, card.key)}.${spec.suffix}';
      await _reveal(t, id);
      await _expectLabelContains(t, id, value);

      // 畫面上的值要跟後端 listDeptPool 這一筆一致。
      final backendValue = item[spec.backendField];
      if (field == '來源') {
        expect(backendValue, await term('poolSource', value), reason: '「$task」在後端 GET /pool 的 source 與單卡來源「$value」不一致');
      } else {
        expect('$backendValue', contains(value), reason: '「$task」在後端 GET /pool 的 ${spec.backendField} 與單卡「$field」不一致');
      }
      if (field == '說明') {
        final rules = await queryRows(
          'SELECT rule_hit FROM tasks WHERE tenant_id = ? AND id = ?::uuid',
          [await tenantId(), card.taskId],
        );
        expect(value, '$_ruleHitPrefix${rules.single['rule_hit']}',
            reason: '「$task」單卡的說明應為「$_ruleHitPrefix{規則名}」，規則名與後端 rule_hit 一致');
      }
    }
  });

  r.def('{string} 的單卡位置顯示 {string}', (c) async {
    final t = c.t;
    final task = c.arg(0);
    await c.world.waitPoolLoaded(t);
    final card = await _resolveHousekeepingCard(task);
    await _poolItemOf(c, task, card.taskId);
    await _revealCard(t, _housekeeping, card.key);
    // 位置標示要在這張單卡裡面，不是別張公共區域的單。
    final location = find.descendant(
      of: find.byWidgetPredicate((w) => w is PoolCard && w.id.startsWith('pool.card.${card.key}')),
      matching: byId('pool.card.common-area-label'),
    );
    await eventually(t, () => location.evaluate().length, 1, reason: '「$task」的單卡上應有位置標示 pool.card.common-area-label');
    expect(t.getSemantics(location.first).label, contains(c.arg(1)), reason: '「$task」的單卡位置應顯示「${c.arg(1)}」');
    expect(card.key, isNot(matches(r'^\d+$')), reason: '「$task」的單卡位置不該是房號');
    // 後端這張任務沒有房號：掛在公共區域的佔位房。
    expect(card.roomType, 'public_area', reason: '後端「$task」應掛在公共區域佔位房（room_type=public_area）');
  });

  r.def('待認領分類標籤顯示如下：', (c) async {
    final t = c.t;
    final dept = await _currentDept(c);
    if (dept != _housekeeping) throw ArgumentError('只有房務池的分類標籤有筆數節點，目前待認領停在 $dept');
    await c.world.waitPoolLoaded(t);
    await _scrollPoolToTop(t);
    final labels = _chipLabels[dept]!;
    final chips = {for (final chip in _chipsOnScreen()) chip.id: chip.label};
    for (final row in c.table) {
      final category = requireCell(row, '類別');
      final expected = intCell(row, '筆數') ?? (throw ArgumentError('資料表缺少必填欄位「筆數」：$row'));
      final key = labels.keys.where((k) => labels[k] == category).firstOrNull ??
          (throw ArgumentError('房務池沒有分類「$category」（有：${labels.values.toList()}）'));

      await eventuallyAsync(t, () async => ((await _poolResponse(c))['counts'] as Map?)?[key], expected,
          reason: '後端 GET /pool 的 counts.$key 與劇本不符');
      expect(chips[_chipId(dept, key)], category, reason: '分類磚 ${_chipId(dept, key)} 應顯示「$category」');
      final countId = 'pool.category.$key.count';
      if (expected == 0) {
        expect(exists(countId), isFalse, reason: '筆數 0 的分類「$category」畫面上不該有筆數節點 $countId');
      } else {
        await eventually(t, () => labelNow(t, countId)?.split('\n').first.trim(), '$expected',
            reason: '分類「$category」的筆數（$countId）與劇本不符');
      }
    }
  });

  r.def('待認領顯示空狀態 {string}', (c) async {
    final t = c.t;
    final dept = await _currentDept(c);
    await c.world.waitPoolLoaded(t);
    const id = 'pool.empty-state--no-active-staff';
    await waitFor(t, id);
    await _expectLabelContains(t, id, c.arg(0));
    // 搶單動作不可用：沒有任何單卡，也沒有搶單鈕。
    expect(await _keysInPool(t, _cardPattern(dept)), isEmpty, reason: '空狀態下不該有任何可搶的單卡');
    expect(find.byType(PoolClaimButton).evaluate(), isEmpty, reason: '空狀態下不該有搶單鈕');

    // 後端該部門沒有在職員工。
    final active = await queryRows(
      'SELECT name FROM staff_accounts WHERE tenant_id = ? AND dept = ? AND active = true',
      [await tenantId(), dept],
    );
    expect(active, isEmpty, reason: '後端 $dept 部門應沒有在職員工');
    expect((await _poolResponse(c))['activeStaffCount'], 0, reason: '後端 GET /pool 的 activeStaffCount 應為 0');
  });

  r.def('待認領空狀態顯示標題 {string} 與說明 {string}', (c) async {
    final t = c.t;
    final dept = await _currentDept(c);
    await c.world.waitPoolLoaded(t);
    final id = _emptyStateId(dept);
    try {
      await waitFor(t, id);
    } on TestFailure {
      fail('等不到 $id；此時畫面上的單卡：${await _keysInPool(t, _cardPattern(dept))}');
    }
    await _expectLabelContains(t, id, c.arg(0));
    await _expectLabelContains(t, id, c.arg(1));
    // 這個空狀態代表目前選的分類在後端一張單都沒有。
    await eventuallyAsync(t, () => _poolItems(c), isEmpty, reason: '畫面是空狀態，後端 GET /pool 卻還有單');
  });

  r.def('待認領空狀態的動作鈕是 {string}', (c) async {
    final actionId = '${_emptyStateId(await _currentDept(c))}.action';
    await waitFor(c.t, actionId);
    await _expectLabelContains(c.t, actionId, c.arg(0));
  });

  r.def('待認領空狀態沒有動作鈕', (c) async {
    final id = _emptyStateId(await _currentDept(c));
    await c.world.waitPoolLoaded(c.t);
    await waitFor(c.t, id);
    expect(exists('$id.action'), isFalse, reason: '空狀態底下不該有動作鈕 $id.action');
  });

  r.def('{string} 的單卡標示為 {string}', (c) async {
    final t = c.t;
    final task = c.arg(0);
    final tag = _reminderTags[c.arg(1)] ??
        (throw ArgumentError('未接超時標籤只有兩段（${_reminderTags.keys.toList()}），收到：${c.arg(1)}'));
    await c.world.waitPoolLoaded(t);
    final card = await _resolveHousekeepingCard(task);
    final item = await _poolItemOf(c, task, card.taskId);
    final id = '${_cardChildPrefix(_housekeeping, card.key)}.${tag.suffix}';
    await _reveal(t, id);
    await _expectLabelContains(t, id, c.arg(1));
    expect(item['reminderStage'], tag.stage, reason: '「$task」在後端的未接提醒階段與標籤「${c.arg(1)}」不一致');
  });
}

/// 後端這張單仍是待認領、沒有負責人。[task] 在工務池是工務單號，在房務池是房號。
Future<void> _expectStillUnclaimed(String dept, String task) async {
  final tenant = await tenantId();
  final rows = dept == _engineering
      ? await queryRows(
          'SELECT t.state, t.assignee_id FROM repair_tickets rt '
          'JOIN tasks t ON t.tenant_id = rt.tenant_id AND t.id = rt.task_id '
          'WHERE rt.tenant_id = ? AND rt.ticket_no = ?',
          [tenant, task],
        )
      : await queryRows(
          'SELECT t.state, t.assignee_id FROM tasks t '
          'JOIN rooms r ON r.tenant_id = t.tenant_id AND r.id = t.room_id '
          "WHERE t.tenant_id = ? AND r.room_no = ? AND t.dept = 'housekeeping'",
          [tenant, task],
        );
  expect(rows, hasLength(1), reason: '後端應剛好一張「$task」的單');
  expect(rows.single['state'], 'pool', reason: '後端「$task」應仍是待認領（pool）');
  expect(rows.single['assignee_id'], isNull, reason: '後端「$task」應沒有負責人');
}
