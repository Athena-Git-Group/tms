// 依 Semantics(identifier:) 找元素、等待、點擊、讀文字。
// 不用 pumpAndSettle：App 有輪詢與計時器，畫面永遠不會完全靜止。
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tms_staff_app/core/widgets/tms_tab_bar.dart';

const screenTimeout = Duration(seconds: 10);
const _tick = Duration(milliseconds: 50);

Finder byId(String id) => find.bySemanticsIdentifier(id);

/// 樹上有這個 id（可能被上面那一頁蓋住）。
bool exists(String id) => byId(id).evaluate().isNotEmpty;

/// 真的在最上層、點得到；被上面那一頁蓋住的舊頁不算。
bool onScreen(String id) => byId(id).hitTestable().evaluate().isNotEmpty;

Future<void> _until(WidgetTester t, bool Function() done, String what, Duration timeout) async {
  final deadline = DateTime.now().add(timeout);
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) {
      // 逾時時附上當下認得出來的頁面與狀態列，方便判斷畫面停在哪裡。
      final seen = {for (final m in idsMatching(t, RegExp(r'(\.screen|^task\.status-row\.[^.]+|-alert)$'))) m.input};
      fail('$what（等了 ${timeout.inSeconds} 秒）；當下畫面上有：${seen.join('、')}');
    }
    await t.pump(_tick);
  }
}

/// 等到 [id] 出現在樹上。
Future<void> waitFor(WidgetTester t, String id, {Duration timeout = screenTimeout}) =>
    _until(t, () => exists(id), '等不到 $id', timeout);

/// 等到 [id] 在最上層、點得到。
Future<void> waitOnScreen(WidgetTester t, String id, {Duration timeout = screenTimeout}) =>
    _until(t, () => onScreen(id), '等不到 $id 出現在最上層', timeout);

/// 等到 [id] 從樹上消失。
Future<void> waitGone(WidgetTester t, String id, {Duration timeout = screenTimeout}) =>
    _until(t, () => !exists(id), '$id 一直沒有消失', timeout);

/// 換頁動畫還在滑的時候元素已經在樹上、但點不到；等到真的點得到才點。
Future<void> tapWhenHittable(WidgetTester t, Finder finder, {Duration timeout = screenTimeout}) async {
  await _until(t, () => finder.hitTestable().evaluate().isNotEmpty, '等不到可以點的 $finder', timeout);
  await t.tap(finder.hitTestable().first);
  await t.pump();
}

Future<void> tapId(WidgetTester t, String id, {Duration timeout = screenTimeout}) =>
    tapWhenHittable(t, byId(id), timeout: timeout);

/// 元素不在可視範圍時先捲到看得到再點。捲到可視範圍的中間，不停在邊緣：
/// 畫面底部浮著分頁列，元素剛好貼在下緣時會被分頁列蓋住、點不到。
Future<void> scrollToAndTapId(WidgetTester t, String id, {Duration timeout = screenTimeout}) async {
  await waitFor(t, id, timeout: timeout);
  if (!onScreen(id)) {
    await Scrollable.ensureVisible(byId(id).evaluate().first, alignment: 0.5);
    await t.pump();
  }
  await tapId(t, id, timeout: timeout);
}

/// 點 [tapTargetId] 之後等 [expectedId] 出現在最上層（開下一頁、開面板這類動作）。
Future<void> tapUntilVisible(WidgetTester t, String tapTargetId, String expectedId,
    {Duration timeout = screenTimeout}) async {
  await scrollToAndTapId(t, tapTargetId, timeout: timeout);
  await waitOnScreen(t, expectedId, timeout: timeout);
}

/// 底部分頁列上寫著 [label] 的那一格（首頁、待認領、通知、我的）。分頁沒有 accessibility id，
/// 所以限定在分頁列元件底下找文字，不會誤中頁面標題裡同樣的字。
Finder tabFinder(String label) => find.descendant(of: find.byType(TmsTabBar), matching: find.text(label));

/// 分頁列現在點得到（沒有被推進來的頁面或對話框蓋住）。
bool tabOnScreen(String label) => tabFinder(label).hitTestable().evaluate().isNotEmpty;

/// 點底部分頁列的 [label] 分頁。只負責點；要等哪個畫面出現由呼叫端決定。
Future<void> tapTab(WidgetTester t, String label, {Duration timeout = screenTimeout}) =>
    tapWhenHittable(t, tabFinder(label), timeout: timeout);

/// 點畫面上寫著 [text] 的按鈕文字；[withinId] 限定在某個 id 的元素底下找（例如對話框）。
Future<void> tapText(WidgetTester t, String text, {String? withinId, Duration timeout = screenTimeout}) {
  final finder = withinId == null ? find.text(text) : find.descendant(of: byId(withinId), matching: find.text(text));
  return tapWhenHittable(t, finder, timeout: timeout);
}

/// [id] 底下看得到的文字（Text 元件的內容），由樹的順序排列。
/// 卡片把內文包在 ExcludeSemantics 裡時，semantics label 讀不到的字從這裡讀。
List<String> textsUnder(String id) => [
      for (final e in find.descendant(of: byId(id), matching: find.byType(Text)).evaluate())
        (e.widget as Text).data ?? (e.widget as Text).textSpan?.toPlainText() ?? '',
    ];

