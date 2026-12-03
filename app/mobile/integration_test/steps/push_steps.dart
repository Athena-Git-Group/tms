// 「推播」模組的步驟。每一句對應 specs/truth/features/ios-app/推播/dsl.md 的一列，
// 語意以那一列的「App 實作語意」為準。
//
// 主線不經手機系統：「收到一則推播」只把 payload 準備好放進 World.bag，
// 「點開這則推播」才從 iOS 原生層用的同一條 MethodChannel 送進 App。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tms_staff_app/features/manager/pool_dept_preference.dart';

import '../support/app_hooks.dart';
import '../support/backend.dart';
import '../support/finders.dart';
import '../support/step_registry.dart';
import '../support/world.dart';

void registerPushSteps(StepRegistry r) {
  _registerGiven(r);
  _registerWhen(r);
  _registerThen(r);
}

// ───────────────────────── 暫存狀態（World.bag 的鍵） ─────────────────────────

/// 「這則推播」的 payload。
const _pendingPushKey = 'push.pendingPayload';

/// 目前在看通知中心的員工；通知中心的 Then 用他查後端。
const _viewerKey = 'push.notificationViewer';

Staff _viewer(StepContext c) => (c.world.bag[_viewerKey] as Staff?) ?? c.world.requireLoggedIn();

// ───────────────────────── 推播 payload ─────────────────────────

var _pushSequence = 0;

/// 組一則推播的 payload。鍵與值跟 Appium 線寫進 simctl push 檔的一樣（`aps` 加上 `dest`、`room`、
/// `taskId`、`highlight`、`dept`、`highlightTaskId`），iOS 原生層會把整包原樣轉給 Dart。
/// 另外帶一個每則都不同的訊息編號：App 把 5 秒內訊息編號相同的推播當成重複而略過。
Map<String, Object?> _pushPayload(
  String title,
  String dest, {
  String? room,
  String? taskId,
  String? highlight,
  String? dept,
  String? highlightTaskId,
}) =>
    {
      'aps': {
        'alert': {'title': title, 'body': ''},
        'sound': 'default',
      },
      'gcm.message_id': 'bdd-${DateTime.now().microsecondsSinceEpoch}-${_pushSequence++}',
      'dest': dest,
      'room': ?room,
      'taskId': ?taskId,
      'highlight': ?highlight,
      'dept': ?dept,
      'highlightTaskId': ?highlightTaskId,
    };

final _destTaskPage = RegExp(r'^(\d+) 的任務頁$');
final _destPoolHighlight = RegExp(r'^待認領並標亮 (\d+)$');
final _destDeptPoolHighlight = RegExp(r'^(房務|工務)待認領並標亮 (\S+)$');
final _destTicketDetail = RegExp(r'^(\S+) 的工務單詳情$');

/// 這間房在後端的任務 id（含工務單的任務）；可用 [state] 限定狀態。
Future<List<String>> _taskIdsOfRoom(String roomNo, {String? state}) async {
  final rows = await queryRows(
    'SELECT t.id FROM tasks t JOIN rooms r ON r.tenant_id = t.tenant_id AND r.id = t.room_id '
    'WHERE t.tenant_id = ? AND r.room_no = ?${state == null ? '' : ' AND t.state = ?'}',
    [await tenantId(), roomNo, ?state],
  );
  return [for (final row in rows) '${row['id']}'];
}


/// 這張工務單不存在就在工務待認領補一張，回傳它的 task id。房號取推播標題開頭的數字，
/// 沒有就是公共區域；標題含「急件」就建成急件。報修人用劇本裡的房務員工。
Future<String> _ensurePoolRepairTicket(StepContext c, String ticketNo, String title) async {
  final existing = await queryRows(
    'SELECT task_id FROM repair_tickets WHERE tenant_id = ? AND ticket_no = ?',
    [await tenantId(), ticketNo],
  );
  if (existing.isNotEmpty) return '${existing.first['task_id']}';
  final reporter = c.world.staffByName['阿美'] ??
      c.world.staffByName.values.firstWhere(
        (s) => s['dept'] == 'housekeeping' && !World.isManager(s),
        orElse: () => throw StateError('要補建工務單「$ticketNo」，但劇本裡沒有可以當報修人的房務員工'),
      );
  final roomNo = RegExp(r'^(\d+)\s').firstMatch(title)?.group(1) ?? publicAreaRoomNo;
  final id = await backend('createRepairTicket', [
    ticketNo,
    roomNo,
    'other',
    'pool',
    reporter,
    null,
    null,
    title.contains('急件'),
  ]);
  return '$id';
}

