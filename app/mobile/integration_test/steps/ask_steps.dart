// 「查一下」模組的步驟。每一句對應 specs/truth/features/ios-app/查一下/dsl.md 的一列，
// 語意以那一列的「App 實作語意」為準。
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tms_staff_app/core/widgets/tms_pill_button.dart';

import '../support/backend.dart';
import '../support/finders.dart';
import '../support/step_registry.dart';
import '../support/world.dart';

void registerAskSteps(StepRegistry r) {
  _registerGiven(r);
  _registerWhen(r);
  _registerThen(r);
}

const _sheetId = 'ask.sheet';
const _answerTextId = 'ask.answer.text';
const _notFoundId = 'ask.not-found-message';
const _askManagerButtonId = 'ask.ask-manager-button';

/// 房間記錄的業務描述：「{月}/{日} {標題}「{原文}」」。
final _recordPattern = RegExp(r'^(\d{1,2})/(\d{1,2})\s+(.+?)「(.+)」$');

final _suggestionQuestionId = RegExp(r'^ask\.suggestion\.(\d+)\.question$');
final _sourceCardTypeId = RegExp(r'^ask\.answer\.source-card\.(\d+)\.type$');

/// 出處卡「類型」在畫面上的字對應後端 cited_refs 的 kind（同 App 的出處卡）。
const _sourceKindByLabel = {'房間記錄': 'room_memory', 'SOP': 'sop'};

// ───────────────────────── Given ─────────────────────────

void _registerGiven(StepRegistry r) {
  r.def(r'^後端 "([^"]+)" 的房間記錄有 (.+)$', (c) async {
    final record = c.arg(1).trim();
    final m = _recordPattern.firstMatch(record);
    if (m == null) {
      throw ArgumentError('房間記錄的敘述解不開（預期「{月}/{日} {標題}「{原文}」」）：$record');
    }
    final title = m.group(3)!.trim();
    // 劇本只寫月日，年份用今年（同 Appium 線）；當天零點、帶本地時區。
    final occurredAt = DateTime(DateTime.now().year, int.parse(m.group(1)!), int.parse(m.group(2)!));
    await backend('insertRoomMemory', [c.arg(0), _memoryKind(title), title, m.group(4)!, isoWithOffset(occurredAt)]);
  });

  // 以這位員工的身分呼叫後端 API 把該 SOP 項標為跳過（BackendChannel.skipSopItem）。
  r.def('{string} 在 {string} 剛跳過 SOP 項 {string}', (c) async {
    final task = await c.world.taskRowByRoomNo(c.arg(1));
    await backend('skipSopItem', ['${task['id']}', c.world.staff(c.arg(0)), c.arg(2)]);
  });

  r.def('{string} 已在 {string} 的任務頁打開查一下', (c) async {
    await _openAskPanel(c, c.world.staff(c.arg(0)), c.arg(1));
  });
}

/// 房間記錄的標題對應 room_memory.kind。目前只有「工務單 …」＝修繕。
String _memoryKind(String title) {
  if (title.startsWith('工務單')) return 'repair';
  throw ArgumentError('找不到標題「$title」在房間記錄種類對照表中的權威值（目前只有「工務單 …」＝修繕）');
}

// ───────────────────────── When ─────────────────────────

void _registerWhen(StepRegistry r) {
  r.def('{string} 在 {string} 的任務頁打開查一下', (c) async {
    await _openAskPanel(c, c.world.staff(c.arg(0)), c.arg(1));
  });

  r.def('{string} 點選推薦問題 {string}', (c) async {
    final question = c.arg(1);
    await waitFor(c.t, 'ask.suggestion.0');
    final suggestions = _suggestions(c.t);
    final hit = suggestions.where((s) => s.question == question).toList();
    if (hit.isEmpty) {
      fail('查一下面板沒有推薦問題「$question」（實際＝${_describe(suggestions)}）');
    }
    await c.world.markBeforeAction('點選推薦問題「$question」');
    await scrollToAndTapId(c.t, 'ask.suggestion.${hit.first.index}');
    // 等回答載入完成：不是出現回答區，就是出現查不到訊息。
    await eventually(
      c.t,
      () => exists(_answerTextId) || exists(_notFoundId),
      isTrue,
      reason: '查一下沒有給出結果（既沒有回答區 $_answerTextId，也沒有查不到訊息 $_notFoundId）',
    );
  });
}

