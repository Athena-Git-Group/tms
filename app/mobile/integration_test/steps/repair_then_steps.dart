// 「工務單」模組的 Then：對應 specs/truth/features/ios-app/工務單/dsl.md「Then 句型」的每一列。
// 每一句除了看畫面，也查後端權威狀態（資料庫或以目前登入者身分讀 API），兩邊要一致。
//
// 分四段：報修面板、工務首頁與工務待認領、工務單詳情（三種視角共用）、主管驗收。
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_hooks.dart';
import '../support/backend.dart';
import '../support/finders.dart';
import '../support/step_registry.dart';
import '../support/world.dart';
import 'repair_support.dart';

void registerRepairThenSteps(StepRegistry r) {
  _registerRepairSheetThen(r);
  _registerEngineeringThen(r);
  _registerTicketDetailThen(r);
  _registerVerificationThen(r);
}

// ───────────────────────── 報修面板 ─────────────────────────

const _judgementCard = 'repair.urgent-judgement.card';
const _offlineQueuedLabel = 'ticket.summary.offline-queued-label';
const _pendingCountId = 'system.offline-bar.pending-count';

void _registerRepairSheetThen(StepRegistry r) {
  // 「這張照片」是剛拍的那一張（最後一張縮圖）。照片還沒送出，後端沒有這張照片可比；
  // 這裡比 App 揭露在縮圖上的浮水印文字，並確認它用的是手機現在的時間。
  r.def('這張照片的浮水印為 {string}', (c) async {
    final expected = c.arg(0);
    await eventually(c.t, () => photoThumbnailCount(c.t, repairPhotoPrefix), greaterThan(0), reason: '報修畫面上沒有任何照片');
    final id = '$repairPhotoPrefix${photoThumbnailCount(c.t, repairPhotoPrefix)}.watermark-label';
    await eventually(c.t, () => labelNow(c.t, id) ?? '', contains(expected), reason: '照片浮水印（$id）不符');
    if (AppHooks.deviceClockIso != null) {
      final now = AppHooks.deviceNow();
      String two(int n) => n.toString().padLeft(2, '0');
      final fromDevice = '${repairRoomNo(c.world)} · ${two(now.month)}/${two(now.day)} ${two(now.hour)}:${two(now.minute)}';
      expect(labelNow(c.t, id), fromDevice, reason: '浮水印應是「房號 · 手機現在的時間」');
    }
  });

  r.def('後端沒有收到這張工務單', (c) async {
    await expectNoTicketReceived(c, '這張工務單沒有送出');
  });

  r.def('報修畫面仍只有 {int} 張照片', (c) async {
    final expected = int.parse(c.arg(0));
    await waitFor(c.t, 'repair.sheet');
    await eventually(c.t, () => photoThumbnailCount(c.t, repairPhotoPrefix), expected, reason: '報修畫面的照片縮圖數不符');
  });

  r.def('送出鈕為 {string}', (c) async {
    final expected = enabledFromChinese(c.arg(0));
    const id = 'repair.submit-button';
    await waitFor(c.t, id);
    await eventuallyAsync(c.t, () => isEnabled(c.t, id), expected, reason: '送出鈕應為「${c.arg(0)}」');
    if (!expected) {
      // 禁用不是事後才報錯：點下去面板不會動，後端也不會收到單。
      await tapDisabled(c.t, id);
      expect(exists('repair.sheet') || exists('repair.create-sheet'), isTrue, reason: '點了禁用的送出鈕，面板不該關掉');
      await expectNoTicketReceived(c, '送出鈕是禁用的');
    }
  });

  r.def('照片欄位提示 {string}', (c) async {
    await eventually(c.t, () => labelNow(c.t, 'repair.photo.count-label') ?? '', contains(c.arg(0)),
        reason: '照片欄位標題（repair.photo.count-label）應包含「${c.arg(0)}」');
  });

  r.def('加入照片的按鈕已消失', (c) async {
    await waitFor(c.t, 'repair.sheet');
    await waitGone(c.t, 'repair.photo.add-button');
  });

  r.def('報修畫面標示第 {int} 張照片上傳失敗，並提供只重試這一張', (c) async {
    final failed = int.parse(c.arg(0));
    await eventually(c.t, () => labelNow(c.t, '$repairPhotoPrefix$failed.upload-status') ?? '', contains('失敗'),
        timeout: submitTimeout, reason: '第 $failed 張照片應標示上傳失敗');
    final retryId = '$repairPhotoPrefix$failed.retry-button';
    await waitFor(c.t, retryId);
    expect(await isEnabled(c.t, retryId), isTrue, reason: '第 $failed 張照片的重試在畫面上，但不可點');

    final total = photoThumbnailCount(c.t, repairPhotoPrefix);
    for (var i = 1; i <= total; i++) {
      if (i == failed) continue;
      await eventually(c.t, () => labelNow(c.t, '$repairPhotoPrefix$i.upload-status'), '已上傳',
          timeout: uploadTimeout, reason: '只有第 $failed 張該失敗，第 $i 張應顯示已上傳');
      expect(exists('$repairPhotoPrefix$i.retry-button'), isFalse, reason: '第 $i 張沒有失敗，不該有重試');
    }
    // 有照片沒上傳成功，送出鈕要擋著。
    expect(await isEnabled(c.t, 'repair.submit-button'), isFalse, reason: '有照片上傳失敗時送出鈕應禁用');
  });

  // 「重新開啟 App 後仍在」主線驗不到：行程內的重開會把待送出佇列一起清掉。
  r.def('工務單與照片保存在手機，畫面標示待送出', (c) async {
    final baseline = c.world.requireOfflineBaseline();
    final expected = baseline.pendingCount + 1;
    await waitFor(c.t, _offlineQueuedLabel);
    await eventually(c.t, () => AppHooks.pendingSyncCount, expected,
        reason: 'App 本機的待送出佇列應多一筆（離線前 ${baseline.pendingCount} 筆）');
    await waitFor(c.t, _pendingCountId);
    await eventually(c.t, () => labelNow(c.t, _pendingCountId)?.trim(), '$expected', reason: '離線列的待同步筆數（$_pendingCountId）不符');
    expect(photoThumbnailCount(c.t, repairPhotoPrefix), greaterThan(0), reason: '照片應還留在報修畫面上');
    await expectNoTicketReceived(c, '離線送出的單只會留在手機');
  });

  r.def(r'^後端只有 (\d+) 張 (\S+) 冷氣工務單$', (c) async {
    final expected = int.parse(c.arg(0));
    final roomNo = c.arg(1);
    Future<int> count() async => (await queryRows(
          'SELECT rt.ticket_no FROM repair_tickets rt '
          'JOIN tasks t ON t.tenant_id = rt.tenant_id AND t.id = rt.task_id '
          'JOIN rooms r ON r.tenant_id = rt.tenant_id AND r.id = rt.room_id '
          "WHERE rt.tenant_id = ? AND r.room_no = ? AND rt.category = 'air_conditioning' "
          "AND t.state NOT IN ('done', 'inspected', 'closed', 'cancelled')",
          [await tenantId(), roomNo],
        ))
            .length;
    final why = '「$roomNo」未結案的冷氣工務單應為 $expected 張——重送用的是同一把 Idempotency-Key 嗎？';
    await eventuallyAsync(c.t, count, expected, timeout: submitTimeout, reason: why);
    // 重送如果各建一張，會在之後才冒出來；再等一下確認沒有多。
    await c.t.pump(const Duration(seconds: 1));
    expect(await count(), expected, reason: why);
  });

  r.def('畫面不再標示待送出', (c) async {
    await waitGone(c.t, _offlineQueuedLabel, timeout: submitTimeout);
    await c.world.waitForPendingSyncDrained(c.t);
    if (exists(_pendingCountId)) {
      expect(labelNow(c.t, _pendingCountId)?.trim(), '0', reason: '離線列不該還有待同步的筆數');
    }
  });

  // 「點下去會進入補照片流程」：拍一張再點，確認這張照片真的補到那張既有的單上，不會另開新單。
  // 副作用：這一句會真的拍一張照片補到那張單上（後端多一張報修照片），報修面板也會關掉。
  r.def('畫面提供補充照片到 {string} 的選項', (c) async {
    final ticketNo = c.arg(0);
    const buttonId = 'repair.duplicate-ticket.add-photo-button';
    await eventually(c.t, () => labelNow(c.t, 'repair.duplicate-ticket.banner') ?? '', contains(ticketNo),
        reason: '重複提示應指出既有的單「$ticketNo」');
    await waitFor(c.t, buttonId);
    expect(await isEnabled(c.t, buttonId), isTrue, reason: '補照片到「$ticketNo」的按鈕在畫面上，但不可點');

    final row = await ticketRowByNo(ticketNo);
    expect(row['state'], isNot(anyOf('done', 'inspected', 'closed', 'cancelled')),
        reason: '「$ticketNo」在後端已結案（${row['state']}），不該被當成可以補照片的重複單');

    Future<int> reportPhotos() async => (await queryRows(
          "SELECT id FROM repair_photos WHERE tenant_id = ? AND ticket_task_id = ?::uuid AND purpose = 'report'",
          [await tenantId(), row['task_id']],
        ))
            .length;
    final photosBefore = await reportPhotos();
    final ticketsBefore = (await ticketRows('1 = 1')).length;
    await addPhoto(c.t, repairPhotoPrefix, uploadsOnAdd: false);
    await scrollToAndTapId(c.t, buttonId);
    await eventuallyAsync(c.t, reportPhotos, photosBefore + 1,
        timeout: submitTimeout, reason: '點「補充照片到這張單」之後，「$ticketNo」的報修照片應多一張');
    await waitGone(c.t, 'repair.sheet');
    expect((await ticketRows('1 = 1')).length, ticketsBefore, reason: '補照片不該另開新的工務單');
  });

  r.def('畫面顯示系統判定為急件，理由 {string}', (c) async {
    final reason = c.arg(0);
    await eventually(c.t, () => labelNow(c.t, _judgementCard) ?? '', contains('系統判定：急件 · $reason'), reason: '急件判定卡不符');
    final roomNo = repairRoomNo(c.world);
    final reservations = await _todayReservations(roomNo);
    if (reservations.isEmpty) fail('畫面判成急件，但後端「$roomNo」今天沒有未作廢的訂單，判定沒有真相可依');
    expect(_urgentRuleOf(reservations.first), reason, reason: '急件理由與後端依訂房算出的判定不一致');
    _expectJudgementNotEditable(c.t);
  });

  r.def('畫面顯示系統判定為一般件', (c) async {
    await eventually(c.t, () => labelNow(c.t, _judgementCard) ?? '', contains('系統判定：一般件'), reason: '急件判定卡不符');
    final roomNo = repairRoomNo(c.world);
    final reservations = await _todayReservations(roomNo);
    if (reservations.isNotEmpty) {
      fail('畫面判成一般件，但後端「$roomNo」今天有訂單（${_urgentRuleOf(reservations.first)}），該判成急件');
    }
    _expectJudgementNotEditable(c.t);
  });

  r.def('畫面顯示急件判定由系統依飯店設定規則決定，房務不能更改', (c) async {
    await eventually(c.t, () => labelNow(c.t, _judgementCard) ?? '',
        allOf(contains('依飯店設定的規則判定'), contains('房務不能更改')),
        reason: '急件判定卡應有固定說明文字');
    _expectJudgementNotEditable(c.t);
  });
}

