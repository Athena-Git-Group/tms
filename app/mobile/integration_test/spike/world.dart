// spike：測試跟 App 同一個行程。資料準備經橋接服務重用 Java 的 BackendChannel；
// App 的重置與免打字登入沿用既有測試後門（同行程內打 127.0.0.1:9099）。
import 'dart:convert';
import 'dart:io';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tms_staff_app/core/firebase_push_messaging.dart';
import 'package:tms_staff_app/core/test_backdoor.dart';
import 'package:tms_staff_app/main.dart' as app;

const _bridge = 'http://127.0.0.1:9098/call';
const _backdoor = 'http://127.0.0.1:9099';
const screenTimeout = Duration(seconds: 10);

Future<String> _post(String url, Object body) async {
  final client = HttpClient();
  try {
    final request = await client.postUrl(Uri.parse(url));
    request.headers.contentType = ContentType.json;
    request.add(utf8.encode(jsonEncode(body)));
    final response = await request.close();
    final text = await utf8.decoder.bind(response).join();
    if (response.statusCode != 200) {
      throw StateError('POST $url -> HTTP ${response.statusCode}：$text');
    }
    return text;
  } finally {
    client.close();
  }
}

/// 以方法名呼叫 BackendChannel。
Future<dynamic> backend(String method, [List<Object?> args = const []]) async {
  final text = await _post(_bridge, {'method': method, 'args': args});
  return text.isEmpty ? null : jsonDecode(text);
}

class World {
  static bool _appStarted = false;
  final staffByName = <String, Map<String, dynamic>>{};
  Map<String, dynamic>? loggedIn;
  Map<String, Object?>? pendingPush;

  /// 每個劇本從「App 剛開、停在登入頁」開場；先清 App 再清後端，順序同 Appium 線。
  Future<void> reset(WidgetTester t) async {
    staffByName.clear();
    loggedIn = null;
    if (_appStarted) {
      await _post('$_backdoor/reset', const {});
    }
    await backend('resetBusinessData');
    await backend('resetBackendClock');
    if (_appStarted) {
      await t.pumpWidget(const app.TmsStaffApp());
    } else {
      // 不直接呼叫 app.main()：它為了 Appium 開的 ensureSemantics() 會留下一個沒釋放的
      // SemanticsHandle，測試框架收尾時會判失敗；testWidgets 本身已經開著語意樹。
      await TestBackdoor.maybeStart(navigatorKey: app.rootNavigatorKey);
      installFirebasePushTokenService();
      await t.pumpWidget(const app.TmsStaffApp());
      _appStarted = true;
    }
    await t.pump();
  }

  Map<String, dynamic> staff(String name) =>
      staffByName[name] ?? (throw StateError('員工「$name」尚未建立'));

  Future<void> ensureLoggedInAs(WidgetTester t, Map<String, dynamic> who) async {
    if (loggedIn != null) return;
    final session = await backend('loginResponse', [who]);
    await _post('$_backdoor/session', session as Map<String, dynamic>);
    await waitOnScreen(t, landingId(who));
    loggedIn = who;
  }

  static String landingId(Map<String, dynamic> who) {
    if (who['role'] == 'manager') return 'manager.home';
    return who['dept'] == 'engineering' ? 'engHome.screen' : 'home.screen';
  }

  /// 劇本只有一位現場員工時，沒指名的操作就算他的。
  Map<String, dynamic> onlyOperator() => staffByName.values.where((s) => s['role'] != 'manager').single;

  Future<void> ensureOnHome(WidgetTester t) async {
    for (var i = 0; i < 4 && !onScreen('home.screen'); i++) {
      if (onScreen('celebrate.screen')) {
        await tapId(t, 'celebrate.back-home-button');
      } else if (byId('nav.back-button').hitTestable().evaluate().isNotEmpty) {
        await tapId(t, 'nav.back-button');
      }
      await t.pump(const Duration(milliseconds: 300));
    }
    await waitOnScreen(t, 'home.screen');
  }

  Future<void> ensureOnTaskDetail(WidgetTester t, Map<String, dynamic> who, String roomNo) async {
    await ensureLoggedInAs(t, who);
    if (!onScreen('task.screen') || !onScreen('task.nav.$roomNo')) {
      await ensureOnHome(t);
      await tapId(t, 'home.task.$roomNo.card');
      await waitOnScreen(t, 'task.screen');
    }
  }