/// 進入任務頁，點查一下，等推薦問題載入完成。面板已經開著就不重開（同 Appium 線）。
Future<void> _openAskPanel(StepContext c, Staff who, String roomNo) async {
  if (exists(_sheetId)) return;
  await c.world.ensureOnTaskDetail(c.t, who, roomNo);
  await tapId(c.t, 'task.ask-button');
  await waitOnScreen(c.t, _sheetId);
  // 推薦問題是一次整批畫出來的，第一則出現就代表載入完成。
  await waitFor(c.t, 'ask.suggestion.0');
}

// ───────────────────────── Then ─────────────────────────

void _registerThen(StepRegistry r) {
  r.def('查一下畫面的推薦問題依序為：', (c) async {
    final expected = [
      for (final row in c.table) (requireCell(row, '問題'), requireCell(row, '範圍')),
    ];
    if (expected.isNotEmpty) await waitFor(c.t, 'ask.suggestion.0');
    final actual = _suggestions(c.t);
    if (actual.length != expected.length) {
      fail('推薦問題預期 ${expected.length} 則，實際 ${actual.length} 則：${_describe(actual)}');
    }
    for (var i = 0; i < expected.length; i++) {
      final (question, scope) = expected[i];
      if (question != actual[i].question || scope != actual[i].scope) {
        fail('第 ${i + 1} 則推薦問題預期「$question／$scope」，實際為「${actual[i].question}／${actual[i].scope}」');
      }
    }
  });

  r.def('查一下畫面顯示回答 {string}', (c) async {
    final answer = c.arg(0);
    await waitFor(c.t, _answerTextId);
    await eventually(c.t, () => _textOf(c.t, _answerTextId), answer, reason: '查一下的回答與預期不符');
    // 與後端回應一致：這次提問留下的稽核紀錄裡的回答就是後端回給 App 的那一句。
    await eventuallyAsync(
      c.t,
      () async => (await _latestAuditLog())?['answer'],
      answer,
      reason: '後端稽核紀錄裡的回答與畫面上的「$answer」不一致（沒有紀錄代表這次提問沒有送到後端）',
    );
  });

  r.def('回答下方的出處卡如下：', (c) async {
    final expected = c.table;
    if (expected.isNotEmpty) await waitFor(c.t, 'ask.answer.source-card.0');
    final actual = _sourceCards(c.t);
    if (actual.length != expected.length) {
      fail('出處卡預期 ${expected.length} 張，實際 ${actual.length} 張：$actual');
    }
    for (var i = 0; i < expected.length; i++) {
      for (final column in const ['類型', '標題', '內容', '日期']) {
        final want = requireCell(expected[i], column);
        final got = actual[i][column];
        if (want != got) {
          fail('第 ${i + 1} 張出處卡的「$column」預期為「$want」，實際為「$got」');
        }
      }
    }
    // 畫面上的出處卡要跟後端這次回答記下的引用來源一致（張數、類型、標題、日期）。
    final audit = await _latestAuditLog();
    if (audit == null) fail('後端沒有任何查一下的稽核紀錄——這次提問有真的送到後端嗎？');
    final refs = (jsonDecode('${audit['cited_refs'] ?? '[]'}') as List).cast<Map<String, dynamic>>();
    final cited = [
      for (final ref in refs) '${ref['kind']}｜${ref['title']}｜${_monthDay('${ref['updated_on']}')}',
    ];
    final shown = [
      for (final card in actual)
        '${_sourceKindByLabel[card['類型']] ?? card['類型']}｜${card['標題']}｜${card['日期']}',
    ];
    expect(shown, cited, reason: '畫面上的出處卡與後端稽核紀錄的引用來源（cited_refs）不一致');
  });

  r.def('查一下畫面顯示 {string}，沒有任何回答內容', (c) async {
    final message = c.arg(0);
    await waitFor(c.t, _notFoundId);
    final shown = _textOf(c.t, _notFoundId);
    if (!shown.contains(message)) {
      fail('查不到訊息預期含有「$message」，實際為「$shown」');
    }
    if (exists(_answerTextId)) {
      fail('查不到時畫面不該有回答區，實際出現了「${_textOf(c.t, _answerTextId)}」');
    }
    final cards = _sourceCards(c.t);
    if (cards.isNotEmpty) {
      fail('查不到時畫面不該有出處卡，實際出現了 ${cards.length} 張：$cards');
    }
    // 後端也是查不到：這次提問的稽核紀錄沒有回答、沒有引用來源。
    final audit = await _latestAuditLog();
    if (audit == null) fail('後端沒有任何查一下的稽核紀錄——這次提問有真的送到後端嗎？');
    expect(audit['answer'], isNull, reason: '畫面顯示查不到，後端稽核紀錄卻有回答');
    expect(audit['cited_kind'], 'none', reason: '畫面顯示查不到，後端稽核紀錄卻記了引用來源種類');
    expect(jsonDecode('${audit['cited_refs'] ?? '[]'}'), isEmpty, reason: '畫面顯示查不到，後端稽核紀錄卻有引用來源');
  });

  r.def('查一下畫面提供問主管按鈕', (c) async {
    await waitFor(c.t, _askManagerButtonId);
    if (!onScreen(_askManagerButtonId)) {
      await Scrollable.ensureVisible(byId(_askManagerButtonId).evaluate().first, alignment: 0.5);
      await c.t.pump();
    }
    await waitOnScreen(c.t, _askManagerButtonId);
    if (!await isEnabled(c.t, _askManagerButtonId)) {
      fail('查一下畫面的問主管按鈕存在但不可點');
    }
    // TmsSemantics 的 enabled 預設就是 true，所以再看按鈕本身有沒有接上動作。
    final buttons = find.descendant(of: byId(_askManagerButtonId), matching: find.byType(TmsPillButton)).evaluate();
    if (buttons.isEmpty || (buttons.first.widget as TmsPillButton).onPressed == null) {
      fail('查一下畫面的問主管按鈕存在但不可點');
    }
  });
}