/// [roomNo] 今天入住、沒有作廢的訂單（最早入住的那一筆）。
Future<List<Json>> _todayReservations(String roomNo) async => queryRows(
      "SELECT rc.checkin_at, (rc.attrs ->> 'vip') = 'true' AS vip "
      'FROM reservations_cache rc '
      'JOIN rooms r ON r.tenant_id = rc.tenant_id AND r.id = rc.room_id '
      'WHERE rc.tenant_id = ? AND r.room_no = ? AND rc.superseded_at IS NULL '
      'AND rc.checkin_at >= CURRENT_DATE AND rc.checkin_at < CURRENT_DATE + 1 '
      'ORDER BY rc.checkin_at LIMIT 1',
      [await tenantId(), roomNo],
    );

/// 後端依訂房判急件時的理由寫法：`VIP · 15:00 入住` 或 `15:00 入住`。
String _urgentRuleOf(Json reservation) {
  final checkin = momentOf(reservation['checkin_at']).toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${reservation['vip'] == true ? 'VIP · ' : ''}${two(checkin.hour)}:${two(checkin.minute)} 入住';
}

/// 急件判定卡上沒有任何可以改判定的元件：沒有按鈕、切換或選項類的 id，也沒有開關或按鈕元件。
void _expectJudgementNotEditable(WidgetTester t) {
  final controls = [
    for (final m in idsMatching(t, RegExp(r'^repair\.urgent-judgement\..*(-button|-toggle|\.chip)$'))) m.group(0),
  ];
  expect(controls, isEmpty, reason: '急件判定卡上不該有可以改判定的元件');
  final widgets = find.descendant(
    of: byId(_judgementCard),
    matching: find.byWidgetPredicate(
      (w) =>
          w.runtimeType.toString() == 'CupertinoSwitch' ||
          isCupertinoButton(w) ||
          (w is GestureDetector && w.onTap != null),
    ),
  );
  expect(widgets.evaluate(), isEmpty, reason: '急件判定卡上不該有開關或按鈕');
}

// ───────────────────────── 工務首頁與工務待認領 ─────────────────────────

/// tasks.source 的值 → 後端 PoolItem.source 可能回的值（API 用的是另一套名字）。
const _poolSourcesByTaskSource = {
  'staff': ['staff', 'staff_report'],
  'desk': ['desk', 'desk_forward'],
};


final _englishCode = RegExp(
    r'\b(cleaning|amenity|repair|other|air_conditioning|plumbing_electrical|furniture_equipment|door_lock)\b');

