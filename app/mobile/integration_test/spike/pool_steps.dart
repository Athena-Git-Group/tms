import 'package:flutter_test/flutter_test.dart';

import 'package:tms_staff_app/features/pool/pool_widgets.dart';

import 'bdd_runner.dart';
import 'world.dart';

const _categoryKeys = {'全部': 'all', '打掃': 'cleaning', '備品': 'amenity', '修繕': 'repair', '其他': 'other'};

String? _cell(Map<String, String> row, String column) {
  final value = row[column]?.trim();
  return (value == null || value.isEmpty) ? null : value;
}

Steps poolSteps(World Function() world) => Steps()
  ..def('飯店有以下員工：', (t, a, table) async {
    for (final row in table!) {
      final dept = await backend('dept', [row['部門']]) as String;
      final created = await backend('createStaff', [row['姓名'], dept, dept, 'active']) as Map<String, dynamic>;
      final floor = _cell(row, '負責樓層');
      if (floor != null) await backend('assignPlanRoom', [created['id'], int.parse(floor)]);
      world().staffByName[row['姓名']!] = created;
    }
  })
  ..def('房務待認領有以下任務：', (t, a, table) async {
    for (final row in table!) {
      final floor = _cell(row, '樓層');
      await backend('createHousekeepingPoolTask', [
        _cell(row, '房號'),
        floor == null ? null : int.parse(floor),
        _cell(row, '內容'),
        await backend('taskType', [_cell(row, '類別') ?? '其他']),
        await backend('poolSource', [_cell(row, '來源') ?? '住客掃碼']),
        _cell(row, '標記') == '優先通知',
        null,
        null,
        null,
        null,
      ]);
    }
  })
  ..def('"(.+)" (?:已)?在 App 打開待認領', (t, a, _) => world().ensureOnPool(t, world().staff(a[0])))
  ..def('"(.+)" 點選待認領分類 "(.+)"', (t, a, _) async {
    await world().ensureOnPool(t, world().staff(a[0]));
    // 等清單載完才點分類：App 的 _fetch 沒擋晚到的舊回應，載入中就點會被「全部」的結果蓋掉。
    await eventually(t, () => find.byType(PoolLoading).evaluate().isEmpty, isTrue);
    await tapId(t, 'pool.category.${_categoryKeys[a[1]]!}.chip');
  })
  ..def('"(.+)" 點待認領空狀態的動作鈕', (t, a, _) async {
    await eventually(t, () => find.byType(PoolLoading).evaluate().isEmpty, isTrue);
    await tapId(t, 'pool.empty-state.action');
  })
  ..def('待認領空狀態顯示標題 "(.+)" 與說明 "(.+)"', (t, a, _) async {
    try {
      await waitFor(t, 'pool.empty-state', timeout: const Duration(seconds: 3));
    } on TestFailure {
      fail('等不到 pool.empty-state；此時畫面上的單卡：${poolCardRoomsOnScreen(t)}');
    }
    await eventually(t, () => t.getSemantics(byId('pool.empty-state').first).label,
        allOf(contains(a[0]), contains(a[1])));
  })
  ..def('待認領空狀態的動作鈕是 "(.+)"', (t, a, _) async {
    expect(await labelOf(t, 'pool.empty-state.action'), contains(a[0]));
  })
  ..def('待認領空狀態沒有動作鈕', (t, a, _) async {
    await waitFor(t, 'pool.empty-state');
    expect(byId('pool.empty-state.action'), findsNothing);
  })
  ..def('待認領列表依序為 (.+)', (t, a, _) async {
    await eventually(t, () => poolCardRoomsOnScreen(t), equals(a[0].split('、')));
  });
