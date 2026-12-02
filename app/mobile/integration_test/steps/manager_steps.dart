// 「主管工作台」模組的步驟。每一句對應 specs/truth/features/ios-app/主管工作台/dsl.md 的一列，
// 語意以那一列的「App 實作語意」為準。共用的對照表與動作在 manager_support.dart。
//
// 測試跟 App 在同一個行程：When 等到這次操作有了結果才結束；Then 查後端一律等到符合為止，
// 再看畫面是不是跟後端說同一件事。
import 'package:flutter_test/flutter_test.dart';
import 'package:tms_staff_app/core/widgets/tms_count_tile.dart';
import 'package:tms_staff_app/core/widgets/tms_repair_ticket_row.dart';
import 'package:tms_staff_app/core/widgets/tms_tab_bar.dart';
import 'package:tms_staff_app/core/widgets/tms_task_row.dart';
import 'package:tms_staff_app/features/manager/inspection_result_screen.dart';

import '../support/app_hooks.dart';
import '../support/backend.dart';
import '../support/finders.dart';
import '../support/step_registry.dart';
import '../support/world.dart';
import 'manager_support.dart';

void registerManagerSteps(StepRegistry r) {
  _registerGiven(r);
  _registerWhen(r);
  _registerHomeThen(r);
  _registerQueueThen(r);
  _registerInspectionThen(r);
}

// ───────────────────────── Given ─────────────────────────

void _registerGiven(StepRegistry r) {
  r.def('{string} 已在 App 打開主管首頁', (c) async {
    await c.world.openHome(c.t, managerNamed(c.world, c.arg(0)));
  });

  r.def('{string} 已在 App 打開 {string}', (c) async {
    final manager = managerNamed(c.world, c.arg(0));
    await openQueue(c, manager, lookup(queueKeyByListName, c.arg(1), '清單'));
  });

  r.def('飯店目前設定的查房項目如下：', (c) async {
    final labels = [for (final row in c.table) requireCell(row, '查房項目')];
    await backend('replaceInspectionItems', [labels]);
    expect(await activeInspectionLabels(), labels, reason: '後端現行啟用的查房項目應剛好等於表格');
  });

  r.def('飯店設定允許主管查自己清的房為 {string}', (c) async {
    final allowed = switch (c.arg(0)) {
      '開' => true,
      '關' => false,
      _ => throw ArgumentError('開關只支援「開」「關」，收到：${c.arg(0)}'),
    };
    final tenant = await tenantId();
    await backend('setTenantConfig', [tenant, 'self_inspection_allowed', allowed]);
    final rows = await queryRows(
      "SELECT value #>> '{}' AS value FROM tenant_config WHERE tenant_id = ? AND key = ?",
      [tenant, 'self_inspection_allowed'],
    );
    expect([for (final row in rows) row['value']], ['$allowed'], reason: 'tenant_config 的 self_inspection_allowed 應為 $allowed');
  });

  r.def('飯店目前沒有任何啟用的查房項目', (c) async {
    await backend('disableAllInspectionItems');
    expect(await activeInspectionLabels(), isEmpty, reason: '後端現行啟用的查房項目應該是空的');
  });

  r.def('{string} 已從待查房清單打開 {string}，還沒判任何一項', (c) async {
    await openInspection(c, managerNamed(c.world, c.arg(0)), c.arg(1));
    expect([for (final row in inspectionRowsOnScreen()) row.verdict], everyElement(isNull), reason: '剛打開的查房畫面不該有已判的項目');
  });

  r.def('{string} 已從待查房清單打開 {string}，判定如下：', (c) async {
    final roomNo = c.arg(1);
    await openInspection(c, managerNamed(c.world, c.arg(0)), roomNo);
    final expected = <String, bool?>{};
    for (final row in c.table) {
      final label = requireCell(row, '查房項目');
      final verdict = requireCell(row, '判定');
      if (verdict == '未判') {
        expected[label] = null;
      } else {
        await judge(c.t, label, verdict);
        expected[label] = verdictByChinese[verdict]!.pass;
      }
    }
    // 畫面停在查房畫面、判定如表；還沒送出，後端這張單沒有被動到。
    final shown = {for (final row in inspectionRowsOnScreen()) row.label: row.verdict};
    for (final entry in expected.entries) {
      if (!shown.containsKey(entry.key)) fail('查房畫面上沒有「${entry.key}」這一項：${shown.keys.toList()}');
      expect(shown[entry.key], entry.value, reason: '「${entry.key}」的判定狀態與表格不符');
    }
    final task = await c.world.taskRowByRoomNo(roomNo);
    expect(task['state'], 'done', reason: '還沒送出，後端「$roomNo」應仍為待查房');
    expect(await inspectionsOf(task['id'] as Object), isEmpty, reason: '還沒送出，後端「$roomNo」不該有任何查房紀錄');
  });

  r.def('飯店在 {string} 送出前新增了查房項目 {string}', (c) async {
    requireInspectionOpen(c.world, c.arg(0));
    final label = c.arg(1);
    await backend('appendInspectionItem', [label]);
    final active = await activeInspectionLabels();
    expect(active.isNotEmpty && active.last == label, isTrue, reason: '後端現行啟用的查房項目最後一項應是「$label」，實際：$active');
    // 不觸發畫面刷新：畫面上還是舊的集合。
    await c.t.pump();
    expect([for (final row in inspectionRowsOnScreen()) row.label], isNot(contains(label)),
        reason: '後端才剛新增「$label」，查房畫面不該自己多出這一項');
  });

  r.def('{string} 剛被 {string} 查完，{string} 的畫面還沒更新', (c) async {
    final roomNo = c.arg(0);
    final other = managerNamed(c.world, c.arg(1));
    requireInspectionOpen(c.world, c.arg(2));
    final task = await c.world.taskRowByRoomNo(roomNo);
    await backend('passInspectionAs', [task['id'], other]);
    expect((await c.world.taskRowByRoomNo(roomNo))['state'], 'inspected',
        reason: '「${c.arg(1)}」全部通過後，後端「$roomNo」應為查房通過');
    await c.t.pump();
    expect(onScreen('inspect'), isTrue, reason: '「${c.arg(2)}」的畫面應仍停在查房畫面');
  });

  r.def('{string} 剛送出 {string} 的查房，結果畫面停在畫面上', (c) async {
    final roomNo = c.arg(1);
    await openInspection(c, managerNamed(c.world, c.arg(0)), roomNo);
    for (final row in inspectionRowsOnScreen()) {
      await judge(c.t, row.label, '通過');
    }
    await submitInspection(c);
    await waitOnScreen(c.t, 'inspect.result');
    await eventuallyAsync(c.t, () async => (await c.world.taskRowByRoomNo(roomNo))['state'], 'inspected',
        reason: '全部通過送出後，後端「$roomNo」應為查房通過');
  });
}