void _registerEngineeringThen(StepRegistry r) {
  r.def('工務首頁顯示手上 {int} 張、今天已完修 {int} 張、急件 {int} 張', (c) async {
    final viewer = c.world.requireLoggedIn();
    final expected = {
      'engHome.progress.in-hand-count': int.parse(c.arg(0)),
      'engHome.progress.repaired-count': int.parse(c.arg(1)),
      'engHome.progress.urgent-count': int.parse(c.arg(2)),
    };
    for (final entry in expected.entries) {
      await waitFor(c.t, entry.key);
      await eventually(c.t, () => labelNow(c.t, entry.key)?.trim(), '${entry.value}', reason: '${entry.key} 應顯示 ${entry.value}');
    }

    // 後端工務視角的今日進度（getMyToday）。
    final summary = ((await c.world.myToday(viewer))['engineeringSummary'] as Map?)?.cast<String, dynamic>() ?? const {};
    expect(summary['openCount'], expected['engHome.progress.in-hand-count'], reason: 'getMyToday 的 engineeringSummary.openCount 不符');
    expect(summary['completedToday'], expected['engHome.progress.repaired-count'],
        reason: 'getMyToday 的 engineeringSummary.completedToday 不符');
    expect(summary['urgentCount'], expected['engHome.progress.urgent-count'], reason: 'getMyToday 的 engineeringSummary.urgentCount 不符');

    // 資料庫裡這位工務名下的單。
    Future<int> count(String condition) async =>
        (await ticketRows('t.assignee_id = ?::uuid AND $condition', [viewer['id']])).length;
    expect(await count("t.state IN ('accepted', 'doing')"), expected['engHome.progress.in-hand-count'],
        reason: '後端「手上（已接單／維修中）」的工務單張數不符');
    expect(await count("t.state = 'done'"), expected['engHome.progress.repaired-count'], reason: '後端「今天已完修」的工務單張數不符');
    expect(await count("t.state IN ('accepted', 'doing') AND t.urgent = true"), expected['engHome.progress.urgent-count'],
        reason: '後端「急件（手上單中的急件）」的工務單張數不符');
  });

  // 「全部」這塊磚不顯示筆數，只能跟後端與列表上的單卡數比；其餘的磚比徽章上的數字（0 筆沒有徽章）。
  r.def('工務待認領分類標籤顯示如下：', (c) async {
    await c.world.waitPoolLoaded(c.t);
    final pool = await engineeringPool(c.world);
    final counts = (pool['counts'] as Map?)?.cast<String, dynamic>() ?? const {};
    final total = (pool['items'] as List? ?? const []).length;
    for (final row in c.table) {
      final label = requireCell(row, '來源');
      final key = lookup(poolCategoryKeyByLabel, label, '工務待認領分類');
      final expected = intCell(row, '筆數') ?? (throw ArgumentError('資料表缺少必填欄位「筆數」：$row'));
      final chipId = 'engPool.category.$key.chip';
      await waitFor(c.t, chipId);
      expect('${labelNow(c.t, chipId)}\n${textsUnder(chipId).join('\n')}', contains(label), reason: '$chipId 應顯示「$label」');
      if (key == 'all') {
        expect(total, expected, reason: '後端工務待認領（不分流）的張數不符');
        if (selectedPoolCategoryKey() == 'all') {
          await eventually(c.t, () => poolCardTicketNos(c.t).length, expected, reason: '「全部」底下的單卡張數不符');
        }
      } else {
        await eventually(c.t, () => poolCategoryBadgeCount(key) ?? 0, expected, reason: '分流磚「$label」的筆數不符');
        final countKey = poolCountKeyByCategoryKey[key]!;
        expect((counts[countKey] as num?)?.toInt() ?? 0, expected, reason: '後端 GET /pool 的 counts.$countKey 不符');
      }
    }
  });

  r.def('工務待認領中 {string} 的類別標示為 {string}', (c) async {
    final ticketNo = c.arg(0);
    final category = c.arg(1);
    final expectedCode = lookup(categoryKeyByShortLabel, category, '類別標示');
    final labelId = 'engPool.item.$ticketNo.category-label';
    await waitFor(c.t, labelId);
    List<String> shown() {
      final label = labelNow(c.t, labelId) ?? '';
      return label.trim().isEmpty ? textsUnder(labelId) : label.split('\n');
    }

    await eventually(c.t, () => shown().isNotEmpty && shown().every((line) => line.trim() == category), isTrue,
        reason: '「$ticketNo」單卡房號方塊的類別應為「$category」');

    // 單卡上任何文字都不是英文代碼。
    final cardId = _poolCardId(ticketNo);
    final onCard = [semanticsOf(c.t, cardId).label, ...textsUnder(cardId)];
    expect(onCard.where(_englishCode.hasMatch), isEmpty, reason: '「$ticketNo」單卡上不該出現英文代碼');

    final item = await engineeringPoolItem(c.world, ticketNo);
    expect(item['repairCategory'], expectedCode, reason: '「$ticketNo」的 PoolItem.repairCategory 應為 $expectedCode（$category）');
    expect((await ticketRowByNo(ticketNo))['category'], expectedCode, reason: '「$ticketNo」在後端的類別不符');
  });

  r.def('工務待認領中 {string} 的來源標示為 {string}', (c) async {
    final ticketNo = c.arg(0);
    final source = c.arg(1);
    final taskSource = lookup(ticketSourceByLabel, source, '來源標示');
    final labelId = 'engPool.item.$ticketNo.source-label';
    await waitFor(c.t, labelId);
    // 來源標籤的 label 與它底下的文字會併成兩行同樣的字，取第一行比。
    await eventually(c.t, () => labelNow(c.t, labelId)?.split('\n').first.trim(), source, reason: '「$ticketNo」的來源標示不符');

    expect((await ticketRowByNo(ticketNo))['source'], taskSource, reason: '後端 tasks.source 應為 $taskSource（$source）');
    final item = await engineeringPoolItem(c.world, ticketNo);
    expect(_poolSourcesByTaskSource[taskSource], contains(item['source']), reason: '「$ticketNo」的 PoolItem.source 與「$source」對不上');
  });

  r.def(r'^工務待認領依序為 (.+)$', (c) async {
    final expected = splitList(c.arg(0));
    await c.world.waitPoolLoaded(c.t);
    for (final ticketNo in expected) {
      await waitFor(c.t, _poolCardId(ticketNo));
    }
    await eventually(c.t, () => poolCardTicketNos(c.t), expected, reason: '工務待認領的單卡順序不符');

    for (final ticketNo in expected) {
      expect((await ticketRowByNo(ticketNo))['state'], 'pool', reason: '「$ticketNo」在後端應為待認領');
    }
    // 用畫面上選的那塊分流磚向後端要同一份清單，順序要一樣。
    final query = poolQueryByCategoryKey[selectedPoolCategoryKey()]!;
    final items = ((await engineeringPool(c.world, query: query))['items'] as List? ?? const []).cast<Json>();
    expect([for (final item in items) item['ticketNo']], expected, reason: '後端 GET /pool（$query）回的順序與畫面不一致');
  });

  r.def('工務待認領中 {string} 標示驗收退回，原因 {string}', (c) async {
    final ticketNo = c.arg(0);
    final reason = c.arg(1);
    final labelId = 'engPool.item.$ticketNo.verification-return-label';
    await waitFor(c.t, labelId);
    await eventually(c.t, () => labelNow(c.t, labelId) ?? '', contains('驗收退回'), reason: '「$ticketNo」應有「驗收退回」標籤');
    expect(textsUnder(_poolCardId(ticketNo)), contains(reason), reason: '「$ticketNo」單卡的副文應等於原因「$reason」');

    final item = await engineeringPoolItem(c.world, ticketNo);
    expect(item['verificationReturnReason'], reason, reason: '「$ticketNo」的 PoolItem.verificationReturnReason 不符');
    expect((await ticketRowByNo(ticketNo))['last_verify_failed_reason'], reason, reason: '「$ticketNo」在後端最近一次不通過的原因不符');
  });

  r.def('工務認領撞單，畫面顯示「已被 {string} 認領」', (c) async {
    final claimerName = c.arg(0);
    final claimer = c.world.staff(claimerName);
    final viewer = c.world.requireLoggedIn();
    const alertId = 'engPool.claim-conflict-alert';
    await waitFor(c.t, alertId);
    expect(semanticsOf(c.t, alertId).label, contains(claimerName), reason: '撞單提示應包含「$claimerName」');

    final rows = await ticketRows("t.assignee_id = ?::uuid AND t.state IN ('accepted', 'doing')", [claimer['id']]);
    if (rows.isEmpty) fail('後端沒有任何工務單指派給「$claimerName」——撞單的單應仍在對方名下');
    // 畫面上的操作者沒有拿到這張單：他的今日進度裡沒有這張單（處理人是搶先者這件事，上面的查詢條件已經保證）。
    final summary = ((await c.world.myToday(viewer))['engineeringSummary'] as Map?)?.cast<String, dynamic>();
    final mine = [for (final ticket in (summary?['tickets'] as List? ?? const [])) (ticket as Map)['ticketNo']];
    for (final row in rows) {
      expect(mine, isNot(contains(row['ticket_no'])), reason: '「${viewer['name']}」的今日進度不該有「${row['ticket_no']}」');
    }

    // 對話框蓋著的時候底下的列表讀不到；按掉之後確認那張單已經從列表移除。
    await tapText(c.t, '知道了');
    await waitGone(c.t, alertId);
    await c.world.waitPoolLoaded(c.t);
    for (final row in rows) {
      final ticketNo = row['ticket_no'] as String;
      await waitGone(c.t, 'engPool.item.$ticketNo.card');
      expect(exists('engPool.item.$ticketNo.card--highlighted'), isFalse, reason: '「$ticketNo」已被「$claimerName」接走，應從待認領列表移除');
    }
    final poolItems = ((await engineeringPool(c.world))['items'] as List? ?? const []).cast<Json>();
    for (final row in rows) {
      expect(poolItems.where((item) => sameId(item['taskId'], row['task_id'])), isEmpty,
          reason: '「${row['ticket_no']}」已被接走，後端工務待認領不該還有它');
    }
  });
}