Future<Map<String, Object?>> _payloadForDestination(StepContext c, String title, String destination) async {
  if (_destDeptPoolHighlight.firstMatch(destination) case final m?) {
    final dept = await term('dept', m.group(1)!);
    final key = m.group(2)!;
    final String highlightTaskId;
    if (dept == 'engineering') {
      highlightTaskId = await _ensurePoolRepairTicket(c, key, title);
    } else {
      await c.world.ensurePoolTask(key, title);
      final pool = await _taskIdsOfRoom(key, state: 'pool');
      if (pool.length != 1) throw StateError('房號「$key」在待認領池裡應剛好一張任務，實際 ${pool.length}');
      highlightTaskId = pool.single;
    }
    return _pushPayload(title, 'pool', highlight: key, dept: dept, highlightTaskId: highlightTaskId);
  }
  if (_destTaskPage.firstMatch(destination) case final m?) {
    final room = m.group(1)!;
    final tasks = await _taskIdsOfRoom(room);
    return _pushPayload(title, 'task', room: room, taskId: tasks.length == 1 ? tasks.single : null);
  }
  if (_destPoolHighlight.firstMatch(destination) case final m?) {
    final room = m.group(1)!;
    await c.world.ensurePoolTask(room, title);
    return _pushPayload(title, 'pool', highlight: room);
  }
  if (_destTicketDetail.firstMatch(destination) case final m?) {
    final ticket = await c.world.ticketRow(m.group(1)!);
    return _pushPayload(title, 'ticket', taskId: '${ticket['task_id']}');
  }
  if (destination == '首頁') return _pushPayload(title, 'home');
  if (destination == '待認領') return _pushPayload(title, 'pool');
  throw ArgumentError('認不得的去處字串：「$destination」');
}

// ───────────────────────── 通知中心的資料準備 ─────────────────────────

/// 「今天 HH:mm」或「{日期} HH:mm」換成時刻。日期可寫 今天、昨天、前天、明天、`M/D`（今年；
/// 比今天晚就算去年）或 `yyyy-MM-dd`。
DateTime _parseNotificationMoment(String text, DateTime today) {
  final parts = text.trim().split(RegExp(r'\s+'));
  if (parts.length != 2) throw ArgumentError('時刻格式須為「今天 HH:mm」或「{日期} HH:mm」，實際=$text');
  final time = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(parts[1]);
  if (time == null) throw ArgumentError('時刻的時間須為 HH:mm，實際=$text');
  final day = DateTime(today.year, today.month, today.day);
  final DateTime date;
  switch (parts[0]) {
    case '今天':
      date = day;
    case '昨天':
      date = DateTime(day.year, day.month, day.day - 1);
    case '前天':
      date = DateTime(day.year, day.month, day.day - 2);
    case '明天':
      date = DateTime(day.year, day.month, day.day + 1);
    default:
      if (RegExp(r'^(\d{1,2})/(\d{1,2})$').firstMatch(parts[0]) case final m?) {
        final candidate = DateTime(day.year, int.parse(m.group(1)!), int.parse(m.group(2)!));
        date = candidate.isAfter(day) ? DateTime(candidate.year - 1, candidate.month, candidate.day) : candidate;
      } else {
        final parsed = DateTime.parse(parts[0]);
        date = DateTime(parsed.year, parsed.month, parsed.day);
      }
  }
  return DateTime(date.year, date.month, date.day, int.parse(time.group(1)!), int.parse(time.group(2)!));
}