// ───────────────────────── 讀畫面與後端 ─────────────────────────

typedef _Suggestion = ({int index, String question, String scope});

/// 元素的可見文字；包在 ExcludeSemantics 裡、讀不到 Text 時退回 semantics label。
String _textOf(WidgetTester t, String id) {
  if (!exists(id)) return '';
  final text = textsUnder(id).join();
  return text.isNotEmpty ? text : semanticsOf(t, id).label;
}

/// 畫面上的推薦問題，由上到下。
List<_Suggestion> _suggestions(WidgetTester t) => [
      for (final m in idsMatching(t, _suggestionQuestionId))
        (
          index: int.parse(m.group(1)!),
          question: _textOf(t, m.group(0)!),
          scope: _textOf(t, 'ask.suggestion.${m.group(1)}.scope'),
        ),
    ];

String _describe(List<_Suggestion> suggestions) =>
    [for (final s in suggestions) '「${s.question}／${s.scope}」'].toString();

/// 畫面上的出處卡，由上到下；鍵是資料表的欄名。
List<Map<String, String>> _sourceCards(WidgetTester t) => [
      for (final m in idsMatching(t, _sourceCardTypeId))
        {
          '類型': _textOf(t, m.group(0)!),
          '標題': _textOf(t, 'ask.answer.source-card.${m.group(1)}.title'),
          '內容': _textOf(t, 'ask.answer.source-card.${m.group(1)}.excerpt'),
          '日期': _textOf(t, 'ask.answer.source-card.${m.group(1)}.date'),
        },
    ];

/// 後端最新一筆查一下的稽核紀錄（一次提問一筆）；沒有回 null。cited_refs 是 JSON 字串。
Future<Map<String, dynamic>?> _latestAuditLog() async {
  final rows = await queryRows(
    'SELECT id::text AS id, question, answer, cited_kind, cited_refs::text AS cited_refs '
    'FROM kb_audit_logs WHERE tenant_id = ? ORDER BY created_at DESC LIMIT 1',
    [await tenantId()],
  );
  return rows.isEmpty ? null : rows.first;
}

/// `yyyy-MM-dd` 轉成出處卡上的 `MM/dd`（同 App 的出處卡）。
String _monthDay(String isoDate) {
  final parts = isoDate.split('-');
  return parts.length == 3 ? '${parts[1]}/${parts[2]}' : isoDate;
}