Future<void> enterTextById(WidgetTester t, String id, String text) async {
  await waitOnScreen(t, id);
  final field = find.descendant(of: byId(id), matching: find.byType(EditableText));
  await t.enterText(field.evaluate().isEmpty ? byId(id) : field.first, text);
  await t.pump();
}

SemanticsNode semanticsOf(WidgetTester t, String id) => t.getSemantics(byId(id).first);

/// 元素的 semantics label；先等它出現。
Future<String> labelOf(WidgetTester t, String id, {Duration timeout = screenTimeout}) async {
  await waitFor(t, id, timeout: timeout);
  return semanticsOf(t, id).label;
}

/// 元素的 semantics value（輸入框的內容等）；先等它出現。
Future<String> valueOf(WidgetTester t, String id) async {
  await waitFor(t, id);
  return semanticsOf(t, id).value;
}

/// 按鈕類元素目前可不可以點（semantics 的 enabled）。
Future<bool> isEnabled(WidgetTester t, String id) async {
  await waitFor(t, id);
  return enabledNow(t, id);
}

/// 同 [isEnabled]，但不等：讀當下的值，元素不在樹上算不能點。給 [eventually] 這類輪詢用。
bool enabledNow(WidgetTester t, String id) {
  if (!exists(id)) return false;
  final data = semanticsOf(t, id).getSemanticsData();
  // ignore: deprecated_member_use
  return !data.hasFlag(SemanticsFlag.hasEnabledState) || data.hasFlag(SemanticsFlag.isEnabled);
}

/// 元素現在的 semantics label；不在樹上回 null。不等，給 [eventually] 這類輪詢用。
String? labelNow(WidgetTester t, String id) => exists(id) ? semanticsOf(t, id).label : null;

/// 元素現在是不是選中的（semantics 的 selected，例如分段切換停在哪一格）。元素要已經在樹上。
bool isSelected(WidgetTester t, String id) =>
    // ignore: deprecated_member_use
    semanticsOf(t, id).getSemanticsData().hasFlag(SemanticsFlag.isSelected);

/// 等到 [read] 的結果符合 [matcher]，逾時就用最後一次的值報錯。
Future<void> eventually<T>(WidgetTester t, T Function() read, Object? matcher,
    {Duration timeout = screenTimeout, String? reason}) async {
  final m = wrapMatcher(matcher);
  final deadline = DateTime.now().add(timeout);
  while (!m.matches(read(), {}) && DateTime.now().isBefore(deadline)) {
    await t.pump(_tick);
  }
  expect(read(), m, reason: reason);
}

/// 同 [eventually]，但 [read] 是非同步的（例如查後端）。
Future<void> eventuallyAsync<T>(WidgetTester t, Future<T> Function() read, Object? matcher,
    {Duration timeout = screenTimeout, String? reason}) async {
  final m = wrapMatcher(matcher);
  final deadline = DateTime.now().add(timeout);
  var value = await read();
  while (!m.matches(value, {}) && DateTime.now().isBefore(deadline)) {
    await t.pump(const Duration(milliseconds: 200));
    value = await read();
  }
  expect(value, m, reason: reason);
}

SemanticsNode? _rootSemantics(WidgetTester t) =>
    t.binding.rootPipelineOwner.semanticsOwner?.rootSemanticsNode ??
    t.binding.renderViews.first.owner?.semanticsOwner?.rootSemanticsNode;

void _visitSemantics(WidgetTester t, void Function(SemanticsNode node) onNode) {
  void visit(SemanticsNode node) {
    onNode(node);
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  final root = _rootSemantics(t);
  if (root != null) visit(root);
}

/// 目前畫面語意樹上所有非空的 label（被不透明的上一頁蓋住的舊頁不在語意樹上）。
List<String> labelsOnScreen(WidgetTester t) {
  final labels = <String>[];
  _visitSemantics(t, (node) {
    if (node.label.isNotEmpty) labels.add(node.label);
  });
  return labels;
}

/// 畫面上有沒有任何元素的 label 或可見文字含 [text]（Alert、Toast、提示列都算）。
bool textVisible(WidgetTester t, String text) =>
    labelsOnScreen(t).any((label) => label.contains(text)) || find.textContaining(text).evaluate().isNotEmpty;

/// 等到畫面上出現含 [text] 的元素。
Future<void> waitForText(WidgetTester t, String text, {Duration timeout = screenTimeout}) =>
    _until(t, () => textVisible(t, text), '等不到含文字「$text」的畫面元素', timeout);

/// 畫面上所有 id 符合 [pattern] 的節點，由上到下、由左到右。回傳每個節點的比對結果。
List<RegExpMatch> idsMatching(WidgetTester t, RegExp pattern) {
  final found = <(double, double, RegExpMatch)>[];
  _visitSemantics(t, (node) {
    final match = pattern.firstMatch(node.identifier);
    if (match != null) {
      final rect = MatrixUtils.transformRect(_toGlobal(node), node.rect);
      found.add((rect.top, rect.left, match));
    }
  });
  found.sort((a, b) {
    final byTop = a.$1.compareTo(b.$1);
    return byTop != 0 ? byTop : a.$2.compareTo(b.$2);
  });
  return [for (final f in found) f.$3];
}

Matrix4 _toGlobal(SemanticsNode node) {
  var matrix = Matrix4.identity();
  for (SemanticsNode? n = node; n != null; n = n.parent) {
    if (n.transform != null) matrix = n.transform!.multiplied(matrix);
  }
  return matrix;
}