/// 依標題的文案格式推出 notifications.event（跟後端各種推播事件的標題格式對應）。
String _eventForTitle(String title) {
  if (title.startsWith('新需求 · ') || title.endsWith('已附交代退回待接池')) return 'pool_new_request';
  if (title.contains('查房通過')) return 'inspection_passed';
  if (title.contains('查房退回')) return 'inspection_failed';
  if (title.endsWith('已修好')) return 'repair_completed';
  if (title.contains('急件報修')) return 'repair_urgent';
  if (title.contains('還沒人接')) return 'unclaimed_reminder_staff';
  if (title.endsWith('已通知主管')) return 'unclaimed_reminder_manager';
  if (title.contains('已由住客撤回')) return 'guest_withdrew';
  if (title.contains('已被主管作廢')) return 'task_cancelled';
  if (title.contains('已改派給')) return 'reassigned_away';
  if (title.contains('主管改派一單給您')) return 'reassigned_to_me';
  if (title.contains('需要接手')) return 'leave_takeover';
  if (title.contains('退回待認領交給下一班')) return 'shift_end_returned';
  if (title.contains('班末仍中斷')) return 'shift_end_still_interrupted';
  if (title.contains('主管回覆了您的提問')) return 'kb_reply';
  if (title.startsWith('回答被評為沒幫助')) return 'kb_unhelpful';
  throw ArgumentError('通知標題「$title」對不上任何一種推播事件的標題格式，無法推導 notifications.event；'
      '請確認標題文案，或把新的標題格式補進 push_steps.dart 的對照');
}

/// 通知點下去的去處：標題開頭是房號、而且那間房剛好一張任務時去那張任務，否則回首頁。
Future<Map<String, Object?>> _targetForTitle(String title) async {
  final room = RegExp(r'^(\d+)\s').firstMatch(title)?.group(1);
  if (room != null) {
    final tasks = await _taskIdsOfRoom(room);
    if (tasks.length == 1) return {'kind': 'task', 'taskId': tasks.single};
  }
  return {'kind': 'home'};
}

// ───────────────────────── 通知中心的畫面與後端查詢 ─────────────────────────

final _itemTitleId = RegExp(r'^notification\.item\.(.+)\.title$');
final _itemAnyId = RegExp(r'^notification\.item\.');

/// 這位員工標題是 [title] 的那一則通知（id、read_at、target）；不是剛好一則就報錯。
Future<Map<String, dynamic>> _notificationRow(Staff who, String title) async {
  final rows = await queryRows(
    'SELECT id, read_at, target::text AS target FROM notifications '
    'WHERE tenant_id = ? AND recipient_staff_id = ?::uuid AND title = ?',
    [await tenantId(), who['id'], title],
  );
  if (rows.length != 1) {
    throw StateError('預期「${who['name']}」有剛好一則標題為「$title」的通知，實際 ${rows.length} 則。'
        'Given 的通知表是否漏建或標題重複？');
  }
  return rows.single;
}

Future<int> _unreadCount(Staff who) async => (await queryRows(
      'SELECT id FROM notifications WHERE tenant_id = ? AND recipient_staff_id = ?::uuid AND read_at IS NULL',
      [await tenantId(), who['id']],
    ))
        .length;

DateTime _asLocalTime(Object? value) =>
    (value is num ? DateTime.fromMillisecondsSinceEpoch(value.toInt()) : DateTime.parse('$value')).toLocal();

/// 等通知中心的列表載入完成（載入圈消失）；載入失敗直接報錯。
Future<void> _waitNotificationsLoaded(WidgetTester t) async {
  await waitOnScreen(t, 'notification.screen');
  final loading = find.descendant(of: byId('notification.screen'), matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'CupertinoActivityIndicator'));
  await eventually(t, () => loading.evaluate().isEmpty, isTrue, reason: '通知中心一直在載入');
  final failed = find.descendant(of: byId('notification.screen'), matching: find.text('載入失敗，請稍後再試'));
  if (failed.evaluate().isNotEmpty) fail('通知中心載入失敗');
}

/// 以該員工登入後點分頁列的「通知」，等列表載入完成。
Future<void> _openNotificationCenter(StepContext c, String staffName) async {
  final staff = c.world.staff(staffName);
  c.world.bag[_viewerKey] = staff;
  await c.world.ensureLoggedInAs(c.t, staff);
  if (!onScreen('notification.screen')) {
    if (!tabOnScreen('通知')) await c.world.ensureOnHome(c.t, staff);
    await tapTab(c.t, '通知');
  }
  await _waitNotificationsLoaded(c.t);
}