// ───────────────────────── When ─────────────────────────

void _registerWhen(StepRegistry r) {
  r.def('{string} 在主管首頁點 {string}', (c) async {
    final manager = operatingManager(c.world, c.arg(0));
    await tapHomeTile(c, manager, lookup(queueKeyByTile, c.arg(1), '主管首頁格'));
  });

  r.def('{string} 從待查房清單打開 {string}', (c) async {
    operatingManager(c.world, c.arg(0));
    await tapQueueRowIntoInspection(c, c.arg(1));
  });

  r.def('{string} 把 {string} 判 {string}', (c) async {
    operatingManager(c.world, c.arg(0));
    await judge(c.t, c.arg(1), c.arg(2));
  });

  r.def('{string} 把以下項目判定後送出：', (c) async {
    operatingManager(c.world, c.arg(0));
    for (final row in c.table) {
      await judge(c.t, requireCell(row, '查房項目'), requireCell(row, '判定'));
    }
    await submitInspection(c);
  });

  r.def('{string} 送出查房', (c) async {
    operatingManager(c.world, c.arg(0));
    await submitInspection(c);
  });

  r.def('{string} 從結果畫面回到待查房清單', (c) async {
    operatingManager(c.world, c.arg(0));
    await waitOnScreen(c.t, 'inspect.result');
    await tapId(c.t, 'inspect.result.back-button');
    await waitGone(c.t, 'inspect.result');
    await waitQueueShown(c, 'inspection');
  });

  r.def('{string} 在「我名下的單」點 {string}', (c) async {
    final manager = operatingManager(c.world, c.arg(0));
    if (!World.isEngineering(manager)) throw ArgumentError('這一句給工務主管用，「${c.arg(0)}」不是工務主管');
    await waitOnScreen(c.t, 'manager.home');
    await waitFor(c.t, 'manager.home.mine');
    await tapUntilVisible(c.t, 'engHome.in-hand.${c.arg(1)}.card', 'ticket.screen');
    // 詳情載完才有地點與底部動作。
    await waitFor(c.t, 'ticket.hero.where');
  });
}

// ───────────────────────── Then：主管首頁 ─────────────────────────

const _homeOnlyIds = [
  'home.screen',
  'home.progress.cleaned-ratio',
  'home.progress.remaining-minutes',
  'home.progress.inspected-count',
  'home.progress.ad-hoc-count',
  'home.empty-state',
];

const _engHomeOnlyIds = [
  'engHome.screen',
  'engHome.progress.in-hand-count',
  'engHome.progress.repaired-count',
  'engHome.progress.urgent-count',
  'engHome.empty-state',
];

final _tilePattern = RegExp(r'^manager\.home\.tile\.([^.]+)$');

