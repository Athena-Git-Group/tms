// 「房間交辦」模組的步驟。每一句對應 specs/truth/features/ios-app/房間交辦/dsl.md 的一列，
// 語意以那一列的「App 實作語意」為準。
//
// 任務頁的交辦有兩種呈現：任務還沒開始、交辦也還沒讀過時，整段交辦攤開在頁面上方
// （task.handover.callout，底下是 task.handover.{i}.meta／content）；其他時候收成資訊列
// 「交辦 N 則」（task.info-row.handovers，沒讀過時列首有未讀圓點 task.handover.unread-dot），
// 點進去才是清單（room-info.handover.{i}.meta／content）。
import 'package:flutter_test/flutter_test.dart';

import '../support/app_hooks.dart';
import '../support/backend.dart';
import '../support/finders.dart';
import '../support/step_registry.dart';
import '../support/world.dart';

void registerHandoverSteps(StepRegistry r) {
  _registerGiven(r);
  _registerThen(r);
}

// ───────────────────────── Given ─────────────────────────

void _registerGiven(StepRegistry r) {
  r.def(r'^"([^"]+)" (\S+) 凍結的交班單中 "([^"]+)" 的項目為 "([^"]+)"$', (c) async {
    final author = c.world.staff(c.arg(0));
    final roomNo = c.arg(2);
    final content = c.arg(3);
    // 交班單的日期用手機（＝後端時鐘）的今天，時刻用句子裡的 HH:mm。
    final frozenAt = World.parseMoment('今天 ${c.arg(1)}', AppHooks.deviceNow());
    await backend('freezeHandoverItem', [author['dept'], isoWithOffset(frozenAt), roomNo, content, author['name']]);

    // 權威狀態落地：後端有這一筆交班項目。
    final rows = await queryRows(
      'SELECT count(*) AS n FROM handovers h, jsonb_array_elements(h.snapshot) item '
      "WHERE h.tenant_id = ? AND item->>'target' = ? AND item->>'content' = ? AND item->>'authorName' = ?",
      [await tenantId(), roomNo, content, author['name']],
    );
    expect((rows.single['n'] as num).toInt(), greaterThan(0), reason: '後端應有「$roomNo」的交班項目「$content」');
  });

  r.def('後端的 {string} 是 {string} 清完後被判定 {string} 不合格、因原負責人下班改由 {string} 接手的單', (c) async {
    final roomNo = c.arg(0);
    final original = c.world.staff(c.arg(1));
    final failedItem = c.arg(2);
    final successor = c.world.staff(c.arg(3));

    // 同後端「房間交辦」模組的同義 Given：原負責人清完 → 主管查房判這一項不合格 → 原負責人下班改派接手人。
    final taskId =
        await backend('createTask', [roomNo, '退房清潔', 'cleaning', 'housekeeping', 35, 'done', original, null, null, false])
            as String;
    await backend('failInspection', [taskId, c.world.onlyManager(), failedItem]);
    await backend('reassignAfterShiftEnd', [taskId, successor]);

    // 權威狀態落地：accepted、redo 1、負責人是接手人。
    final task = await c.world.taskRowByRoomNo(roomNo);
    expect(task['state'], 'accepted', reason: '「$roomNo」查房退回並換人後應為 accepted');
    expect((task['redo_count'] as num?)?.toInt(), 1, reason: '「$roomNo」查房退回一次後 redo_count 應為 1');
    expect('${task['assignee_id']}', '${successor['id']}', reason: '「$roomNo」的負責人應是接手人「${successor['name']}」');
  });
}

// ───────────────────────── Then ─────────────────────────