/// 某個分組（today 或 earlier）裡的通知，由上到下：通知 id 與畫面上看到的標題文字。
List<({String id, String title})> _itemsInGroup(WidgetTester t, String groupKey) {
  final section = byId('notification.group.$groupKey.section');
  return [
    for (final match in idsMatching(t, _itemTitleId))
      if (find.descendant(of: section, matching: byId(match.group(0)!)).evaluate().isNotEmpty)
        (id: match.group(1)!, title: textsUnder(match.group(0)!).join()),
  ];
}

// ───────────────────────── Given ─────────────────────────

void _registerGiven(StepRegistry r) {
  r.def('{string} 收到一則推播 {string}，去處為 {string}', (c) async {
    await c.world.ensureLoggedInAs(c.t, c.world.staff(c.arg(0)));
    c.world.bag[_pendingPushKey] = await _payloadForDestination(c, c.arg(1), c.arg(2));
  });

  r.def('{string} 的通知中心已有以下通知：', (c) async {
    final staff = c.world.staff(c.arg(0));
    c.world.bag[_viewerKey] = staff;
    final today = AppHooks.deviceNow();
    for (final row in c.table) {
      final title = requireCell(row, '標題');
      await backend('createNotification', [
        staff['id'],
        _eventForTitle(title),
        title,
        isoWithOffset(_parseNotificationMoment(requireCell(row, '時刻'), today)),
        cell(row, '已讀') == '是',
        await _targetForTitle(title),
      ]);
    }
  });

  r.def('{string} 已在 App 打開通知中心', (c) async {
    await _openNotificationCenter(c, c.arg(0));
  });
}

// ───────────────────────── When ─────────────────────────

void _registerWhen(StepRegistry r) {
  r.def('{string} 點開這則推播', (c) async {
    final staff = c.world.staff(c.arg(0));
    final payload = (c.world.bag[_pendingPushKey] as Map<String, Object?>?) ??
        (throw StateError('還沒有準備任何推播——劇本是否漏了「收到一則推播」？'));
    await c.world.ensureLoggedInAs(c.t, staff);
    await AppHooks.openPush(c.t, payload);
    // 等 App 完成導頁：依去處等對應的畫面出現在最上層。
    switch (payload['dest']) {
      case 'task':
        await waitOnScreen(c.t, 'task.screen');
      case 'ticket':
        await waitOnScreen(c.t, 'ticket.screen');
      case 'pool':
        await waitOnScreen(c.t, _poolScreenId(staff));
        await c.world.waitPoolLoaded(c.t);
      case 'home':
        await waitOnScreen(c.t, World.landingId(staff));
    }
  });

  r.def('{string} 在 App 打開通知中心', (c) async {
    await _openNotificationCenter(c, c.arg(0));
  });

  r.def('{string} 在通知中心點選 {string}', (c) async {
    final staff = c.world.staff(c.arg(0));
    final title = c.arg(1);
    await _waitNotificationsLoaded(c.t);
    final row = await _notificationRow(staff, title);
    await c.world.markBeforeAction('在通知中心點選「$title」');
    await scrollToAndTapId(c.t, 'notification.item.${row['id']}.title');
    await eventuallyAsync(c.t, () async => (await _notificationRow(staff, title))['read_at'], isNotNull,
        reason: '點選通知「$title」後，後端應把它標為已讀');
    // 等 App 完成導頁：這幾種去處都會離開通知中心。
    final target = row['target'] == null ? null : jsonDecode(row['target'] as String);
    if (target is Map && const ['task', 'ticket', 'home', 'pool'].contains(target['kind'])) {
      await eventually(c.t, () => onScreen('notification.screen'), isFalse,
          reason: '點選通知「$title」後 App 沒有離開通知中心（去處：$target）');
    }
  });

  r.def('{string} 在通知中心點「全部標為已讀」', (c) async {
    final staff = c.world.staff(c.arg(0));
    await _waitNotificationsLoaded(c.t);
    await c.world.markBeforeAction('在通知中心點「全部標為已讀」');
    await scrollToAndTapId(c.t, 'notification.mark-all-read-button');
    await eventuallyAsync(c.t, () => _unreadCount(staff), 0, reason: '「全部標為已讀」後，後端「${c.arg(0)}」不該還有未讀通知');
  });
}

