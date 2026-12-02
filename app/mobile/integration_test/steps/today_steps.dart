// 「今日進度」模組的步驟。每一句對應 specs/truth/features/ios-app/今日進度/dsl.md 的一列，
// 語意以那一列的「App 實作語意」為準。
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tms_staff_app/core/widgets/tms_task_row.dart';

import '../support/finders.dart';
import '../support/step_registry.dart';

const _homeScreenId = 'home.screen';
const _emptyStateId = 'home.empty-state';

/// 今日進度每一格的 accessibility id。
String _progressIdOf(String item) => switch (item) {
      '打掃完成／總數' => 'home.progress.cleaned-ratio',
      '查房通過' => 'home.progress.inspected-count',
      '臨時需求完成' => 'home.progress.ad-hoc-count',
      '預估剩餘工時' => 'home.progress.remaining-minutes',
      _ => throw ArgumentError('今日進度沒有「$item」這一格'),
    };

/// 後端 `GET /me/today` 回應裡這一格的值，寫成畫面上那一格的樣子（數字加單位）。
String _backendValueOf(Map<String, dynamic> today, String item) => switch (item) {
      '打掃完成／總數' => '${today['cleaningDone']} / ${today['cleaningTotal']}',
      '查房通過' => '${today['inspectedCount']}',
      '臨時需求完成' => '${today['adHocCompleted']} 單',
      '預估剩餘工時' => '${today['remainingMinutes']} 分鐘',
      _ => throw ArgumentError('今日進度沒有「$item」這一格'),
    };

List<String> _nextTaskRoomNos(Map<String, dynamic> today) =>
    [for (final next in today['nextTasks'] as List? ?? const []) '${(next as Map)['roomNo']}'];

/// 首頁任務列上每一張任務卡的元件（依畫面由上到下）。任務列整段是一個 Column，
/// 排在可視範圍外的卡片不一定在語意樹上，所以先從元件樹找，再捲到看得到的位置確認 id。
Finder _homeTaskRows() => find.descendant(of: byId(_homeScreenId), matching: find.byType(TmsTaskRow));

List<String> _roomNosOnTaskList() => [for (final e in _homeTaskRows().evaluate()) (e.widget as TmsTaskRow).task.roomNo];

void registerTodaySteps(StepRegistry r) {
  r.def('首頁的今日進度顯示如下：', (c) async {
    final viewer = c.world.requireLoggedIn();
    await waitOnScreen(c.t, _homeScreenId);
    for (final row in c.table) {
      final item = requireCell(row, '項目');
      final expected = requireCell(row, '值');
      final id = _progressIdOf(item);

      await eventuallyAsync(c.t, () async => _backendValueOf(await c.world.myToday(viewer), item), expected,
          reason: '後端 GET /me/today 的「$item」與劇本不符');

      await waitFor(c.t, id);
      await eventually(c.t, () => exists(id) ? semanticsOf(c.t, id).label : null, expected,
          reason: '首頁今日進度的「$item」（$id）與劇本不符');
    }
  });

  r.def(r'^首頁任務列中待開始的單依序為 (.+)$', (c) async {
    final viewer = c.world.requireLoggedIn();
    final expected = [
      for (final roomNo in c.arg(0).split('、'))
        if (roomNo.trim().isNotEmpty) roomNo.trim(),
    ];

    // 推薦順序只驗後端：任務列的排序口徑與推薦順序是兩套。
    await eventuallyAsync(c.t, () async => _nextTaskRoomNos(await c.world.myToday(viewer)), expected,
        reason: '後端 GET /me/today 的 nextTasks 順序與劇本不符');

    // 清單中的每一間都在首頁任務列上。不驗相對順序，也不驗任務列只有這幾張。
    await waitOnScreen(c.t, _homeScreenId);
    await eventually(c.t, () => expected.where((roomNo) => !_roomNosOnTaskList().contains(roomNo)).toList(), isEmpty,
        reason: '首頁任務列上少了待開始的單（這裡列的是缺的房號；任務列實際為 ${_roomNosOnTaskList()}）');

    final scrollable = Scrollable.of(_homeTaskRows().evaluate().first);
    final startOffset = scrollable.position.pixels;
    try {
      for (final roomNo in expected) {
        final id = 'home.task.$roomNo.card';
        if (!exists(id)) {
          final rowElement =
              _homeTaskRows().evaluate().firstWhere((e) => (e.widget as TmsTaskRow).task.roomNo == roomNo);
          await Scrollable.ensureVisible(rowElement, alignment: 0.5);
          await c.t.pump();
        }
        await waitFor(c.t, id);
      }
    } finally {
      // 捲回原位，後面的步驟看到的首頁跟剛打開時一樣。
      scrollable.position.jumpTo(startOffset);
      await c.t.pump();
    }
  });

  r.def('首頁空狀態顯示標題 {string}、說明 {string}', (c) async {
    final viewer = c.world.requireLoggedIn();
    final expected = '${c.arg(0)}。${c.arg(1)}';

    // 後端沒有推薦的下一間，主卡本來就沒有東西可畫。
    await eventuallyAsync(c.t, () async => _nextTaskRoomNos(await c.world.myToday(viewer)), isEmpty,
        reason: '後端 GET /me/today 還有推薦的下一間，首頁不該是空狀態');

    // 標題與說明兩段都比：空狀態有三種說法，只比標題會漏掉挑錯分支的情況。
    await waitOnScreen(c.t, _homeScreenId);
    await waitFor(c.t, _emptyStateId);
    await eventually(c.t, () => exists(_emptyStateId) ? semanticsOf(c.t, _emptyStateId).label : null, expected,
        reason: '首頁空狀態（$_emptyStateId）的可見文字與劇本不符');
  });
}