void _registerThen(StepRegistry r) {
  // 副作用：交辦收在資訊列時，這一句會點進交辦清單讀完再退回任務頁（那一頁的未讀圓點會消失，不寫後端）。
  r.def('交辦區顯示以下項目：', (c) async {
    final expected = c.table;
    final onBackend = await _backendHandovers(c);
    final actual = await _readHandoverRows(c, onBackend.length);

    expect(actual.length, expected.length,
        reason: '交辦區的項目數預期 ${expected.length} 筆，實際 ${actual.length} 筆：${_describe(actual)}');

    final remaining = [...actual];
    for (final row in expected) {
      final source = requireCell(row, '來源');
      final author = requireCell(row, '作者');
      final content = requireCell(row, '內容');
      final time = cell(row, '時間');
      final metaPrefix = '$source · $author';
      final expectedMeta = time == null ? metaPrefix : '$metaPrefix · $time';
      final index = remaining.indexWhere((item) =>
          (time == null ? (item.meta == metaPrefix || item.meta.startsWith('$metaPrefix · ')) : item.meta == expectedMeta) &&
          item.content == content);
      if (index < 0) {
        fail('交辦區找不到符合的項目：來源／作者／時間＝「$expectedMeta」、內容＝「$content」（實際＝${_describe(actual)}）');
      }
      remaining.removeAt(index);
    }

    _expectSameAsBackend(actual, onBackend);
  });

  r.def('交辦區的未讀標示為 {string}', (c) async {
    final visibility = c.arg(0);
    if (visibility != '顯示' && visibility != '隱藏') {
      throw ArgumentError('找不到「$visibility」在可見狀態對照表中的權威值（顯示／隱藏）');
    }
    await waitOnScreen(c.t, 'task.screen');
    final viewer = c.world.requireLoggedIn();
    final taskId = '${(await c.world.taskRowByRoomNo(_currentRoomNo(c)))['id']}';

    Future<int> readCount() async {
      final rows = await queryRows(
        'SELECT count(*) AS n FROM handover_reads WHERE tenant_id = ? AND task_id = ?::uuid AND staff_id = ?::uuid',
        [await tenantId(), taskId, viewer['id']],
      );
      return (rows.single['n'] as num).toInt();
    }

    if (visibility == '顯示') {
      // 還沒開始的任務，App 把未讀的交辦整段攤開在頁面上方（task.handover.callout），這時沒有資訊列、
      // 也就沒有圓點；攤開的那一段本身就是未讀的呈現。其餘情況看資訊列上的圓點。
      await eventually(c.t, () => onScreen('task.handover.unread-dot') || onScreen('task.handover.callout'), isTrue,
          reason: '交辦區應顯示未讀標示（task.handover.unread-dot，或未讀時攤開的 task.handover.callout）');
      expect(await readCount(), 0, reason: '畫面顯示未讀，後端 handover_reads 不應有這位員工對這張單的已讀紀錄');
      expect((await c.world.getJson('/tasks/$taskId', viewer))['handoverRead'] ?? false, isFalse,
          reason: '畫面顯示未讀，後端 readTasks 的 handoverRead 應為 false');
    } else {
      await waitGone(c.t, 'task.handover.unread-dot');
      await waitGone(c.t, 'task.handover.callout');
      await eventuallyAsync(c.t, readCount, greaterThan(0), reason: '畫面沒有未讀標示，後端 handover_reads 應有這位員工對這張單的已讀紀錄');
      expect((await c.world.getJson('/tasks/$taskId', viewer))['handoverRead'], isTrue,
          reason: '畫面沒有未讀標示，後端 readTasks 的 handoverRead 應為 true');
    }
  });

  r.def('任務頁的退回資訊逐欄顯示如下：', (c) async {
    await waitFor(c.t, 'task.status-row.return-info');
    final summary = await _backendReturnSummary(c);
    for (final row in c.table) {
      final item = requireCell(row, '項目');
      final expected = requireCell(row, '值');
      final id = switch (item) {
        '標題' => 'task.status-row.return-info.title',
        '原因' => 'task.status-row.return-info.reason',
        _ => throw ArgumentError('找不到「$item」在退回資訊項目對照表中的權威值（標題／原因）'),
      };
      await waitFor(c.t, id);
      await eventually(c.t, () => semanticsOf(c.t, id).label, expected, reason: '退回資訊的「$item」段應等於「$expected」');
      // 與後端 returnInfo.summary 對應的那一段一致：標題在最前面、原因在最後面，中間的連接符不管。
      expect(item == '標題' ? summary.startsWith(expected) : summary.endsWith(expected), isTrue,
          reason: '退回資訊的「$item」段「$expected」應與後端 returnInfo.summary「$summary」對應的那一段一致');
    }
  });

  r.def('任務頁的退回資訊顯示操作提示內文', (c) async {
    final body = await labelOf(c.t, 'task.status-row.return-info.body');
    expect(body.trim(), isNotEmpty, reason: '退回資訊的操作提示內文應非空');
    // 提示只在後端說這張單是退回單時才該出現。
    await _backendReturnSummary(c);
  });

  // 副作用：交辦收在資訊列時，這一句會點進交辦清單讀完再退回任務頁（那一頁的未讀圓點會消失，不寫後端）。
  r.def('交辦區沒有主管交代', (c) async {
    final onBackend = await _backendHandovers(c);
    final actual = await _readHandoverRows(c, onBackend.length);
    for (final item in actual) {
      if (item.meta == '主管交代' || item.meta.startsWith('主管交代 · ')) {
        fail('交辦區預期沒有主管交代，實際找到一則：${item.meta}／${item.content}');
      }
    }
    _expectSameAsBackend(actual, onBackend);
    expect(onBackend.where((item) => item.meta.startsWith('主管交代')), isEmpty,
        reason: '後端 TaskDetail.handovers 不應有 kind=manager_note 的項目');
  });
}

// ───────────────────────── helper ─────────────────────────

typedef _Handover = ({String meta, String content});

const _sourceText = {
  'shift_handover': '交班單',
  'desk_note': '櫃檯備註',
  'requeue_progress': '接手進度',
  'manager_note': '主管交代',
};