/// 工務待認領單卡的 id；從通知點進來被標亮的那一張 id 結尾不同。
String _poolCardId(String ticketNo) {
  final highlighted = 'engPool.item.$ticketNo.card--highlighted';
  return exists(highlighted) ? highlighted : 'engPool.item.$ticketNo.card';
}

// ───────────────────────── 工務單詳情 ─────────────────────────

const _summaryCard = 'ticket.status-summary-card';
const _resolutionLabel = 'ticket.resolution-label';

/// 只對應到一個後端狀態的摘要卡文案。
const _stateBySummary = {
  '等工務接單': 'pool',
  '已接單': 'accepted',
  '維修中': 'doing',
  '已修好 · 等主管驗收': 'done',
  '已完修 · 等主管驗收': 'done',
};

const _noActionClosedSummary = '已結案 · 不需處理';
const _closedPrefix = '已結案 · ';
const _reworkReporterPrefix = '退回重修中 · ';
const _reworkPrefix = '退回重修 · ';

/// 契約現行的工務單狀態值集。
const _contractTicketStates = {'pool', 'accepted', 'doing', 'done', 'closed', 'cancelled'};

/// 舊版主管審核流程的元件 id；現在都不該存在。
const _legacyReviewIds = [
  'managerTicket.approve-button',
  'managerTicket.reject-button',
  'managerTicket.reject-sheet.reason-field',
  'managerTicket.reject-sheet.submit-button',
  'ticket.resubmit-button',
];