/// 等到後端 getManagerQueues 的類別剛好是 [expected] 的鍵、每一類的 counts 與陣列長度都等於值。
Future<void> _expectBackendCounts(StepContext c, Map<String, int> expected, {bool exactKeys = true}) async {
  final viewer = c.world.requireLoggedIn();
  await eventuallyAsync(c.t, () async {
    final queues = await c.world.managerQueues(viewer);
    final counts = (queues['counts'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
    return {
      'counts 的類別': exactKeys ? (counts.keys.toList()..sort()) : null,
      for (final key in expected.keys) ...{'counts.$key': counts[key], '$key 陣列長度': (queues[key] as List?)?.length},
    };
  }, {
    'counts 的類別': exactKeys ? (expected.keys.toList()..sort()) : null,
    for (final entry in expected.entries) ...{'counts.${entry.key}': entry.value, '${entry.key} 陣列長度': entry.value},
  }, reason: '後端 getManagerQueues 與劇本不符');
}

/// 主管首頁那一格點得到（不必捲動或點按就看得到），而且顯示 [count]。
Future<void> _expectTileShows(StepContext c, String queueKey, int count) async {
  await waitOnScreen(c.t, 'manager.home');
  await waitOnScreen(c.t, 'manager.home.tile.$queueKey');
  final countId = 'manager.home.tile.$queueKey.count';
  await eventually(c.t, () => labelNow(c.t, countId)?.trim(), '$count',
      reason: '主管首頁「${managerQueueTitles[queueKey]}」格（$countId）應顯示 $count');
}

/// 主管首頁上的格子，依畫面位置由上到下、由左到右（同一排的高度差在容許範圍內算同一排）。
List<String> _tilesOnScreen(WidgetTester t) {
  final keys = {for (final m in idsMatching(t, _tilePattern)) m.group(1)!}.toList();
  final at = {for (final key in keys) key: t.getTopLeft(byId('manager.home.tile.$key').first)};
  keys.sort((a, b) {
    final dy = at[a]!.dy - at[b]!.dy;
    return dy.abs() > 8 ? dy.sign.toInt() : at[a]!.dx.compareTo(at[b]!.dx);
  });
  return keys;
}

/// 這一頁沒有通往待查房清單或查房畫面的東西。
void _expectNoInspectionEntry(WidgetTester t, String where) {
  final why = '工務主管的$where不該有通往待查房清單或查房畫面的入口';
  for (final id in const ['manager.home.tile.inspection', 'manager.home.tile.inspection.count', 'inspect', 'inspect.result']) {
    expectAbsent(id, why);
  }
  if (exists('manager.queue') && find.descendant(of: byId('manager.queue'), matching: find.text('待查房')).evaluate().isNotEmpty) {
    fail('$why：畫面上是待查房清單');
  }
  expectNoText(t, '待查房', why);
}

void _registerHomeThen(StepRegistry r) {
  r.def('首頁的格子依序顯示：', (c) async {
    final expected = <String, int>{
      for (final row in c.table) lookup(queueKeyByTile, requireCell(row, '格'), '格'): int.parse(requireCell(row, '數字')),
    };
    await _expectBackendCounts(c, expected);
    for (final entry in expected.entries) {
      await _expectTileShows(c, entry.key, entry.value);
    }
    await eventually(c.t, () => _tilesOnScreen(c.t), expected.keys.toList(),
        reason: '主管首頁的格子應剛好是這幾格、依這個順序，沒有多出的格子');
  });

  r.def('首頁只有待驗收一格，數字為 {int}', (c) async {
    final count = int.parse(c.arg(0));
    await _expectBackendCounts(c, {'verify': count});
    await _expectTileShows(c, 'verify', count);
    await eventually(c.t, () => _tilesOnScreen(c.t), ['verify'], reason: '主管首頁應只有待驗收一格');
    expectAbsent('manager.home.tile.inspection', '工務主管首頁不該有待查房格');

    // 一條寬磚：左側只有「待驗收」、沒有副文，右側是大數字。
    final tiles = find.byType(TmsCountTile).evaluate().map((e) => e.widget as TmsCountTile).toList();
    expect(tiles, hasLength(1), reason: '主管首頁最上方應只有一條磚');
    expect(tiles.single.wide, isTrue, reason: '工務主管的待驗收應是一條寬磚');
    expect(textsUnder('manager.home.tile.verify'), ['待驗收', '$count'],
        reason: '待驗收寬磚上應只有「待驗收」與數字，沒有副文');
  });

  r.def('首頁沒有待查房格，也沒有任何進待查房清單的入口', (c) async {
    final t = c.t;
    final viewer = c.world.requireLoggedIn();
    await eventuallyAsync(t, () async {
      final queues = await c.world.managerQueues(viewer);
      return queues.containsKey('inspection') || ((queues['counts'] as Map?)?.containsKey('inspection') ?? false);
    }, isFalse, reason: '後端 getManagerQueues 的回應不該有 inspection 鍵');

    await waitOnScreen(t, 'manager.home');
    await c.world.waitManagerHomeLoaded(t, viewer);
    _expectNoInspectionEntry(t, '首頁與「我名下的單」');

    await tapTab(t, '待認領');
    await waitOnScreen(t, World.poolMarkerId(viewer));
    await c.world.waitPoolLoaded(t);
    _expectNoInspectionEntry(t, '待認領分頁');

    await tapTab(t, '通知');
    await waitOnScreen(t, 'notification.screen');
    _expectNoInspectionEntry(t, '通知中心');

    await tapTab(t, '我的');
    await waitOnScreen(t, 'me.screen');
    _expectNoInspectionEntry(t, '「我的」分頁');

    await tapTab(t, '首頁');
    await waitOnScreen(t, 'manager.home');
  });

  r.def('{string} 格顯示 {int}', (c) async {
    final queueKey = lookup(queueKeyByTile, c.arg(0), '格');
    final count = int.parse(c.arg(1));
    await _expectBackendCounts(c, {queueKey: count}, exactKeys: false);
    await _expectTileShows(c, queueKey, count);
  });

  r.def('主管首頁沒有問候列與今日進度', (c) async {
    await waitOnScreen(c.t, 'manager.home');
    await c.world.waitManagerHomeLoaded(c.t, c.world.requireLoggedIn());
    for (final id in _homeOnlyIds) {
      expectAbsent(id, '主管首頁不該有房務首頁的問候列、進度環或「下一間」卡');
    }
    for (final id in _engHomeOnlyIds) {
      expectAbsent(id, '主管首頁不該有工務首頁的問候列、三格進度或急件、保養區');
    }
    for (final text in const ['早安', '辛苦了', '下一間', '下一張', '今日保養']) {
      expectNoText(c.t, text, '主管首頁不該有員工首頁的問候列、「下一間」卡或保養區');
    }
  });

  r.def('App 開啟 {string} 的工務單詳情，底部動作與工務員工相同', (c) async {
    final t = c.t;
    final ticketNo = c.arg(0);
    final viewer = c.world.requireLoggedIn();
    final row = await c.world.ticketRow(ticketNo);
    final detail = await c.world.getJson('/repair-tickets/${row['task_id']}', viewer);
    expect(detail['viewerIsAssignee'], isTrue, reason: '後端 readRepairTicket 的 viewerIsAssignee 應為 true（登入者是「$ticketNo」的處理人）');

    await waitOnScreen(t, 'ticket.screen');
    final publicArea = detail['isPublicArea'] == true || detail['roomNo'] == null;
    final expectedWhere = publicArea ? publicAreaRoomNo : detail['roomNo'] as String;
    await eventually(t, () => labelNow(t, 'ticket.hero.where') ?? '', contains(expectedWhere),
        reason: '工務單詳情的地點應是「$expectedWhere」（$ticketNo）');

    final state = detail['state'] as String;
    final (primaryId, primaryText) = switch (state) {
      'accepted' => ('ticket.start-button', '開始維修'),
      'doing' => ('ticket.complete-button', '完修回報'),
      _ => fail('「$ticketNo」在後端是 $state，這句只比對處理人名下待開始或維修中的單'),
    };
    await waitOnScreen(t, primaryId);
    expect(textsUnder(primaryId), contains(primaryText), reason: '處理人看自己名下的單，底部主按鈕應是「$primaryText」');
    if (publicArea) {
      await waitOnScreen(t, 'ticket.release-to-pool-button');
    } else {
      expectAbsent('ticket.release-to-pool-button', '房內的單底部不該有放回待認領');
    }
    for (final id in [
      'managerTicket.pass-button',
      'managerTicket.fail-button',
      'ticket.claim-button',
      state == 'accepted' ? 'ticket.complete-button' : 'ticket.start-button',
    ]) {
      expectAbsent(id, '處理人看自己名下的單，底部動作應與工務員工相同，沒有通過、不通過或其他狀態的動作');
    }
  });

  r.def('「我名下的單」說明目前沒有名下的單', (c) async {
    final t = c.t;
    final viewer = c.world.requireLoggedIn();
    final engineering = World.isEngineering(viewer);
    final source = engineering ? 'engineeringSummary.tickets' : 'todayTasks';
    await eventuallyAsync(t, () async {
      final today = await c.world.myToday(viewer);
      return engineering ? ((today['engineeringSummary'] as Map?)?['tickets'] as List? ?? const []) : (today['todayTasks'] as List? ?? const []);
    }, isEmpty, reason: '後端 GET /me/today 的 $source 不是空的，「我名下的單」不該是空狀態');

    const mineId = 'manager.home.mine';
    const emptyId = 'manager.home.mine.empty';
    await waitOnScreen(t, 'manager.home');
    await waitFor(t, mineId);
    await waitFor(t, emptyId);
    const title = '今天沒有名下的單';
    final label = semanticsOf(t, emptyId).label;
    expect(label, contains(title), reason: '「我名下的單」的空狀態應說「$title」');
    expect(label.replaceAll(title, '').replaceAll('。', '').trim(), isNotEmpty, reason: '「我名下的單」的空狀態只有主文、沒有副文：「$label」');
    for (final cardType in const [TmsTaskRow, TmsRepairTicketRow]) {
      expect(find.descendant(of: byId(mineId), matching: find.byType(cardType)), findsNothing,
          reason: '「我名下的單」說明沒有單，畫面上卻還有卡片');
    }
  });

  // 員工首頁上「待查房」「待驗收」這兩個詞本身就當成入口看待（同 Appium 線）：員工首頁目前沒有任何地方會寫到它們。
  r.def('首頁沒有主管的格子', (c) async {
    final t = c.t;
    final viewer = c.world.requireLoggedIn();
    if (World.isManager(viewer)) throw StateError('這一句驗的是員工首頁，但目前登入的「${viewer['name']}」是主管');
    await waitOnScreen(t, World.landingId(viewer));
    expect([for (final m in idsMatching(t, RegExp(r'^manager\.home\.tile\.'))) m.input], isEmpty,
        reason: '員工首頁不該有主管的格子');
    for (final queue in managerQueueTitles.keys) {
      expectAbsent('manager.home.tile.$queue', '員工首頁不該有主管的格子');
      expectAbsent('manager.home.tile.$queue.count', '員工首頁不該有主管的格子');
    }
    expectAbsent('manager.home', '員工首頁不該是主管首頁');
    expectAbsent('manager.queue', '員工首頁不該通往主管清單');
    for (final text in managerQueueTitles.values) {
      expectNoText(t, text, '員工首頁不該有通往主管清單的入口');
    }
  });

  r.def(r'^底部分頁依序是 (.+)$', (c) async {
    final t = c.t;
    final expected = splitList(c.arg(0));
    final viewer = c.world.requireLoggedIn();
    final bar = find.byType(TmsTabBar);
    await eventually(t, () => bar.evaluate().length, 1, reason: '畫面上應剛好有一條底部分頁列');
    expect([for (final item in t.widget<TmsTabBar>(bar).items) item.label], expected, reason: '底部分頁的標題順序與劇本不符');
    // 畫面上由左到右也是這個順序。
    for (final label in expected) {
      await eventually(t, () => tabOnScreen(label), isTrue, reason: '底部分頁列上點不到「$label」');
    }
    final leftToRight = [...expected]..sort((a, b) => t.getCenter(tabFinder(a).first).dx.compareTo(t.getCenter(tabFinder(b).first).dx));
    expect(leftToRight, expected, reason: '底部分頁在畫面上由左到右的順序與劇本不符');

    // 通知與我的可以切換，切過去是員工也在用的通知中心與「我的」。
    for (final (label, screenId) in const [('通知', 'notification.screen'), ('我的', 'me.screen')]) {
      if (!expected.contains(label)) continue;
      await tapTab(t, label);
      await waitOnScreen(t, screenId);
    }
    await tapTab(t, expected.first);
    if (expected.first == '首頁') await waitOnScreen(t, World.landingId(viewer));
  });
}

// ───────────────────────── Then：主管清單 ─────────────────────────

const _emptyTitleByQueue = {'inspection': '目前沒有等你查的房', 'verify': '目前沒有等你驗收的工務單'};

const _resolutionLabelByType = {'fixed': '已修好', 'temporary': '暫時處理', 'cannot_fix': '無法修復'};

/// 待驗收列上的標籤對應後端哪一欄的哪個值。
const Map<String, (String, Object)> _tagFieldByLabel = {
  '已修好': ('resolutionType', 'fixed'),
  '暫時處理': ('resolutionType', 'temporary'),
  '無法修復': ('resolutionType', 'cannot_fix'),
  '定期保養': ('origin', 'scheduled'),
  '重修後再驗': ('wasVerificationFailed', true),
};

final _waitingSincePattern =
    RegExp(r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::\d{2}(?:\.\d+)?)?(Z|[+-]\d{2}:?\d{2})?$');

/// 後端 waitingSince 字串拆出來的日期、時刻與時區位移；不換算時區，字串寫什麼就是什麼。
({DateTime day, String date, String time, Duration? offset}) _parseWaitingSince(String waitingSince) {
  final m = _waitingSincePattern.firstMatch(waitingSince) ?? fail('後端 waitingSince 的格式看不懂：$waitingSince');
  final offsetText = m.group(6);
  Duration? offset;
  if (offsetText == 'Z') {
    offset = Duration.zero;
  } else if (offsetText != null) {
    final digits = offsetText.substring(1).replaceAll(':', '');
    final minutes = int.parse(digits.substring(0, 2)) * 60 + int.parse(digits.substring(2));
    offset = Duration(minutes: offsetText.startsWith('-') ? -minutes : minutes);
  }
  return (
    day: DateTime.utc(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!)),
    date: '${m.group(2)}/${m.group(3)}',
    time: '${m.group(4)}:${m.group(5)}',
    offset: offset,
  );
}

Future<String> _rowLabel(WidgetTester t, String unit) => labelOf(t, 'manager.queue.row.$unit');

void _registerQueueThen(StepRegistry r) {
  r.def(r'^清單依序為 (.+)$', (c) async {
    final expected = splitList(c.arg(0));
    final queueKey = await currentQueue(c);
    final viewer = c.world.requireLoggedIn();
    await eventuallyAsync(c.t, () async => queueKeysOf(await c.world.managerQueues(viewer), queueKey), expected,
        reason: '後端 getManagerQueues.$queueKey 的順序與劇本不符');
    for (final unit in expected) {
      await waitFor(c.t, 'manager.queue.row.$unit');
    }
    await eventually(c.t, queueRowKeysOnScreen, expected, reason: '清單畫面的列順序與劇本不符（不能多也不能少）');
  });

  r.def('清單上沒有 {string}', (c) async {
    final unit = c.arg(0);
    final queueKey = await currentQueue(c);
    final viewer = c.world.requireLoggedIn();
    await eventuallyAsync(c.t, () async => queueKeysOf(await c.world.managerQueues(viewer), queueKey), isNot(contains(unit)),
        reason: '後端 getManagerQueues.$queueKey 裡還有「$unit」');
    await eventually(c.t, queueRowKeysOnScreen, isNot(contains(unit)), reason: '清單畫面上不該有「$unit」那一列');
    expectAbsent('manager.queue.row.$unit', '清單畫面上不該有「$unit」那一列');
  });

  r.def('{string} 那一列標出日期 {string} 與時刻 {string}', (c) async {
    final unit = c.arg(0);
    final date = c.arg(1);
    final time = c.arg(2);
    final item = await queueItemOf(c, await currentQueue(c), unit);
    expect(item['waitingSinceIsToday'], isFalse, reason: '後端說「$unit」是今天開始等的（waitingSinceIsToday=true），不該標日期');
    final waitingSince = item['waitingSince'] as String;
    final since = _parseWaitingSince(waitingSince);
    expect(since.time, time, reason: '後端 waitingSince=$waitingSince 的時刻與劇本不符');
    if (date == '昨天') {
      // 裝置時間與後端 Clock 一致；換到 waitingSince 自己的時區位移去看「今天」是哪一天。
      final now = AppHooks.deviceNow();
      final nowThere = now.toUtc().add(since.offset ?? now.timeZoneOffset);
      final today = DateTime.utc(nowThere.year, nowThere.month, nowThere.day);
      expect(today.difference(since.day).inDays, 1, reason: '後端 waitingSince=$waitingSince 不是後端時鐘的前一天（該時區今天是 $today）');
    } else {
      expect(since.date, date, reason: '後端 waitingSince=$waitingSince 的日期與劇本不符');
    }
    final label = await labelOf(c.t, 'manager.queue.row.$unit.waiting-since');
    expect(label, allOf(contains(date), contains(since.date), contains(time)),
        reason: '「$unit」那一列的右欄應標出日期「$date」（${since.date}）與時刻「$time」，取自 waitingSince 字串本身');
  });

  r.def('{string} 那一列只顯示時刻 {string}', (c) async {
    final unit = c.arg(0);
    final time = c.arg(1);
    final item = await queueItemOf(c, await currentQueue(c), unit);
    expect(item['waitingSinceIsToday'], isTrue, reason: '後端說「$unit」不是今天開始等的（waitingSinceIsToday=false），該標日期');
    final waitingSince = item['waitingSince'] as String;
    expect(_parseWaitingSince(waitingSince).time, time, reason: '後端 waitingSince=$waitingSince 的時刻與劇本不符');
    final label = await labelOf(c.t, 'manager.queue.row.$unit.waiting-since');
    expect(label.trim(), time, reason: '「$unit」那一列的右欄應只有時刻、沒有日期');
  });

  r.def('每一列都看得到房號與內容', (c) async {
    final queueKey = await currentQueue(c);
    final items = queueItems(await c.world.managerQueues(c.world.requireLoggedIn()), queueKey);
    expect(items, isNotEmpty, reason: '後端 getManagerQueues.$queueKey 是空的，「每一列都看得到房號與內容」沒有任何一列可以檢查');
    await eventually(c.t, queueRowKeysOnScreen, [for (final item in items) rowKeyOf(queueKey, item)],
        reason: '清單畫面的列與後端 getManagerQueues.$queueKey 不一致');
    for (final item in items) {
      final unit = rowKeyOf(queueKey, item);
      final where = whereOf(item);
      final title = item['title'] as String;
      expect(await _rowLabel(c.t, unit), allOf(contains(where), contains(title)),
          reason: '「$unit」那一列應看得到房號「$where」（公共區域的單是地點說明）與內容「$title」');
      final shown = queueRowsOnScreen().singleWhere((row) => row.key == unit);
      expect((shown.where, shown.title), (where, title), reason: '「$unit」那一列畫的房號與內容和後端的 roomNo／title 不一致');
    }
  });

  r.def('每一列都看得到工務單號與完修結果', (c) async {
    final queueKey = await currentQueue(c);
    expect(queueKey, 'verify', reason: '這句只用在待驗收清單');
    final items = queueItems(await c.world.managerQueues(c.world.requireLoggedIn()), queueKey);
    expect(items, isNotEmpty, reason: '後端 getManagerQueues.verify 是空的，「每一列都看得到工務單號與完修結果」沒有任何一列可以檢查');
    await eventually(c.t, queueRowKeysOnScreen, [for (final item in items) item['ticketNo']],
        reason: '清單畫面的列與後端 getManagerQueues.verify 不一致');
    for (final item in items) {
      final ticketNo = item['ticketNo'] as String;
      final label = await _rowLabel(c.t, ticketNo);
      expect(label, contains(ticketNo), reason: '「$ticketNo」那一列應看得到工務單號');
      final tags = [for (final tag in queueRowsOnScreen().singleWhere((row) => row.key == ticketNo).tags) tag.label];
      final resolution = item['resolutionType'] as String?;
      if (resolution == null) {
        // 舊單沒有完修結果，不畫結果標籤。
        for (final text in _resolutionLabelByType.values) {
          expect(tags, isNot(contains(text)), reason: '「$ticketNo」沒有完修結果（resolutionType=null），不該畫結果標籤');
          expect(label, isNot(contains(text)), reason: '「$ticketNo」沒有完修結果（resolutionType=null），不該畫結果標籤');
        }
        continue;
      }
      final expected = _resolutionLabelByType[resolution] ??
          fail('後端待驗收清單裡「$ticketNo」的 resolutionType 是「$resolution」，不是待驗收會有的完修結果（${_resolutionLabelByType.keys.toList()}）');
      expect(tags, contains(expected), reason: '「$ticketNo」那一列應有完修結果標籤「$expected」');
      expect(label, contains(expected), reason: '「$ticketNo」那一列應標示完修結果「$expected」');
    }
  });

  r.def('{string} 那一列標示 {string}', (c) async {
    final ticketNo = c.arg(0);
    final tag = c.arg(1);
    final (field, value) = _tagFieldByLabel[tag] ?? (throw ArgumentError('認不得的標籤「$tag」（合法值：${_tagFieldByLabel.keys.toList()}）'));
    expect(await currentQueue(c), 'verify', reason: '這句只用在待驗收清單');
    final item = await queueItemOf(c, 'verify', ticketNo);
    expect(item[field], value, reason: '後端待驗收清單裡「$ticketNo」的 $field 與標籤「$tag」要的值不符');
    expect(await _rowLabel(c.t, ticketNo), contains(tag), reason: '「$ticketNo」那一列應標示「$tag」');
    final tags = [for (final shown in queueRowsOnScreen().singleWhere((row) => row.key == ticketNo).tags) shown.label];
    expect(tags, contains(tag), reason: '「$ticketNo」那一列應有「$tag」標籤');
  });

  r.def('清單說明目前沒有等他處理的單，畫面不是空白', (c) async {
    final queueKey = await currentQueue(c);
    final viewer = c.world.requireLoggedIn();
    await eventuallyAsync(c.t, () async => queueItems(await c.world.managerQueues(viewer), queueKey), isEmpty,
        reason: '後端 getManagerQueues.$queueKey 不是空的，清單不該是空狀態');
    const emptyId = 'manager.queue.empty';
    await waitFor(c.t, emptyId);
    final title = _emptyTitleByQueue[queueKey]!;
    final label = semanticsOf(c.t, emptyId).label;
    expect(label, contains(title), reason: '清單空狀態應說「$title」');
    expect(label.replaceAll(title, '').replaceAll('。', '').trim(), isNotEmpty, reason: '清單空狀態只有主文、沒有副文：「$label」');
    expect(queueRowKeysOnScreen(), isEmpty, reason: '清單說明沒有單，畫面上卻還有列');
    expect([for (final m in idsMatching(c.t, RegExp(r'^manager\.queue\.row\.'))) m.input], isEmpty,
        reason: '清單說明沒有單，畫面上卻還有列');
  });
}

// ───────────────────────── Then：查房畫面與結果畫面 ─────────────────────────

const _submitId = 'inspect.submit-button';

final _inspectItemPattern = RegExp(r'^inspect\.item\.([^.]+)$');

/// 查房畫面的項目列依序等於 [expectedLabels]、與後端現行啟用的集合一致，而且每一列的通過與不通過都未選。
Future<void> _expectItemsUnjudged(StepContext c, List<String> expectedLabels) async {
  final t = c.t;
  await eventuallyAsync(t, activeInspectionLabels, expectedLabels, reason: '後端現行啟用的查房項目與劇本不符');
  final active = await activeInspectionItems();
  final keys = [for (final item in active) item.key];

  await waitOnScreen(t, 'inspect');
  for (final key in keys) {
    await waitFor(t, 'inspect.item.$key');
  }
  await eventually(t, () => [for (final row in inspectionRowsOnScreen()) row.itemKey], keys,
      reason: '查房畫面的項目列與後端現行啟用的集合不符');
  expect([for (final m in idsMatching(t, _inspectItemPattern)) m.group(1)], keys, reason: '查房畫面的項目列由上到下的順序與劇本不符');
  for (final item in active) {
    expect(semanticsOf(t, 'inspect.item.${item.key}').label, item.label, reason: '查房項目 ${item.key} 那一列顯示的名稱不符');
    for (final suffix in const ['pass-button', 'fail-button']) {
      await waitFor(t, 'inspect.item.${item.key}.$suffix');
    }
  }
  await eventually(t, () => [for (final row in inspectionRowsOnScreen()) row.verdict], everyElement(isNull),
      reason: '查房畫面每一項的「通過」與「不通過」都應該還沒選');
}

/// 查房結果畫面的說明文字，以及 App 收到的後端回應（InspectionOutcome）。
Future<(String, InspectionResultScreen)> _resultScreen(WidgetTester t) async {
  await waitOnScreen(t, 'inspect.result');
  return (semanticsOf(t, 'inspect.result').label, t.widget<InspectionResultScreen>(find.byType(InspectionResultScreen)));
}

/// 後端這張任務最新一筆查房紀錄的結果是 [result]；回傳那一筆的 id。
Future<Object> _expectLatestInspection(Object taskId, String roomNo, String result) async {
  final inspections = await inspectionsOf(taskId);
  if (inspections.isEmpty) fail('後端沒有「$roomNo」的任何查房紀錄');
  expect(inspections.first['result'], result, reason: '後端「$roomNo」最新一筆查房的 result 不符');
  return inspections.first['id'] as Object;
}

void _registerInspectionThen(StepRegistry r) {
  r.def('查房畫面列出以下項目，每一項都還沒判：', (c) async {
    await _expectItemsUnjudged(c, [for (final row in c.table) requireCell(row, '查房項目')]);
  });

  r.def('查房送出鈕為 {string}', (c) async {
    final t = c.t;
    final expected = switch (c.arg(0)) {
      '啟用' => true,
      '禁用' => false,
      _ => throw ArgumentError('認不得的按鈕狀態「${c.arg(0)}」（只支援 啟用｜禁用）'),
    };
    await waitOnScreen(t, 'inspect');
    await eventuallyAsync(t, () => isEnabled(t, _submitId), expected, reason: '查房送出鈕應為「${c.arg(0)}」');
    if (expected) return;

    // 禁用時按下去也不會真的送出：不到結果畫面，後端沒有收到查房。
    final roomNo = inspectingRoomNo(c.world);
    final task = await c.world.taskRowByRoomNo(roomNo);
    final before = (await inspectionsOf(task['id'] as Object)).length;
    await t.tap(byId(_submitId).first, warnIfMissed: false);
    await t.pump(const Duration(seconds: 1));
    await waitFor(t, _submitId);
    expectAbsent('inspect.result', '送出鈕禁用時按下去不該走到結果畫面');
    expect(onScreen('inspect'), isTrue, reason: '送出鈕禁用時按下去，畫面應仍停在查房畫面');
    expect((await inspectionsOf(task['id'] as Object)).length, before, reason: '送出鈕禁用時按下去，後端不該多出查房紀錄');
    expect((await c.world.taskRowByRoomNo(roomNo))['state'], task['state'], reason: '送出鈕禁用時按下去，後端「$roomNo」的狀態不該變');
  });

  r.def('查房畫面沒有備註欄', (c) async {
    await waitOnScreen(c.t, 'inspect');
    expect(editableFields, findsNothing, reason: '查房畫面上不該有可輸入文字的欄位');
    for (final text in const ['拍照', '照片', '備註']) {
      expectNoText(c.t, text, '查房畫面不該有備註或拍照入口');
    }
  });

  r.def('查房畫面說明目前沒有查房項目，送出即視為全部通過', (c) async {
    final t = c.t;
    await eventuallyAsync(t, activeInspectionLabels, isEmpty, reason: '後端還有啟用的查房項目，查房畫面不該是「沒有查房項目」');
    await waitOnScreen(t, 'inspect');
    const message = '這家飯店目前沒有設定查房項目，送出即視為全部通過';
    expect(await labelOf(t, 'inspect.empty'), contains(message), reason: '項目清單的位置應顯示「$message」');
    expect(inspectionRowsOnScreen(), isEmpty, reason: '查房畫面說沒有項目，卻還列著項目');
    expect([for (final m in idsMatching(t, _inspectItemPattern)) m.group(1)], isEmpty, reason: '查房畫面說沒有項目，卻還列著項目');
  });

  r.def('查房結果畫面說明 {string} 查房通過、已結案', (c) async {
    final roomNo = c.arg(0);
    await eventuallyAsync(c.t, () async => (await c.world.taskRowByRoomNo(roomNo))['state'], 'inspected',
        reason: '後端「$roomNo」應為查房通過（inspected）');
    final task = await c.world.taskRowByRoomNo(roomNo);
    await _expectLatestInspection(task['id'] as Object, roomNo, 'passed');

    final (label, screen) = await _resultScreen(c.t);
    expect((screen.outcome.result, screen.outcome.destination), ('passed', 'closed'),
        reason: '後端回應 InspectionOutcome 的 result／destination 應為 passed／closed');
    expect(label, allOf(contains(roomNo), contains('查房通過'), contains('會收到通知')),
        reason: '查房結果畫面應有房號、「查房通過」，並說明清房者會收到通知');
  });

  r.def('查房結果畫面說明 {string} 退回重做，回到 {string} 名下，不合格項為 {string}', (c) async {
    final roomNo = c.arg(0);
    final cleaner = c.world.staff(c.arg(1));
    final failedLabels = splitList(c.arg(2));
    await eventuallyAsync(c.t, () async => (await c.world.taskRowByRoomNo(roomNo))['state'], 'accepted',
        reason: '後端「$roomNo」應為待開始（accepted）');
    final task = await c.world.taskRowByRoomNo(roomNo);
    expect(task['assignee_id'], cleaner['id'], reason: '後端「$roomNo」的負責人應仍是「${c.arg(1)}」');
    final inspectionId = await _expectLatestInspection(task['id'] as Object, roomNo, 'failed');
    expect(await failedLabelsOf(inspectionId), failedLabels, reason: '後端「$roomNo」這次查房的不合格項與劇本不符');

    final (label, screen) = await _resultScreen(c.t);
    expect((screen.outcome.result, screen.outcome.destination), ('failed', 'cleaner'),
        reason: '後端回應 InspectionOutcome 的 result／destination 應為 failed／cleaner');
    expect([for (final item in screen.outcome.failedItems) item.label], failedLabels,
        reason: '後端回應 InspectionOutcome.failedItems 的 label 與劇本不符');
    expect(label, allOf([contains(roomNo), contains('退回重做'), contains('回到${c.arg(1)}名下'), ...failedLabels.map(contains)]),
        reason: '查房結果畫面應有房號、「退回重做」、「回到${c.arg(1)}名下」與不合格項目清單');
  });

  r.def('查房結果畫面說明 {string} 退回重做，{string} 已下班，回到房務待認領', (c) async {
    final roomNo = c.arg(0);
    c.world.staff(c.arg(1));
    await eventuallyAsync(c.t, () async => (await c.world.taskRowByRoomNo(roomNo))['state'], 'pool',
        reason: '後端「$roomNo」應為待認領（pool）');
    final task = await c.world.taskRowByRoomNo(roomNo);
    expect(task['assignee_id'], isNull, reason: '後端「$roomNo」回到待認領後不該有負責人');
    await _expectLatestInspection(task['id'] as Object, roomNo, 'failed');

    final (label, screen) = await _resultScreen(c.t);
    expect((screen.outcome.result, screen.outcome.destination), ('failed', 'pool'),
        reason: '後端回應 InspectionOutcome 的 result／destination 應為 failed／pool');
    expect(label, allOf(contains(roomNo), contains('退回重做'), contains('${c.arg(1)}已下班'), contains('回到了房務待認領')),
        reason: '查房結果畫面應有房號、「退回重做」、「${c.arg(1)}已下班」與「回到了房務待認領」');
  });

  // 後端這次回 422 inspection_items_mismatch：App 不到結果畫面，改用回應的 currentItems 重畫項目。
  r.def('查房畫面重新載入以下項目並清空判定：', (c) async {
    final t = c.t;
    final expectedLabels = [for (final row in c.table) requireCell(row, '查房項目')];
    final roomNo = inspectingRoomNo(c.world);

    await waitOnScreen(t, 'inspect');
    await waitForText(t, itemsChangedNotice);
    expectAbsent('inspect.result', '查房項目不符時不該走到結果畫面');
    await _expectItemsUnjudged(c, expectedLabels);
    await eventuallyAsync(t, () => isEnabled(t, _submitId), isFalse, reason: '判定清空後送出鈕應為禁用');

    final task = await c.world.taskRowByRoomNo(roomNo);
    expect(task['state'], 'done', reason: '後端「$roomNo」應仍為待查房（done）');
    expect(await inspectionsOf(task['id'] as Object), isEmpty, reason: '後端「$roomNo」不該有任何查房紀錄');
  });
}