  Future<Map<String, dynamic>> taskRowByRoomNo(String roomNo) async {
    final rows = await backend('queryRows', [
      'SELECT t.id, t.state FROM tasks t JOIN rooms r ON r.tenant_id = t.tenant_id AND r.id = t.room_id '
          'WHERE t.tenant_id = ? AND r.room_no = ?',
      [await backend('ensureTenant'), roomNo],
    ]) as List;
    if (rows.length != 1) throw StateError('房號「$roomNo」應剛好一張任務，實際 ${rows.length}');
    return rows.single as Map<String, dynamic>;
  }

  /// 模擬 iOS 原生層回報「使用者點開了一則推播」：從 AppDelegate 用的同一條 MethodChannel 送進來。
  /// 測得到 Dart 這側的收件與導頁；測不到 iOS 通知橫幅與 AppDelegate 的 Swift 程式。
  Future<void> openPush(WidgetTester t, Map<String, Object?> payload) async {
    final message = const StandardMethodCodec().encodeMethodCall(MethodCall('onPushOpened', payload));
    await t.binding.defaultBinaryMessenger.handlePlatformMessage('com.athena.tms/push', message, (_) {});
    await t.pump();
  }

  Future<void> ensureOnPool(WidgetTester t, Map<String, dynamic> who) async {
    await ensureLoggedInAs(t, who);
    if (byId('pool.screen').evaluate().isNotEmpty) return;
    await waitFor(t, 'home.screen');
    await tapWhenHittable(t, find.text('待認領'));
    await waitFor(t, 'pool.screen');
  }
}

Finder byId(String id) => find.bySemanticsIdentifier(id);

/// 真的在最上層、點得到；被上面那一頁蓋住的舊頁不算。
bool onScreen(String id) => byId(id).hitTestable().evaluate().isNotEmpty;

Future<void> waitOnScreen(WidgetTester t, String id, {Duration timeout = screenTimeout}) async {
  final deadline = DateTime.now().add(timeout);
  while (!onScreen(id)) {
    if (DateTime.now().isAfter(deadline)) {
      fail('等不到 $id 出現在最上層（${timeout.inSeconds} 秒）');
    }
    await t.pump(const Duration(milliseconds: 50));
  }
}

/// 不用 pumpAndSettle：App 有輪詢與計時器，畫面永遠不會「靜止」。
Future<void> waitFor(WidgetTester t, String id, {Duration timeout = screenTimeout}) async {
  final deadline = DateTime.now().add(timeout);
  while (byId(id).evaluate().isEmpty) {
    if (DateTime.now().isAfter(deadline)) {
      fail('等不到 $id（${timeout.inSeconds} 秒）');
    }
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> tapId(WidgetTester t, String id) => tapWhenHittable(t, byId(id));

/// 換頁動畫還在滑的時候元素已經在樹上、但點不到；等到真的點得到才點。
Future<void> tapWhenHittable(WidgetTester t, Finder finder, {Duration timeout = screenTimeout}) async {
  final deadline = DateTime.now().add(timeout);
  while (finder.hitTestable().evaluate().isEmpty) {
    if (DateTime.now().isAfter(deadline)) {
      fail('等不到可以點的 $finder（${timeout.inSeconds} 秒）');
    }
    await t.pump(const Duration(milliseconds: 50));
  }
  await t.tap(finder.hitTestable().first);
  await t.pump();
}

Future<String> labelOf(WidgetTester t, String id) async {
  await waitFor(t, id);
  return t.getSemantics(byId(id).first).label;
}

/// 等到 [read] 的結果符合 [matcher]，逾時就用最後一次的值報錯。
Future<void> eventually<T>(WidgetTester t, T Function() read, Matcher matcher,
    {Duration timeout = screenTimeout}) async {
  final deadline = DateTime.now().add(timeout);
  while (!matcher.matches(read(), {}) && DateTime.now().isBefore(deadline)) {
    await t.pump(const Duration(milliseconds: 50));
  }
  expect(read(), matcher);
}

/// 畫面上 `pool.card.<房號>` 由上到下的房號。
List<String> poolCardRoomsOnScreen(WidgetTester t) {
  final cards = <(double, String)>[];
  final pattern = RegExp(r'^pool\.card\.([^.\-]+)$');
  void visit(SemanticsNode node) {
    final match = pattern.firstMatch(node.identifier);
    if (match != null) {
      final top = MatrixUtils.transformRect(_toGlobal(node), node.rect).top;
      cards.add((top, match.group(1)!));
    }
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  visit(t.binding.rootPipelineOwner.semanticsOwner?.rootSemanticsNode ??
      t.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!);
  cards.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final c in cards) c.$2];
}

Matrix4 _toGlobal(SemanticsNode node) {
  var matrix = Matrix4.identity();
  for (SemanticsNode? n = node; n != null; n = n.parent) {
    if (n.transform != null) matrix = n.transform!.multiplied(matrix);
  }
  return matrix;
}