void _registerTicketDetailThen(StepRegistry r) {
  // 用於工務單的完修回報：等送出走完（面板收起、回到工務單詳情），這段期間與之後幾秒都不能出現完成畫面那一層。
  r.def('不出現完成畫面', (c) async {
    void requireNoCelebrate() {
      if (exists('celebrate.screen')) fail('工務單的完修回報不走房務的完成畫面，但畫面上出現了 celebrate.screen 這一層覆蓋層');
    }

    final deadline = DateTime.now().add(submitTimeout);
    var settled = false;
    while (DateTime.now().isBefore(deadline)) {
      requireNoCelebrate();
      if (!exists('completeSheet.submit-button') && exists('ticket.screen')) {
        settled = true;
        break;
      }
      await c.t.pump(const Duration(milliseconds: 100));
    }
    if (!settled) {
      fail('等不到完修回報送出完成（面板沒關掉、或畫面不在工務單詳情）；這樣「沒出現完成畫面」只是因為送出還沒走完');
    }
    final observeUntil = DateTime.now().add(const Duration(seconds: 3));
    while (DateTime.now().isBefore(observeUntil)) {
      requireNoCelebrate();
      await c.t.pump(const Duration(milliseconds: 200));
    }
    requireNoCelebrate();
    expect(onScreen('ticket.screen'), isTrue, reason: '完修之後員工應留在工務單詳情');
    final row = await currentTicketRow(c.world);
    expect(row['state'], anyOf('done', 'closed'), reason: '後端應已收到這次完修（已完修或已結案），實際是 ${row['state']}');
  });

  r.def('完修回報的送出鈕為 {string}', (c) async {
    final expected = enabledFromChinese(c.arg(0));
    const id = 'completeSheet.submit-button';
    await waitFor(c.t, id);
    await eventuallyAsync(c.t, () => isEnabled(c.t, id), expected, reason: '完修回報的送出鈕應為「${c.arg(0)}」');
    final photos = photoThumbnailCount(c.t, completionPhotoPrefix);
    if (expected && photos == 0) {
      // 沒附照片還能按，只可能是選了不需處理；照片提示也要跟著換。
      expect(labelNow(c.t, 'completeSheet.photo.count-label') ?? '', contains('不需處理可以不附照片'),
          reason: '沒有照片而送出鈕可按時，照片提示應換成「不需處理可以不附照片」');
    }
    if (!expected) {
      await tapDisabled(c.t, id);
      await waitFor(c.t, id);
      final row = await currentTicketRow(c.world);
      expect(row['state'], 'doing', reason: '禁用的送出鈕不該真的送出完修，後端該單應仍為維修中');
    }
  });

  r.def('後端沒有收到這次完修', (c) async {
    // 讓可能還在路上的請求跑完再下結論。
    await c.t.pump(const Duration(milliseconds: 500));
    final row = await currentTicketRow(c.world);
    expect(row['state'], 'doing', reason: '後端該工務單應仍是維修中');
    expect(row['resolution_type'], isNull, reason: '後端該工務單不該有完修結果');
    final tenant = await tenantId();
    final events = await queryRows(
      "SELECT id FROM task_events WHERE tenant_id = ? AND task_id = ?::uuid AND type = 'completed'",
      [tenant, row['task_id']],
    );
    expect(events, isEmpty, reason: '後端不該有這張單的完修事件（task_events.type=completed）');
    final photos = await queryRows(
      "SELECT id FROM repair_photos WHERE tenant_id = ? AND ticket_task_id = ?::uuid AND purpose = 'completion'",
      [tenant, row['task_id']],
    );
    expect(photos, isEmpty, reason: '後端不該有這張單的完修照片（repair_photos.purpose=completion）');
  });

  r.def('工務單詳情顯示狀態摘要卡 {string}', (c) async {
    final text = c.arg(0);
    await waitTicketDetailLoaded(c.t);
    await eventually(c.t, () => labelNow(c.t, _summaryCard) ?? '', contains(text), reason: '狀態摘要卡（或狀態列）不符');

    final row = await currentTicketRow(c.world);
    final state = row['state'];
    void requireState(String expected) =>
        expect(state, expected, reason: '摘要卡顯示「$text」，後端狀態應為 $expected，實際是 $state');
    void requireReworking() {
      expect(state, anyOf('accepted', 'doing'), reason: '「$text」是退回重修中，後端狀態應為已接單或維修中');
      expect(row['last_verify_failed_at'], isNotNull, reason: '「$text」是退回重修中，後端 last_verify_failed_at 不該是空的');
      expect(row['task_done_at'], isNull, reason: '「$text」是退回重修中，後端 tasks.done_at 應為空');
    }

    if (text == _noActionClosedSummary) {
      requireState('closed');
      expect(row['resolution_type'], 'no_action_needed', reason: '摘要卡說不需處理結案，後端 resolution_type 不符');
      expect(row['verified_by'], isNull, reason: '不需處理結案不經主管驗收，後端不該有驗收人');
      final ticket = await readTicket(c.world, row);
      expect(ticket['resolutionType'], 'no_action_needed', reason: 'readRepairTicket.resolutionType 不符');
      expect(ticket['verifiedBy'], isNull, reason: 'readRepairTicket.verifiedBy 應為空');
    } else if (text.startsWith(_closedPrefix) && text.endsWith('驗收')) {
      requireState('closed');
      final verifier = text.substring(_closedPrefix.length, text.length - '驗收'.length).trim();
      expect(sameId(row['verified_by'], c.world.staff(verifier)['id']), isTrue,
          reason: '摘要卡說驗收人是「$verifier」，後端 verified_by = ${row['verified_by']}');
      expect((await readTicket(c.world, row))['verifiedBy'], verifier, reason: 'readRepairTicket.verifiedBy 不符');
    } else if (text.startsWith(_reworkReporterPrefix) && text.endsWith(' 處理中')) {
      requireReworking();
      final assignee = text.substring(_reworkReporterPrefix.length, text.length - ' 處理中'.length).trim();
      expect(sameId(row['assignee_id'], c.world.staff(assignee)['id']), isTrue,
          reason: '摘要卡說重修的是「$assignee」，後端 tasks.assignee_id = ${row['assignee_id']}');
    } else if (text.startsWith(_reworkPrefix) && text.endsWith(' 判定不通過')) {
      requireReworking();
      final judge = text.substring(_reworkPrefix.length, text.length - ' 判定不通過'.length).trim();
      expect(sameId(row['last_verify_failed_by'], c.world.staff(judge)['id']), isTrue,
          reason: '狀態列說判不通過的是「$judge」，後端 last_verify_failed_by = ${row['last_verify_failed_by']}');
      expect((await readTicket(c.world, row))['lastVerifyFailedBy'], judge, reason: 'readRepairTicket.lastVerifyFailedBy 不符');
    } else {
      final expected = _stateBySummary[text] ??
          (throw ArgumentError('認不得的狀態摘要卡文案「$text」（合法值：${_stateBySummary.keys.toList()}，另加 '
              '已結案 · 不需處理、已結案 · {驗收人}驗收、退回重修中 · {處理人} 處理中、退回重修 · {判定人} 判定不通過）'));
      requireState(expected);
    }
  });

  r.def('工務單詳情沒有撤回按鈕', (c) async {
    await waitTicketDetailLoaded(c.t);
    expect(exists('ticket.withdraw-button'), isFalse, reason: '已被工務認領的單不該出現撤回按鈕');
    expect(buttonTextsWhere((text) => text.contains('撤回')), isEmpty, reason: '工務單詳情不該有任何撤回的按鈕');
    final row = await currentTicketRow(c.world);
    expect(row['state'], isNot('pool'), reason: '這張單在後端還是待認領，撤回按鈕本來就該在；這一句驗的是已被認領之後');
  });

  r.def('工務單詳情顯示急件降級原因 {string}', (c) async {
    final reason = c.arg(0);
    await waitTicketDetailLoaded(c.t);
    await waitForText(c.t, reason);
    if (exists('ticket.timeline')) {
      expect(semanticsOf(c.t, 'ticket.timeline').label, contains(reason), reason: '進度時間軸應寫出降級原因');
    }
    final row = await singleTicketRow('rt.urgent_downgrade_reason = ?', '降級原因為「$reason」的工務單', [reason]);
    expect(row['is_urgent'] == true || row['urgent'] == true, isFalse,
        reason: '已降級的工務單在後端仍是急件（is_urgent=${row['is_urgent']}、tasks.urgent=${row['urgent']}）');
    final shown = openTicketNo(c.world);
    if (shown != null) expect(row['ticket_no'], shown, reason: '有這個降級原因的不是畫面上這張單');
  });

  r.def('工務單詳情顯示最近一次不通過的原因 {string} 與判定人 {string}', (c) async {
    final reason = c.arg(0);
    final managerName = c.arg(1);
    await waitTicketDetailLoaded(c.t);
    const cardId = 'ticket.last-verify-failure';
    await waitFor(c.t, cardId);
    expect(semanticsOf(c.t, cardId).label, allOf(contains(reason), contains(managerName)),
        reason: '不通過提示卡應寫出原因「$reason」與判定人「$managerName」');
    expect(idsMatching(c.t, RegExp(r'^ticket\.last-verify-failure$')), hasLength(1), reason: '只顯示最近一次，不列歷次');

    final row = await currentTicketRow(c.world);
    expect(row['last_verify_failed_reason'], reason, reason: '後端 last_verify_failed_reason 不符');
    expect(sameId(row['last_verify_failed_by'], c.world.staff(managerName)['id']), isTrue,
        reason: '畫面的判定人「$managerName」與後端 last_verify_failed_by（${row['last_verify_failed_by']}）不一致');
    final ticket = await readTicket(c.world, row);
    expect(ticket['lastVerifyFailedReason'], reason, reason: 'readRepairTicket.lastVerifyFailedReason 不符');
    expect(ticket['lastVerifyFailedBy'], managerName, reason: 'readRepairTicket.lastVerifyFailedBy 不符');
  });

  r.def('工務單詳情沒有任何主管審核的狀態或動作', (c) async {
    await waitTicketDetailLoaded(c.t);
    final offenders = <String>[
      ..._legacyReviewIds.where(exists),
      for (final text in const ['等主管審核', '主管未核准', '補資料再送出'])
        if (textVisible(c.t, text)) '「$text」字樣',
      for (final label in buttonTextsWhere((text) => const ['核准', '退回'].contains(text.trim()))) '「$label」按鈕',
    ];
    expect(offenders, isEmpty, reason: '工務單詳情不該有任何主管審核的狀態或動作');

    final row = await currentTicketRow(c.world);
    final apiState = (await readTicket(c.world, row))['state'];
    for (final state in [row['state'], apiState]) {
      expect(_contractTicketStates, contains(state), reason: '工務單狀態「$state」不在契約現行值集裡');
    }
  });

  r.def('工務單詳情沒有通過或不通過的動作', (c) async {
    await waitTicketDetailLoaded(c.t);
    final offenders = <String>[
      ...[managerPassButton, managerFailButton].where(exists),
      for (final label in buttonTextsWhere((text) => text.contains('通過'))) '「$label」按鈕',
    ];
    expect(offenders, isEmpty, reason: '員工的工務單詳情不該有通過或不通過的動作');

    final viewer = c.world.requireLoggedIn();
    final row = await currentTicketRow(c.world);
    final status = await backend('verifyRepairTicketStatus', [row['task_id'], viewer, 'passed', null]);
    expect(status, 403, reason: '以「${viewer['name']}」身分呼叫 verifyRepairTicket 應回 403');
  });

  r.def('工務單詳情沒有「放回待認領」按鈕', (c) async {
    await waitTicketDetailLoaded(c.t);
    expect(exists('ticket.release-to-pool-button'), isFalse, reason: '客房工務單的詳情不應出現「放回待認領」按鈕');
    expect(buttonTextsWhere((text) => text.contains('放回待認領')), isEmpty, reason: '工務單詳情不該有任何放回待認領的按鈕');
    final ticket = await readTicket(c.world, await currentTicketRow(c.world));
    expect(ticket['isPublicArea'], isNot(true), reason: '這一句驗的是客房的工務單；公共區域的單本來就可以放回待認領');
  });

  // 先在詳情確認狀態，再切到工務待認領確認列表上看得到這張單。
  // 副作用：這一句會離開工務單詳情、切到工務待認領分頁，之後的步驟畫面停在待認領。
  r.def('{string} 回到工務待認領，不再指派給任何人', (c) async {
    final ticketNo = c.arg(0);
    final viewer = c.world.requireLoggedIn();
    await eventuallyAsync(c.t, () async => (await ticketRowByNo(ticketNo))['state'], 'pool', reason: '「$ticketNo」在後端應為待認領');
    expect((await ticketRowByNo(ticketNo))['assignee_id'], isNull, reason: '「$ticketNo」不應指派給任何人');

    await waitFor(c.t, 'ticket.screen');
    await eventually(c.t, () => labelNow(c.t, _summaryCard) ?? '', contains('等工務接單'), reason: '工務單詳情的狀態摘要卡應顯示「等工務接單」');

    await engineeringPoolItem(c.world, ticketNo);
    await ensureOnEngineeringPool(c, viewer);
    await waitFor(c.t, _poolCardId(ticketNo));
  });

  r.def('工務單詳情顯示已完修，結果為 {string}', (c) async {
    final result = c.arg(0);
    final resolution = lookup(resolutionKeyByLabel, result, '處理結果');
    if (resolution == 'no_action_needed') {
      throw ArgumentError('不需處理會直接結案，不會顯示已完修；請改用「工務單詳情顯示狀態摘要卡 "已結案 · 不需處理"」');
    }
    await waitTicketDetailLoaded(c.t);
    await eventually(c.t, () => labelNow(c.t, _summaryCard) ?? '', contains('已完修'),
        timeout: submitTimeout, reason: '狀態摘要卡應顯示「已完修」');
    await eventually(c.t, () => labelNow(c.t, _resolutionLabel) ?? '', contains(result), reason: '處理結果（$_resolutionLabel）應顯示「$result」');

    final done = await singleTicketRow("t.state = 'done'", '已完修的工務單');
    expect(done['resolution_type'], resolution, reason: '後端該單的完修結果應為 $resolution（$result）');
    final ticket = await readTicket(c.world, done);
    expect(ticket['state'], 'done', reason: 'readRepairTicket.state 應為已完修');
    expect(ticket['resolutionType'], resolution, reason: 'readRepairTicket.resolutionType 不符');
    final shown = labelNow(c.t, _resolutionLabel) ?? '';
    switch (resolution) {
      case 'temporary':
        // 畫面上有追蹤單的提示；後端確實建了一張指回原單的追蹤單。
        expect(shown, contains('追蹤'), reason: '暫時處理應提示會再追蹤');
        final followUps = await ticketRows('rt.origin_ticket_task_id = ?::uuid', [done['task_id']]);
        expect(followUps, isNotEmpty, reason: '暫時處理應自動建立指回原單的追蹤單，後端查不到');
      case 'cannot_fix':
        // 畫面上說明房間停用；後端該房的房況已轉為停用。
        expect(shown, contains('停用'), reason: '無法修復應說明房間已停用');
        final rooms = await queryRows(
          'SELECT hk_state FROM rooms WHERE tenant_id = ? AND id = ?::uuid',
          [await tenantId(), done['room_id']],
        );
        expect([for (final room in rooms) room['hk_state']], ['out_of_order'], reason: '無法修復後該房 rooms.hk_state 應為 out_of_order');
    }
  });

  r.def('工務單詳情的步驟條依序為 {string}，目前在 {string}', (c) async {
    final steps = splitList(c.arg(0));
    final current = c.arg(1);
    final currentIndex = steps.indexOf(current);
    if (currentIndex < 0) throw ArgumentError('目前步驟「$current」不在步驟清單 $steps 裡');
    await waitTicketDetailLoaded(c.t);

    expect(idsMatching(c.t, RegExp(r'^ticket\.stepper\.\d+$')), hasLength(steps.length), reason: '步驟條應剛好 ${steps.length} 步');
    for (var i = 0; i < steps.length; i++) {
      final id = 'ticket.stepper.${i + 1}';
      await waitFor(c.t, id);
      expect(semanticsOf(c.t, id).label, contains(steps[i]), reason: '步驟條第 ${i + 1} 步應為「${steps[i]}」');
    }
    await waitFor(c.t, 'ticket.stepper.${currentIndex + 1}--current');
    for (var i = 0; i < steps.length; i++) {
      final done = exists(_stepperDoneId(i + 1));
      if (i < currentIndex) {
        expect(done, isTrue, reason: '步驟條第 ${i + 1} 步「${steps[i]}」在目前步驟之前，應為已完成');
      } else {
        expect(done, isFalse, reason: '步驟條第 ${i + 1} 步「${steps[i]}」還沒到，不該標成已完成');
      }
      if (i != currentIndex) {
        expect(exists('ticket.stepper.${i + 1}--current'), isFalse, reason: '步驟條只該有一步是目前步驟');
      }
    }

    final state = (await currentTicketRow(c.world))['state'];
    final consistent = switch (current) {
      '待開始' => state == 'pool' || state == 'accepted',
      '維修中' => state == 'doing',
      '驗收' => state == 'done',
      _ => throw ArgumentError('認不得的目前步驟「$current」（只支援 待開始｜維修中｜驗收；已結案改用「第四步」那一句）'),
    };
    expect(consistent, isTrue, reason: '目前步驟「$current」與後端不一致：tasks.state = $state');
  });

  r.def('工務單詳情的步驟條第四步「驗收」為 {string}', (c) async {
    final expectedDone = switch (c.arg(0)) {
      '已完成' => true,
      '尚未完成' => false,
      _ => throw ArgumentError('認不得的完成狀態「${c.arg(0)}」（只支援 已完成｜尚未完成）'),
    };
    await waitTicketDetailLoaded(c.t);
    await waitFor(c.t, 'ticket.stepper.4');
    expect(semanticsOf(c.t, 'ticket.stepper.4').label, contains('驗收'), reason: '步驟條第四步應為「驗收」');
    await eventually(c.t, () => exists(_stepperDoneId(4)), expectedDone, reason: '步驟條第四步「驗收」應為「${c.arg(0)}」');

    final state = (await currentTicketRow(c.world))['state'];
    expect(state == 'closed', expectedDone, reason: '第四步「驗收」為「${c.arg(0)}」，但後端 tasks.state = $state（已完成只在已結案時成立）');
  });

  r.def('工務單詳情顯示報修內容：', (c) async {
    await waitTicketDetailLoaded(c.t);
    final viewer = c.world.requireLoggedIn();
    final ticket = await readTicket(c.world, await currentTicketRow(c.world));
    for (final line in c.table) {
      final item = requireCell(line, '項目');
      final value = requireCell(line, '值');
      switch (item) {
        case '照片張數':
          final expected = int.parse(value);
          await eventually(c.t, () => _photoCellCount(c.t, _reportPhotoPrefix), expected, reason: '報修照片縮圖張數不符');
          expect(ticket['photoCount'], expected, reason: 'readRepairTicket.photoCount 不符');
        case '類別':
          await waitForText(c.t, value);
          final labels = (await backend('repairCategoryLabels', [viewer]) as Map).cast<String, dynamic>();
          final code = labels.entries.where((entry) => entry.value == value).map((entry) => entry.key).firstOrNull ??
              (throw ArgumentError('認不得的類別「$value」（後端 GET /repair-categories 的類別：${labels.values.toList()}）'));
          expect(ticket['category'], code, reason: 'readRepairTicket.category 應為 $code（$value）');
        case '說明':
          await waitForText(c.t, value);
          expect(ticket['description'], value, reason: 'readRepairTicket.description 不符');
        case '報修人':
          await waitForText(c.t, value);
          expect(ticket['reporterName'], value, reason: 'readRepairTicket.reporterName 不符');
        default:
          throw ArgumentError('認不得的項目「$item」（只支援 照片張數｜類別｜說明｜報修人）');
      }
    }
  });

  r.def('工務單詳情的 {string} 照片 {int} 張都顯示出圖片', (c) async {
    final kind = c.arg(0);
    final expected = int.parse(c.arg(1));
    final (prefix, apiField) = switch (kind) {
      '報修' => (_reportPhotoPrefix, 'photos'),
      '完修' => (_completionPhotoCellPrefix, 'completionPhotos'),
      _ => throw ArgumentError('認不得的照片種類「$kind」（只支援 報修｜完修）'),
    };
    await waitTicketDetailLoaded(c.t);
    await eventually(c.t, () => _photoCellCount(c.t, prefix), expected, reason: '$kind照片格子數不符');
    final ticket = await readTicket(c.world, await currentTicketRow(c.world));
    expect((ticket[apiField] as List? ?? const []).length, expected, reason: 'readRepairTicket.$apiField 的張數不符');
    for (var i = 1; i <= expected; i++) {
      final id = '$prefix$i';
      await eventually(c.t, () => _photoLoadState(c.t, id), isNot('loading'),
          timeout: uploadTimeout, reason: '$kind照片第 $i 格（$id）一直停在載入中');
      expect(_photoLoadState(c.t, id), 'loaded', reason: '$kind照片第 $i 格（$id）應畫出圖片（value=loaded）');
      expect(find.descendant(of: byId(id), matching: find.text('照片無法顯示')).evaluate(), isEmpty,
          reason: '$kind照片第 $i 格不該顯示「照片無法顯示」');
    }
  });

  r.def('工務單詳情顯示完修照片 {int} 張與處理說明 {string}', (c) async {
    final expected = int.parse(c.arg(0));
    final note = c.arg(1);
    await waitTicketDetailLoaded(c.t);
    await eventually(c.t, () => labelNow(c.t, _resolutionLabel) ?? '', contains('說明：$note'), reason: '完修回報的處理說明不符');
    await eventually(c.t, () => _photoCellCount(c.t, _completionPhotoCellPrefix), expected, reason: '完修照片縮圖張數不符');

    final row = await currentTicketRow(c.world);
    final ticket = await readTicket(c.world, row);
    expect(ticket['resolutionNote'], note, reason: 'readRepairTicket.resolutionNote 不符');
    expect((ticket['completionPhotos'] as List? ?? const []).length, expected, reason: 'readRepairTicket.completionPhotos 的張數不符');
    expect(row['resolution_note'], note, reason: '後端 repair_tickets.resolution_note 不符');
    final photos = await queryRows(
      "SELECT id FROM repair_photos WHERE tenant_id = ? AND ticket_task_id = ?::uuid AND purpose = 'completion'",
      [await tenantId(), row['task_id']],
    );
    expect(photos, hasLength(expected), reason: '後端 repair_photos（purpose=completion）的張數不符');
  });

  r.def('App 停在新建工務單的詳情', (c) async {
    await waitOnScreen(c.t, 'ticket.screen', timeout: submitTimeout);
    await waitTicketDetailLoaded(c.t);
    final viewer = c.world.requireLoggedIn();
    final input = c.world.bag[createdTicketKey] as CreatedTicketInput? ??
        (throw StateError('本劇本還沒有開過工單——是否漏了「在工務首頁點「開工單」…」那一句？'));

    final row = await singleTicketRow('1 = 1', '剛建立的工務單');
    expect(row['ticket_no'], isNotNull, reason: '後端的新工務單沒有配發單號');
    expect(row['category'], input.category, reason: '後端新工務單的類別與送出的內容不符');
    if (input.toPool) {
      expect(row['state'], 'pool', reason: '選了放進待認領，新工務單應在工務待認領');
      expect(row['assignee_id'], isNull, reason: '選了放進待認領，新工務單不該有處理人');
    } else {
      expect(sameId(row['assignee_id'], viewer['id']), isTrue, reason: '選了我自己處理，新工務單的處理人應是開單的人');
    }

    final publicArea = input.location == publicAreaRoomNo;
    final ticket = await readTicket(c.world, row);
    expect(ticket['isPublicArea'] == true, publicArea, reason: 'readRepairTicket.isPublicArea 與送出的地點不符');
    if (!publicArea) expect(ticket['roomNo'], input.location, reason: 'readRepairTicket.roomNo 與送出的房號不符');
    expect((ticket['photos'] as List? ?? const []).length, input.photoCount, reason: '新工務單的報修照片張數與送出的不符');

    // 畫面上開著的就是這一張。
    final where = publicArea ? (ticket['roomNo'] as String? ?? publicAreaRoomNo) : input.location;
    await eventually(c.t, () => labelNow(c.t, 'ticket.hero.where') ?? '', contains(where), reason: '工務單詳情的地點不符');
    await eventually(c.t, () => _photoCellCount(c.t, _reportPhotoPrefix), input.photoCount, reason: '工務單詳情的報修照片張數不符');
  });
}