// ───────────────────────── Then ─────────────────────────

const _homeShells = {'房務首頁': 'home.screen', '工務首頁': 'engHome.screen', '主管首頁': 'manager.home'};

final _screenPoolHighlighted = RegExp(r'^待認領，(\S+) 標亮$');
final _screenDeptPoolHighlighted = RegExp(r'^待認領，部門為(房務|工務)，(\S+) 標亮$');

/// 待認領分頁最外層的 id：工務員工是 engPool.screen，房務員工與主管是 pool.screen。
String _poolScreenId(Staff who) =>
    World.isEngineering(who) && !World.isManager(who) ? 'engPool.screen' : 'pool.screen';


/// 標亮的單卡在可視範圍內並有標亮樣式（id 帶 `--highlighted`），而且後端這張單真的在待認領。
Future<void> _expectHighlighted(StepContext c, {required bool engineering, required String key}) async {
  final cardId = engineering ? 'engPool.item.$key.card' : 'pool.card.$key';
  await waitOnScreen(c.t, '$cardId--highlighted');
  expect(exists(cardId), isFalse, reason: '$cardId 應該是標亮樣式，卻同時找得到沒有標亮的那一張');
  if (engineering) {
    expect((await c.world.ticketRow(key))['task_state'], 'pool', reason: '被標亮的工務單「$key」在後端應該在待認領');
  } else {
    expect(await _taskIdsOfRoom(key, state: 'pool'), isNotEmpty, reason: '被標亮的「$key」在後端應該有待認領的任務');
  }
}

Future<void> _expectHomeShell(StepContext c, String homeChinese) async {
  final staff = c.world.requireLoggedIn();
  final expected = _homeShells.entries.firstWhere((e) => e.value == World.landingId(staff)).key;
  expect(homeChinese, expected,
      reason: '登入者「${staff['name']}」的角色是 ${staff['role']}、部門是 ${staff['dept']}，依分流應停在「$expected」');
  final shell = _homeShells[homeChinese]!;
  await waitOnScreen(c.t, shell);
  if (World.isManager(staff)) {
    await c.world.waitManagerHomeLoaded(c.t, staff);
    final mine = World.managerQueuesFor(staff);
    for (final queue in managerQueueTitles.keys.where((q) => !mine.contains(q))) {
      expect(exists('manager.home.tile.$queue'), isFalse,
          reason: '「${staff['name']}」的主管首頁只該有 $mine，卻找得到 manager.home.tile.$queue');
    }
  } else if (World.isEngineering(staff)) {
    await waitFor(c.t, 'engHome.progress.in-hand-count');
  } else {
    await waitFor(c.t, 'home.progress.cleaned-ratio');
  }
  for (final other in _homeShells.values.where((id) => id != shell)) {
    expect(exists(other), isFalse, reason: '停在「$homeChinese」時不該同時找得到 $other');
  }
}

Future<void> _expectTicketDetail(StepContext c, String ticketNo) async {
  final viewer = c.world.requireLoggedIn();
  await waitOnScreen(c.t, 'ticket.screen');
  final roomNo = await c.world.roomNoOfTicket(ticketNo);
  if (World.isManager(viewer) || World.isEngineering(viewer)) {
    // 工務視角與主管視角的詳情不顯示單號，以標題區的地點對上後端這張單的房號為準。
    await waitFor(c.t, 'ticket.hero.where');
    await eventually(c.t, () => semanticsOf(c.t, 'ticket.hero.where').label, roomNo,
        reason: '預期停在 $ticketNo 的工務單詳情頁（房號 $roomNo）');
  } else {
    await waitForText(c.t, ticketNo);
    await waitForText(c.t, roomNo);
  }
  expect(onScreen('task.screen'), isFalse, reason: '預期停在 $ticketNo 的工務單詳情頁，但最上層是任務頁（task.screen）');
  if (World.isManager(viewer)) {
    // 主管視角：不是處理人就沒有工務的操作鈕；已完修的單底部是驗收的兩顆按鈕。
    final ticket = await c.world.ticketRow(ticketNo);
    final assignee = await queryRows(
      'SELECT assignee_id FROM tasks WHERE tenant_id = ? AND id = ?::uuid',
      [await tenantId(), ticket['task_id']],
    );
    if ('${assignee.single['assignee_id']}' != '${viewer['id']}') {
      for (final workerButton in const [
        'ticket.claim-button',
        'ticket.start-button',
        'ticket.complete-button',
        'ticket.release-to-pool-button',
        'ticket.withdraw-button',
      ]) {
        expect(exists(workerButton), isFalse, reason: '主管視角的工務單詳情不該有 $workerButton');
      }
    }
    if (ticket['task_state'] == 'done') await waitFor(c.t, 'managerTicket.pass-button');
  }
}