String _currentRoomNo(StepContext c) =>
    c.world.currentTaskRoomNo ?? (throw StateError('還沒有打開任何任務頁——劇本是否漏了「在 App 打開 … 的任務頁」？'));

String _describe(List<_Handover> rows) => [for (final r in rows) '「${r.meta}／${r.content}」'].toString();

/// 後端 readTasks（GET /tasks/{id}，不會寫已讀紀錄）以目前登入的人讀到的任務內容。
Future<Map<String, dynamic>> _backendTaskDetail(StepContext c) async {
  final task = await c.world.taskRowByRoomNo(_currentRoomNo(c));
  return c.world.getJson('/tasks/${task['id']}', c.world.requireLoggedIn());
}

/// 後端 TaskDetail.handovers，轉成畫面上的「來源 · 作者 · HH:mm」與內容。
Future<List<_Handover>> _backendHandovers(StepContext c) async {
  final detail = await _backendTaskDetail(c);
  return [
    for (final raw in (detail['handovers'] as List? ?? const []).cast<Map>())
      (
        meta: [
          _sourceText[raw['kind']] ?? '${raw['kind']}',
          '${raw['author'] ?? ''}',
          if (raw['at'] case final String at) _hhmm(DateTime.parse(at).toLocal()),
        ].join(' · '),
        content: '${raw['content'] ?? ''}',
      ),
  ];
}

String _hhmm(DateTime at) => '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';

/// 後端 returnInfo.summary；這張單不是退回單就報錯。
Future<String> _backendReturnSummary(StepContext c) async {
  final summary = ((await _backendTaskDetail(c))['returnInfo'] as Map?)?['summary'] as String?;
  if (summary == null || summary.isEmpty) fail('後端「${_currentRoomNo(c)}」的 returnInfo.summary 是空的，畫面卻顯示退回資訊');
  return summary;
}

void _expectSameAsBackend(List<_Handover> onScreen, List<_Handover> onBackend) {
  String key(_Handover h) => '${h.meta}／${h.content}';
  expect([for (final h in onScreen) key(h)]..sort(), [for (final h in onBackend) key(h)]..sort(),
      reason: '交辦區的項目應與後端 TaskDetail.handovers 一致');
}

List<_Handover> _rowsWithPrefix(WidgetTester t, String prefix) {
  final ids = idsMatching(t, RegExp('^${RegExp.escape(prefix)}\\.(\\d+)\\.meta\$'));
  final indexes = {for (final m in ids) int.parse(m.group(1)!)}.toList()..sort();
  return [
    for (final i in indexes)
      (
        meta: semanticsOf(t, '$prefix.$i.meta').label,
        content: exists('$prefix.$i.content') ? semanticsOf(t, '$prefix.$i.content').label : '',
      ),
  ];
}

/// 讀任務頁交辦區現在的全部項目。[backendCount] 是後端這張單的交辦則數，用來判斷要等哪一種呈現：
/// 0 則時等任務頁載入完成、確認頁面上沒有交辦區；有交辦時等攤開的那一段或資訊列出現。
/// 交辦收在資訊列時點進清單讀完再退回任務頁（點進去只會讓這一頁的未讀圓點消失，不寫後端）。
Future<List<_Handover>> _readHandoverRows(StepContext c, int backendCount) async {
  final t = c.t;
  await waitOnScreen(t, 'task.screen');
  final loading = find.descendant(
    of: byId('task.screen'),
    matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == 'CupertinoActivityIndicator'),
  );
  await eventually(t, () => loading.evaluate().isEmpty, isTrue, reason: '任務頁一直在載入');

  if (backendCount == 0) {
    // 沒有交辦時頁面上不該有交辦區；多等一拍，確定不是還沒畫出來。
    await t.pump(const Duration(milliseconds: 300));
    if (!exists('task.handover.callout') && !exists('task.info-row.handovers')) return [];
  } else {
    await eventually(t, () => exists('task.handover.callout') || exists('task.info-row.handovers'), isTrue,
        reason: '後端這張單有 $backendCount 則交辦，任務頁應出現交辦區');
  }

  if (exists('task.handover.callout')) {
    await eventually(t, () => _rowsWithPrefix(t, 'task.handover').length, greaterThanOrEqualTo(backendCount),
        reason: '交辦區的項目還沒畫完');
    return _rowsWithPrefix(t, 'task.handover');
  }

  await tapUntilVisible(t, 'task.info-row.handovers', 'room-info.handovers.screen');
  await eventually(t, () => _rowsWithPrefix(t, 'room-info.handover').length, greaterThanOrEqualTo(backendCount),
      reason: '交辦清單的項目還沒畫完');
  final rows = _rowsWithPrefix(t, 'room-info.handover');
  await tapId(t, 'nav.back-button');
  await waitGone(t, 'room-info.handovers.screen');
  await waitOnScreen(t, 'task.screen');
  return rows;
}