const _reportPhotoPrefix = 'ticket.photo.';
const _completionPhotoCellPrefix = 'ticket.completion-photo.';

String _stepperDoneId(int step) => 'ticket.stepper.$step--done';

/// 工務單詳情某個區塊的照片格數（id 是 `<prefix><序號>`，不含「補照片」按鈕）。
int _photoCellCount(WidgetTester t, String prefix) =>
    idsMatching(t, RegExp('^${RegExp.escape(prefix)}\\d+\$')).length;

/// 照片格子的載入狀態（accessibility value：loaded、loading、failed）；讀不到回 null。
/// 先讀這一格 semantics 節點的 value；value 掛在子節點上時，讀照片元件自己宣告的值。
String? _photoLoadState(WidgetTester t, String id) {
  if (!exists(id)) return null;
  final value = semanticsOf(t, id).value;
  if (value.isNotEmpty) return value;
  final declared = find.descendant(
    of: byId(id),
    matching: find.byWidgetPredicate((w) => w is Semantics && (w.properties.value?.isNotEmpty ?? false)),
  );
  final found = declared.evaluate();
  return found.isEmpty ? null : (found.first.widget as Semantics).properties.value;
}

// ───────────────────────── 主管驗收 ─────────────────────────

void _registerVerificationThen(StepRegistry r) {
  r.def('工務單詳情的主管動作為 {string}', (c) async {
    final actions = c.arg(0);
    final expected = switch (actions) {
      '通過、不通過' => {managerPassButton, managerFailButton},
      '無' => <String>{},
      _ => throw ArgumentError('認不得的主管動作「$actions」（只支援 通過、不通過｜無）'),
    };
    await waitTicketDetailLoaded(c.t);
    for (final id in expected) {
      await waitOnScreen(c.t, id);
      expect(await isEnabled(c.t, id), isTrue, reason: '主管動作 $id 在畫面上，但不可按');
    }
    final present = {managerPassButton, managerFailButton}.where(exists).toSet();
    expect(present, expected, reason: '主管動作應剛好是「$actions」');
    if (expected.isEmpty) {
      expect(buttonTextsWhere((text) => text.contains('通過')), isEmpty, reason: '底部不該有任何主管動作');
    }

    final row = await currentTicketRow(c.world);
    final state = (await readTicket(c.world, row))['state'] ?? row['state'];
    expect(row['state'], state, reason: 'readRepairTicket.state 與資料庫不一致');
    expect(state == 'done' ? '通過、不通過' : '無', actions, reason: '後端 state=$state 對照出的主管動作與劇本不符');
  });

  r.def('不通過面板的送出鈕為 {string}', (c) async {
    final expected = enabledFromChinese(c.arg(0));
    await waitFor(c.t, managerFailSubmitButton);
    await eventuallyAsync(c.t, () => isEnabled(c.t, managerFailSubmitButton), expected, reason: '不通過面板的送出鈕應為「${c.arg(0)}」');
    if (!expected) {
      await tapDisabled(c.t, managerFailSubmitButton);
      await waitFor(c.t, managerFailSubmitButton);
      await _expectNoVerificationFailure(c);
    }
  });

  r.def('後端沒有收到這次驗收不通過', (c) async {
    await _expectNoVerificationFailure(c);
  });

  r.def('驗收結果卡說明 {string} 退回重修，回到 {string} 名下', (c) async {
    final ticketNo = c.arg(0);
    final assigneeName = c.arg(1);
    final assignee = c.world.staff(assigneeName);
    await waitFor(c.t, managerResultCard, timeout: submitTimeout);
    await eventuallyAsync(c.t, () async => (await ticketRowByNo(ticketNo))['state'], 'accepted',
        reason: '退回原處理人名下後「$ticketNo」在後端應為待開始');
    final row = await ticketRowByNo(ticketNo);
    final reason = _requireLastVerifyFailure(ticketNo, row);
    _expectResultCardMentions(c.t, [ticketNo, '退回重修', '回到$assigneeName名下', '會收到推播', reason]);

    expect(sameId(row['assignee_id'], assignee['id']), isTrue, reason: '「$ticketNo」的負責人應仍是「$assigneeName」');
    await _expectLastFailureDestination(ticketNo, row, 'assignee', assignee);
  });

  r.def('驗收結果卡說明 {string} 退回重修，{string} 已下班，回到工務待認領', (c) async {
    final ticketNo = c.arg(0);
    final assigneeName = c.arg(1);
    final assignee = c.world.staff(assigneeName);
    await waitFor(c.t, managerResultCard, timeout: submitTimeout);
    await eventuallyAsync(c.t, () async => (await ticketRowByNo(ticketNo))['state'], 'pool',
        reason: '退回工務待認領後「$ticketNo」在後端應為待認領');
    final row = await ticketRowByNo(ticketNo);
    _requireLastVerifyFailure(ticketNo, row);
    _expectResultCardMentions(c.t, [ticketNo, '退回重修', '$assigneeName已下班', '回到了工務待認領']);

    expect(row['assignee_id'], isNull, reason: '「$ticketNo」回到工務待認領不該有負責人');
    await _expectLastFailureDestination(ticketNo, row, 'pool', assignee);
  });

  r.def('{string} 已由 {string} 驗收，驗收時間為現在', (c) async {
    final ticketNo = c.arg(0);
    final managerName = c.arg(1);
    final manager = c.world.staff(managerName);
    await eventuallyAsync(c.t, () async => (await ticketRowByNo(ticketNo))['state'], 'closed',
        timeout: submitTimeout, reason: '驗收通過後「$ticketNo」在後端應為已結案');
    final row = await ticketRowByNo(ticketNo);
    expect(sameId(row['verified_by'], manager['id']), isTrue,
        reason: '「$ticketNo」的 verified_by 應為「$managerName」（${manager['id']}），實際 ${row['verified_by']}');
    expect(row['verified_at'], isNotNull, reason: '「$ticketNo」的 verified_at 應為現在，實際是空的');
    final verifiedAt = momentOf(row['verified_at']);
    // 「現在」是手機與後端共用的那個時鐘；容許送出到查核之間的時間差。
    final now = AppHooks.deviceNow();
    expect(verifiedAt.difference(now).abs(), lessThanOrEqualTo(_nowTolerance),
        reason: '「$ticketNo」的 verified_at 應為現在（$now ± ${_nowTolerance.inSeconds} 秒），實際 ${verifiedAt.toLocal()}');

    final ticket = await readTicket(c.world, row);
    expect(ticket['state'], 'closed', reason: 'readRepairTicket.state 應為已結案');
    expect(ticket['verifiedBy'], managerName, reason: 'readRepairTicket.verifiedBy 不符');
    final apiVerifiedAt = ticket['verifiedAt'];
    expect(apiVerifiedAt, isNotNull, reason: 'readRepairTicket.verifiedAt 是空的');
    expect(momentOf(apiVerifiedAt).millisecondsSinceEpoch, verifiedAt.millisecondsSinceEpoch,
        reason: 'readRepairTicket.verifiedAt（$apiVerifiedAt）與 repair_tickets.verified_at（${row['verified_at']}）不一致');
  });
}