void _registerThen(StepRegistry r) {
  r.def('App 停在 {string}', (c) async {
    final screen = c.arg(0);
    if (_screenDeptPoolHighlighted.firstMatch(screen) case final m?) {
      final dept = await term('dept', m.group(1)!);
      final engineering = dept == 'engineering';
      final otherDept = engineering ? 'housekeeping' : 'engineering';
      await waitOnScreen(c.t, 'pool.screen');
      await c.world.waitPoolLoaded(c.t);
      await waitFor(c.t, 'pool.dept-switch.$dept');
      await eventually(c.t, () => isSelected(c.t, 'pool.dept-switch.$dept'), isTrue,
          reason: '待認領的部門切換應停在 $dept');
      expect(isSelected(c.t, 'pool.dept-switch.$otherDept'), isFalse, reason: '待認領的部門切換不該同時停在 $otherDept');
      await _expectHighlighted(c, engineering: engineering, key: m.group(2)!);
      await eventuallyAsync(c.t, () => AppHooks.readPreference(PoolDeptPreference.key), dept,
          reason: 'App 本機的待認領部門選擇應改成 $dept');
      // 分類磚是該部門那一組：房務的是 pool.category.*、工務的是 engPool.category.*。
      final own = RegExp(engineering ? r'^engPool\.category\.' : r'^pool\.category\.');
      final other = RegExp(engineering ? r'^pool\.category\.' : r'^engPool\.category\.');
      await eventually(c.t, () => idsMatching(c.t, own), isNotEmpty, reason: '待認領應顯示 $dept 那一組分類磚');
      expect(idsMatching(c.t, other), isEmpty, reason: '待認領不該顯示 $otherDept 那一組分類磚');
    } else if (_homeShells.containsKey(screen)) {
      await _expectHomeShell(c, screen);
    } else if (_screenPoolHighlighted.firstMatch(screen) case final m?) {
      final viewer = c.world.requireLoggedIn();
      await waitOnScreen(c.t, _poolScreenId(viewer));
      await c.world.waitPoolLoaded(c.t);
      await _expectHighlighted(c, engineering: _poolScreenId(viewer) == 'engPool.screen', key: m.group(1)!);
    } else if (_destTaskPage.firstMatch(screen) case final m?) {
      final room = m.group(1)!;
      await waitOnScreen(c.t, 'task.screen');
      await waitFor(c.t, 'task.nav.$room');
      c.world.currentTaskRoomNo = room;
    } else if (_destTicketDetail.firstMatch(screen) case final m?) {
      await _expectTicketDetail(c, m.group(1)!);
    } else if (screen == '首頁') {
      await waitOnScreen(c.t, World.landingId(c.world.requireLoggedIn()));
    } else if (screen == '待認領') {
      await waitOnScreen(c.t, _poolScreenId(c.world.requireLoggedIn()));
      await c.world.waitPoolLoaded(c.t);
    } else {
      throw ArgumentError('認不得的畫面字串：「$screen」');
    }
  });

  r.def('任務頁提示可以恢復 {string}', (c) async {
    final room = c.arg(0);
    await waitOnScreen(c.t, 'task.screen');
    await waitFor(c.t, 'task.nav.$room');
    await waitFor(c.t, 'task.resume-banner');
    await waitFor(c.t, 'task.status-row.resume-button');
    expect(await isEnabled(c.t, 'task.status-row.resume-button'), isTrue, reason: '恢復按鈕應該可以點');
    expect((await c.world.taskRowByRoomNo(room))['state'], 'interrupted', reason: '只是提示可以恢復，後端「$room」應仍為已中斷');
  });

  r.def(r'^通知中心「(今天|更早)」分組依序包含 (.+)$', (c) async {
    final groupName = c.arg(0);
    final expected = [for (final piece in c.arg(1).split('、')) piece.trim()];
    final groupKey = groupName == '今天' ? 'today' : 'earlier';
    await _waitNotificationsLoaded(c.t);
    await waitFor(c.t, 'notification.group.$groupKey.section');
    await eventually(c.t, () => [for (final item in _itemsInGroup(c.t, groupKey)) item.title], expected,
        reason: '通知中心「$groupName」分組的標題順序不符');

    // 與後端一致：同一批通知依 created_at 新到舊的順序相同，日期也真的落在這一組。
    final today = AppHooks.deviceNow();
    final backendIds = <String>[];
    final backendTitles = <String>[];
    for (final row in await queryRows(
      'SELECT id, title, created_at FROM notifications '
      'WHERE tenant_id = ? AND recipient_staff_id = ?::uuid ORDER BY created_at DESC',
      [await tenantId(), _viewer(c)['id']],
    )) {
      final title = row['title'] as String;
      if (!expected.contains(title)) continue;
      backendIds.add('${row['id']}');
      backendTitles.add(title);
      final created = _asLocalTime(row['created_at']);
      final isToday = created.year == today.year && created.month == today.month && created.day == today.day;
      expect(isToday, groupKey == 'today',
          reason: '通知「$title」的 created_at 是 $created，不該落在「$groupName」分組（今天是 $today）');
    }
    expect(backendTitles, expected, reason: '後端 notifications 依 created_at 新到舊的順序不符');
    expect([for (final item in _itemsInGroup(c.t, groupKey)) item.id], backendIds,
        reason: '通知中心「$groupName」分組列出的通知與後端的不是同一批');
  });

  r.def('{string} 的通知顯示未讀藍點', (c) async {
    final title = c.arg(0);
    final row = await _notificationRow(_viewer(c), title);
    await _waitNotificationsLoaded(c.t);
    await waitOnScreen(c.t, 'notification.item.${row['id']}.unread-dot');
    expect(row['read_at'], isNull, reason: '後端通知「$title」已有 read_at，不該顯示未讀藍點');
  });

  r.def('{string} 的通知沒有未讀藍點', (c) async {
    final title = c.arg(0);
    final viewer = _viewer(c);
    final row = await _notificationRow(viewer, title);
    await waitGone(c.t, 'notification.item.${row['id']}.unread-dot');
    await eventuallyAsync(c.t, () async => (await _notificationRow(viewer, title))['read_at'], isNotNull,
        reason: '後端通知「$title」的 read_at 仍是空的，尚未標記已讀');
  });

  r.def('通知中心沒有「全部標為已讀」', (c) async {
    await _waitNotificationsLoaded(c.t);
    await waitGone(c.t, 'notification.mark-all-read-button');
    expect(await _unreadCount(_viewer(c)), 0, reason: '後端還有未讀通知，不該收掉「全部標為已讀」');
  });

  r.def('通知中心顯示空狀態 {string}', (c) async {
    await _waitNotificationsLoaded(c.t);
    await waitFor(c.t, 'notification.empty-state');
    final shown = '${semanticsOf(c.t, 'notification.empty-state').label} ${textsUnder('notification.empty-state').join(' ')}';
    expect(shown, contains(c.arg(0)), reason: '通知中心的空狀態文字不符');
    expect(idsMatching(c.t, _itemAnyId), isEmpty, reason: '通知中心顯示空狀態時不該有通知項目');
    final rows = await queryRows(
      'SELECT id FROM notifications WHERE tenant_id = ? AND recipient_staff_id = ?::uuid',
      [await tenantId(), _viewer(c)['id']],
    );
    expect(rows, isEmpty, reason: '畫面是空狀態，後端卻有這位員工的通知');
  });
}
