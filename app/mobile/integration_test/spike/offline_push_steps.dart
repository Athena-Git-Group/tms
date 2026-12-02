import 'package:flutter_test/flutter_test.dart';
import 'package:tms_staff_app/core/connection_status.dart';

import 'bdd_runner.dart';
import 'world.dart';

String? _cell(Map<String, String> row, String column) {
  final value = row[column]?.trim();
  return (value == null || value.isEmpty) ? null : value;
}

const _homeShell = {'房務首頁': 'home.screen', '工務首頁': 'engHome.screen', '主管首頁': 'manager.home'};

Steps offlinePushSteps(World Function() world) => Steps()
  // ── 共用的建態 ──
  ..def('飯店有以下員工：', (t, a, table) async {
    for (final row in table!) {
      final name = row['姓名']!;
      final Map<String, dynamic> created;
      if (row['部門'] == '主管') {
        created = await backend('createManagerLikeStaff', [name, await backend('role', ['主管']), 'active']);
      } else {
        final dept = await backend('dept', [row['部門']]) as String;
        final role = _cell(row, '角色') == '主管' ? await backend('role', ['主管']) as String : dept;
        created = await backend('createStaff', [name, role, dept, 'active']);
      }
      final floor = _cell(row, '負責樓層');
      if (floor != null) await backend('assignPlanRoom', [created['id'], int.parse(floor)]);
      world().staffByName[name] = created;
    }
  })
  ..def('"(.+)" 名下有以下任務：', (t, a, table) async {
    for (final row in table!) {
      final category = _cell(row, '類別');
      final worked = int.tryParse(_cell(row, '已做分鐘') ?? '');
      await backend('createTask', [
        row['房號'],
        row['內容'],
        category == null ? 'cleaning' : await backend('taskType', [category]),
        'housekeeping',
        null,
        await backend('taskState', [row['狀態']]),
        world().staff(a[0]),
        (worked ?? 0) > 0 ? worked : null,
        _cell(row, '停住原因'),
        false,
      ]);
    }
  })
  // ── 離線 ──
  ..def('手機目前離線', (t, a, _) async {
    await world().ensureLoggedInAs(t, world().onlyOperator());
    ConnectionStatus.instance.setOffline(true);
    await t.pump();
  })
  ..def('"(.+)" 在 App 完成 "(.+)"', (t, a, _) async {
    await world().ensureOnTaskDetail(t, world().staff(a[0]), a[1]);
    await tapId(t, 'task.primary-button');
  })
  ..def('"(.+)" 在 App 打開首頁', (t, a, _) async {
    await world().ensureLoggedInAs(t, world().staff(a[0]));
    await world().ensureOnHome(t);
    await waitFor(t, 'home.progress.cleaned-ratio');
  })
  ..def('"(.+)" 的完成已保存在手機，畫面標示待同步', (t, a, _) async {
    expect(await labelOf(t, 'task.pending-sync-label'), '已離線暫存，連線後自動同步');
    expect((await world().taskRowByRoomNo(a[0]))['state'], 'doing', reason: '離線完成不該改到後端');

    ConnectionStatus.instance.setOffline(false);
    var state = 'doing';
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (state == 'doing' && DateTime.now().isBefore(deadline)) {
      await t.pump(const Duration(milliseconds: 200));
      state = (await world().taskRowByRoomNo(a[0]))['state'] as String;
    }
    expect(state, anyOf('done', 'inspected'), reason: '恢復連線後完成應該送到後端');
  })
  ..def('離線列顯示 "(.+)" 與待同步筆數 (\\d+)', (t, a, _) async {
    expect(await labelOf(t, 'system.offline-bar'), a[0]);
    await eventually(t, () => t.getSemantics(byId('system.offline-bar.pending-count').first).label, equals(a[1]));
  })
  // ── 推播 ──
  ..def('"(.+)" 收到一則推播 "(.+)"，去處為 "(.+)"', (t, a, _) async {
    final w = world();
    await w.ensureLoggedInAs(t, w.staff(a[0]));
    final title = a[1], destination = a[2];
    final Map<String, Object?> payload;
    if (RegExp(r'^(\d+) 的任務頁$').firstMatch(destination) case final m?) {
      final rows = await backend('queryRows', [
        'SELECT t.id FROM tasks t JOIN rooms r ON r.tenant_id = t.tenant_id AND r.id = t.room_id '
            'WHERE t.tenant_id = ? AND r.room_no = ?',
        [await backend('ensureTenant'), m.group(1)],
      ]) as List;
      payload = {'dest': 'task', 'room': m.group(1), if (rows.length == 1) 'taskId': rows.single['id']};
    } else if (RegExp(r'^待認領並標亮 (\d+)$').firstMatch(destination) case final m?) {
      await backend('createTask', [m.group(1), title, 'other', 'housekeeping', null, 'pool', null, null, null]);
      payload = {'dest': 'pool', 'highlight': m.group(1)};
    } else if (destination == '首頁') {
      payload = {'dest': 'home'};
    } else if (destination == '待認領') {
      payload = {'dest': 'pool'};
    } else {
      throw ArgumentError('spike 沒接的去處：「$destination」');
    }
    w.pendingPush = {
      'aps': {'alert': {'title': title, 'body': ''}, 'sound': 'default'},
      ...payload,
    };
  })
  ..def('"(.+)" 點開這則推播', (t, a, _) => world().openPush(t, world().pendingPush!))
  ..def('App 停在 "(.+)"', (t, a, _) async {
    final screen = a[0];
    if (_homeShell[screen] case final shell?) {
      expect(shell, World.landingId(world().loggedIn!), reason: '登入者依分流應停的首頁與劇本不符');
      await waitOnScreen(t, shell);
      for (final other in _homeShell.values.where((id) => id != shell)) {
        expect(onScreen(other), isFalse, reason: '停在「$screen」時不該同時看得到 $other');
      }
    } else if (RegExp(r'^待認領，(\d+) 標亮$').firstMatch(screen) case final m?) {
      await waitOnScreen(t, 'pool.screen');
      await waitFor(t, 'pool.card.${m.group(1)}--highlighted');
    } else if (RegExp(r'^(\d+) 的任務頁$').firstMatch(screen) case final m?) {
      await waitOnScreen(t, 'task.screen');
      await waitFor(t, 'task.nav.${m.group(1)}');
    } else if (screen == '待認領') {
      await waitOnScreen(t, 'pool.screen');
    } else {
      throw ArgumentError('spike 沒接的畫面：「$screen」');
    }
  })
  ..def('任務頁提示可以恢復 "(.+)"', (t, a, _) async {
    await waitFor(t, 'task.resume-banner');
    await waitFor(t, 'task.status-row.resume-button');
  });