const _nowTolerance = Duration(seconds: 60);

/// 後端沒有收到這次驗收不通過：單仍是已完修，完修之後沒有新的不通過紀錄、事件、推播與通知。
Future<void> _expectNoVerificationFailure(StepContext c) async {
  // 讓可能還在路上的請求跑完再下結論。
  await c.t.pump(const Duration(milliseconds: 500));
  final row = await currentTicketRow(c.world);
  expect(row['state'], 'done', reason: '後端該工務單應仍是已完修');
  expect(row['task_done_at'], isNotNull, reason: '後端該工務單是已完修，但 tasks.done_at 被清空了——不通過會清空完修時間');

  final tenant = await tenantId();
  final taskId = row['task_id'];
  // 完修時間當分界，比對都留在資料庫裡做，不把時間來回轉換。
  const sinceDone = '(SELECT done_at FROM tasks WHERE tenant_id = ? AND id = ?::uuid)';
  final failedAfterDone = await queryRows(
    'SELECT rt.last_verify_failed_reason FROM repair_tickets rt '
    'WHERE rt.tenant_id = ? AND rt.task_id = ?::uuid AND rt.last_verify_failed_at >= $sinceDone',
    [tenant, taskId, tenant, taskId],
  );
  expect(failedAfterDone, isEmpty, reason: '完修之後不該有驗收不通過（last_verify_failed_* 被改了）');
  final events = await queryRows(
    "SELECT id FROM task_events WHERE tenant_id = ? AND task_id = ?::uuid AND type = 'repair_verification_failed' "
    'AND created_at >= $sinceDone',
    [tenant, taskId, tenant, taskId],
  );
  expect(events, isEmpty, reason: '完修之後不該有這張單的驗收不通過事件（task_events.type=repair_verification_failed）');
  final pushes = await queryRows(
    "SELECT id FROM outbox WHERE tenant_id = ? AND kind = 'push' AND aggregate_key = ? "
    "AND payload::text LIKE '%repair_verification_failed%' AND created_at >= $sinceDone",
    [tenant, 'task:$taskId', tenant, taskId],
  );
  expect(pushes, isEmpty, reason: '後端不該對原處理人送出驗收不通過的推播');
  if (row['assignee_id'] != null) {
    final notifications = await queryRows(
      "SELECT id FROM notifications WHERE tenant_id = ? AND recipient_staff_id = ?::uuid "
      "AND event = 'repair_verification_failed' AND created_at >= $sinceDone",
      [tenant, row['assignee_id'], tenant, taskId],
    );
    expect(notifications, isEmpty, reason: '原處理人不該收到驗收不通過的通知');
  }
}

/// 剛被判不通過的單，後端要記著最近一次不通過的原因與時間；回傳原因。
String _requireLastVerifyFailure(String ticketNo, Json row) {
  if (row['last_verify_failed_reason'] == null || row['last_verify_failed_at'] == null) {
    fail('「$ticketNo」剛被判不通過，後端 last_verify_failed_reason／_at 卻是空的');
  }
  return row['last_verify_failed_reason'] as String;
}

/// 驗收結果卡（label 與卡上的文字）提到每一段 [fragments]。
void _expectResultCardMentions(WidgetTester t, List<String> fragments) {
  final label = semanticsOf(t, managerResultCard).label;
  final shown = '$label\n${textsUnder(managerResultCard).join('\n')}';
  final missing = fragments.where((fragment) => !shown.contains(fragment)).toList();
  expect(missing, isEmpty, reason: '驗收結果卡應說明 $fragments，找不到 $missing；結果卡是「$label」');
}

/// 最近一筆驗收不通過事件記的去處（assignee 或 pool）與原處理人。
Future<void> _expectLastFailureDestination(String ticketNo, Json row, String destination, Staff assignee) async {
  final events = await queryRows(
    "SELECT payload ->> 'destination' AS destination, payload ->> 'assigneeId' AS assignee_id FROM task_events "
    "WHERE tenant_id = ? AND task_id = ?::uuid AND type = 'repair_verification_failed' "
    'ORDER BY created_at DESC LIMIT 1',
    [await tenantId(), row['task_id']],
  );
  if (events.isEmpty) fail('「$ticketNo」查不到驗收不通過事件（task_events.type=repair_verification_failed）');
  expect(events.single['destination'], destination, reason: '「$ticketNo」驗收不通過的去處不符');
  expect(sameId(events.single['assignee_id'], assignee['id']), isTrue,
      reason: '「$ticketNo」驗收不通過事件的原處理人應為 ${assignee['id']}，實際 ${events.single['assignee_id']}');
}
