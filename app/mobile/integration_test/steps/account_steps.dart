// 「帳號與登入」模組的步驟。每一句對應 specs/truth/features/ios-app/帳號與登入/dsl.md 的一列，
// 語意以那一列的「App 實作語意」為準。
//
// 這個模組的登入是真的在登入畫面打字、按登入鈕，不走 World.ensureLoggedInAs 的免打字後門；
// 只有「已在 App 登入，…」這兩句登出守衛的前置才用後門登入。
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tms_staff_app/core/widgets/tms_tab_bar.dart';
import 'package:tms_staff_app/main.dart' as app;

import '../support/app_hooks.dart';
import '../support/backend.dart';
import '../support/finders.dart';
import '../support/step_registry.dart';
import '../support/world.dart';

const _staffIdField = 'login.shared-device.staff-id-field';
const _passwordField = 'login.password-field';
const _submitButton = 'login.submit-button';
const _identityCard = 'login.remembered-identity.card';
const _errorBanner = 'login.error-banner';
const _lockoutBanner = 'login.lockout-banner';
const _newPasswordField = 'login.force-password-change.new-password-field';
const _confirmPasswordField = 'login.force-password-change.confirm-password-field';
const _forceChangeSubmit = 'login.force-password-change.submit-button';
const _forceChangeErrorBanner = 'login.force-password-change.error-banner';
const _forceChangeConfirm = 'login.force-password-change.confirm-alert.confirm-button';
const _logoutButton = 'me.logout-button';
const _logoutBlockedAlert = 'me.logout-blocked-alert';
const _logoutConfirmAlert = 'me.logout-confirm-alert';

/// 三種首頁外殼的記號：劇本用語 → 畫面 id。
const _homeIds = {'房務首頁': 'home.screen', '工務首頁': 'engHome.screen', '主管首頁': 'manager.home'};

void registerAccountSteps(StepRegistry r) {
  _registerGiven(r);
  _registerWhen(r);
  _registerThen(r);
}

// ───────────────────────── helper ─────────────────────────

bool _onAnyHome() => _homeIds.values.any(onScreen);

/// 等到條件成立；逾時用 [what] 報錯。
Future<void> _waitUntil(WidgetTester t, bool Function() done, String what) =>
    eventually(t, done, isTrue, reason: what);

/// 按下登入鈕之後等結果落地：進了某個首頁、進了強制改密畫面、出現錯誤文案或鎖定提示，四者之一。
/// 進了首頁就把這個人記成目前登入的人，後面的共用步驟才知道 App 是誰在用。
Future<void> _submitLoginAndWait(StepContext c, Staff who) async {
  await c.world.markBeforeAction('${who['name']} 登入');
  await _waitUntil(c.t, () => onScreen(_submitButton) && enabledNow(c.t, _submitButton), '登入鈕一直不能按（欄位沒有填進去？）');
  await tapId(c.t, _submitButton);
  await _waitUntil(
    c.t,
    () => _onAnyHome() || onScreen(_newPasswordField) || exists(_errorBanner) || exists(_lockoutBanner),
    '按下登入後，首頁、強制改密畫面、錯誤文案、鎖定提示都沒有出現',
  );
  if (_onAnyHome()) c.world.loggedIn = who;
}

/// 讓 App 停在共用手機模式的登入畫面（員工編號＋密碼兩個欄位）。已經有人登入就先把 App 清回剛開的狀態。
Future<void> _showSharedDeviceLogin(StepContext c) async {
  if (c.world.loggedIn != null) await c.world.restartApp(c.t);
  AppHooks.rememberAccount(null);
  await c.t.pump();
  await waitOnScreen(c.t, _staffIdField);
}

/// 以 [who] 登入、回到首頁後切到「我的」分頁。
Future<void> _openMeTab(StepContext c, Staff who) async {
  await c.world.ensureOnHome(c.t, who);
  await tapTab(c.t, '我的');
  await waitOnScreen(c.t, 'me.screen');
}

/// 輸入框真的可以輸入：裡面有文字輸入元件、沒有被設成唯讀，而且點得到（沒有被蓋住或鎖住）。
void _expectEditable(String id) {
  final field = find.descendant(of: byId(id), matching: find.byType(EditableText));
  expect(field, findsOneWidget, reason: '$id 裡應該有一個文字輸入框');
  expect((field.evaluate().single.widget as EditableText).readOnly, isFalse, reason: '$id 應可輸入，實際是唯讀');
  expect(field.hitTestable(), findsOneWidget, reason: '$id 應可輸入，實際點不到（被蓋住或鎖住）');
}

/// 換頁動畫期間舊頁還在樹上，所以等它消失，不是當下就查。
Future<void> _expectAbsent(WidgetTester t, String id) =>
    eventually(t, () => exists(id), isFalse, timeout: const Duration(seconds: 3), reason: '畫面上不應出現 $id，實際找得到');

Future<Map<String, dynamic>> _accountRow(Staff who) async =>
    (await backend('staffAccountRow', [who['id']]) as Map).cast<String, dynamic>();

// ───────────────────────── Given ─────────────────────────

void _registerGiven(StepRegistry r) {
  r.def('這支手機已記住 {string} 的帳號', (c) async {
    final who = c.world.staff(c.arg(0));
    AppHooks.rememberAccount(who['loginId'] as String, name: who['name'] as String);
    await c.t.pump();
    // 回寫：登入畫面換成身分卡。
    await waitOnScreen(c.t, _identityCard);
  });

  r.def('這支手機是共用手機，沒有記住任何帳號', (c) async {
    AppHooks.rememberAccount(null);
    await c.t.pump();
  });

  r.def('{string} 的員工編號密碼為 {string} / {string}', (c) async {
    final who = c.world.staff(c.arg(0));
    await backend('setCredentials', [who['id'], c.arg(1), c.arg(2)]);
    // World 裡記的員工也換成新的編號與密碼，之後打字登入與後門登入才拿得到對的憑證。
    c.world.addStaff({...who, 'loginId': c.arg(1), 'password': c.arg(2)});
  });

  r.def('{string} 已在 App 登入，目前手機離線', (c) async {
    final who = c.world.staff(c.arg(0));
    await c.world.ensureLoggedInAs(c.t, who);
    await _openMeTab(c, who);
    await c.world.goOffline(c.t);
  });

  r.def('{string} 已在 App 登入，名下有進行中的任務 {string}', (c) async {
    final who = c.world.staff(c.arg(0));
    await c.world.seedTasks(c.arg(0), [
      {'房號': c.arg(1), '內容': '退房清潔', '狀態': '進行中'},
    ]);
    await c.world.ensureLoggedInAs(c.t, who);
    await _openMeTab(c, who);
  });

  r.def('{string} 已用臨時密碼登入，正在強制改密畫面', (c) async {
    final who = c.world.staff(c.arg(0));
    await backend('markMustChangePassword', [who['id']]);
    await _showSharedDeviceLogin(c);
    await enterTextById(c.t, _staffIdField, who['loginId'] as String);
    await enterTextById(c.t, _passwordField, who['password'] as String);
    await _submitLoginAndWait(c, who);
    await waitOnScreen(c.t, _newPasswordField);
  });

  r.def('{string} 已連續輸入錯誤密碼 {int} 次', (c) async {
    await backend('setFailedLoginCount', [c.world.staff(c.arg(0))['id'], int.parse(c.arg(1))]);
  });

  r.def('{string} 的帳號是臨時密碼', (c) async {
    await backend('markMustChangePassword', [c.world.staff(c.arg(0))['id']]);
  });
}

// ───────────────────────── When ─────────────────────────

void _registerWhen(StepRegistry r) {
  r.def('{string} 在記住帳號畫面輸入密碼 {string} 並登入', (c) async {
    final who = c.world.staff(c.arg(0));
    await waitOnScreen(c.t, _identityCard);
    await enterTextById(c.t, _passwordField, c.arg(1));
    await _submitLoginAndWait(c, who);
  });

  r.def('{string} 在共用手機畫面輸入員工編號 {string} 密碼 {string} 並登入', (c) async {
    final who = c.world.staff(c.arg(0));
    await enterTextById(c.t, _staffIdField, c.arg(1));
    await enterTextById(c.t, _passwordField, c.arg(2));
    await _submitLoginAndWait(c, who);
  });

  r.def('{string} 設定新密碼 {string} 並確認', (c) async {
    final who = c.world.staff(c.arg(0));
    await enterTextById(c.t, _newPasswordField, c.arg(1));
    await enterTextById(c.t, _confirmPasswordField, c.arg(1));
    await c.world.markBeforeAction('${c.arg(0)} 設定新密碼');
    await _waitUntil(c.t, () => enabledNow(c.t, _forceChangeSubmit), '「設定新密碼」鈕一直不能按（新密碼不合規則？）');
    await tapId(c.t, _forceChangeSubmit);
    await tapId(c.t, _forceChangeConfirm);
    // 等結果落地：進了首頁，或畫面留在原地顯示錯誤。
    await _waitUntil(c.t, () => _onAnyHome() || exists(_forceChangeErrorBanner), '按下設定後，首頁與錯誤文案都沒有出現');
    if (_onAnyHome()) {
      // 密碼已經換了；World 裡記的也跟著換，之後要重新登入才拿得到對的密碼。
      final updated = {...who, 'password': c.arg(1)};
      c.world.addStaff(updated);
      c.world.loggedIn = updated;
    }
  });

  r.def('{string} 在「我的」點登出', (c) async {
    c.world.staff(c.arg(0));
    await waitOnScreen(c.t, 'me.screen');
    await c.world.markBeforeAction('${c.arg(0)} 登出');
    if (!exists(_logoutButton)) {
      // 登出項目在清單最底下，螢幕矮的時候還沒被建出來，先往下捲。
      await c.t.scrollUntilVisible(
        byId(_logoutButton),
        200,
        scrollable: find.descendant(of: byId('me.screen'), matching: find.byType(Scrollable)).first,
      );
    }
    await scrollToAndTapId(c.t, _logoutButton);
    // 沒被攔住會先問「要登出嗎？」；被攔住是登出被攔住的對話框。名下有沒有進行中的單要問後端，所以等一下。
    await _waitUntil(
      c.t,
      () => onScreen(_logoutBlockedAlert) || onScreen(_logoutConfirmAlert),
      '點登出後，攔住登出的對話框與確認登出的對話框都沒有出現',
    );
  });
}

// ───────────────────────── Then ─────────────────────────

void _registerThen(StepRegistry r) {
  r.def('登入畫面顯示 {string} 的身分卡，只有密碼欄位', (c) async {
    final who = c.world.staff(c.arg(0));
    await waitOnScreen(c.t, _identityCard);
    final label = await labelOf(c.t, _identityCard);
    expect(label, contains(c.arg(0)), reason: '$_identityCard 應顯示員工姓名');
    expect(label, contains(who['loginId'] as String), reason: '$_identityCard 應顯示員工編號');
    await waitOnScreen(c.t, _passwordField);
    await _expectAbsent(c.t, _staffIdField);
    // 身分卡上的編號要是後端這位員工現在的登入編號。
    final row = await _accountRow(who);
    expect(label, contains(row['login_id'] as String), reason: '身分卡上的員工編號與後端 staff_accounts.login_id 不一致');
  });

  r.def('登入畫面顯示員工編號與密碼兩個欄位', (c) async {
    await waitOnScreen(c.t, _staffIdField);
    await waitOnScreen(c.t, _passwordField);
    _expectEditable(_staffIdField);
    _expectEditable(_passwordField);
    await _expectAbsent(c.t, _identityCard);
  });

  r.def('登入畫面顯示錯誤 {string}', (c) async {
    expect(await labelOf(c.t, _errorBanner), contains(c.arg(0)), reason: '$_errorBanner 的文字不符');
    // 沒有核發憑證：App 還停在登入畫面，後端也記了一次登入失敗。
    expect(onScreen(_submitButton), isTrue, reason: '登入失敗後應仍停在登入畫面');
    expect(_onAnyHome(), isFalse, reason: '登入失敗後不該進入任何首頁');
    final tenant = await tenantId();
    await eventuallyAsync(
      c.t,
      () => queryRows(
        'SELECT name, failed_login_count FROM staff_accounts WHERE tenant_id = ? AND failed_login_count > 0',
        [tenant],
      ),
      isNotEmpty,
      reason: '後端權威狀態不符：登入失敗後應有員工的 failed_login_count > 0（代表沒有核發憑證），實際整個租戶都是 0',
    );
  });

  r.def('登入畫面顯示帳號已鎖定，剩餘 {int} 分鐘', (c) async {
    final minutes = int.parse(c.arg(0));
    expect(await labelOf(c.t, _lockoutBanner), contains('請 $minutes 分鐘後再試'), reason: '$_lockoutBanner 的文字不符');
    expect(await isEnabled(c.t, _submitButton), isFalse, reason: '鎖定中 $_submitButton 應為禁用，實際仍可按');
    expect(_onAnyHome(), isFalse, reason: '鎖定中不該進入任何首頁');

    final locked = await queryRows(
      'SELECT name, locked_until FROM staff_accounts WHERE tenant_id = ? AND locked_until IS NOT NULL',
      [await tenantId()],
    );
    expect(locked, isNotEmpty, reason: '後端權威狀態不符：應有員工的 locked_until 已設定，實際整個租戶都是 null');
    final lockedUntil = DateTime.parse(locked.first['locked_until'].toString());
    final now = DateTime.now();
    expect(lockedUntil.isAfter(now), isTrue, reason: '後端 locked_until（$lockedUntil）應在未來，實際已過期');
    final upperBound = now.add(Duration(minutes: minutes, seconds: 30));
    expect(lockedUntil.isAfter(upperBound), isFalse,
        reason: '後端 locked_until（$lockedUntil）距今超過 $minutes 分鐘，與畫面顯示的剩餘時間不一致');
  });

  r.def('App 進入強制改密畫面，完成前無法使用其他畫面', (c) async {
    await waitOnScreen(c.t, _newPasswordField);
    await waitOnScreen(c.t, _confirmPasswordField);
    await waitFor(c.t, _forceChangeSubmit);

    // Tab bar 不存在，也沒有上一頁可以退。
    expect(find.byType(TmsTabBar), findsNothing, reason: '強制改密畫面不該有底部分頁列');
    expect(app.rootNavigatorKey.currentState?.canPop() ?? false, isFalse, reason: '強制改密畫面不該有上一頁可以返回');
    // 從左緣往右滑（返回手勢）之後還在同一個畫面。
    await c.t.dragFrom(const Offset(1, 400), const Offset(320, 0));
    await c.t.pump(const Duration(milliseconds: 600));
    await waitOnScreen(c.t, _newPasswordField);
    for (final home in _homeIds.values) {
      await _expectAbsent(c.t, home);
    }
    await _expectAbsent(c.t, _staffIdField);

    final pending = await queryRows(
      'SELECT name FROM staff_accounts WHERE tenant_id = ? AND must_change_password = TRUE',
      [await tenantId()],
    );
    expect(pending, isNotEmpty, reason: '後端權威狀態不符：改密完成前 must_change_password 應仍為 true，實際整個租戶都已清掉');
  });

  r.def('{string} 登入成功，進入 {string}', (c) async {
    final who = c.world.staff(c.arg(0));
    final home = c.arg(1);
    if (!_homeIds.containsKey(home)) {
      throw ArgumentError('首頁只收房務首頁／工務首頁／主管首頁，實際「$home」');
    }
    // 分流規則：主管一律主管首頁（不看部門），部門是工務進工務首頁，其餘進房務首頁。
    final expectedHome = World.isManager(who) ? '主管首頁' : (World.isEngineering(who) ? '工務首頁' : '房務首頁');
    expect(home, expectedHome,
        reason: '「${c.arg(0)}」的角色是 ${who['role']}、部門是 ${who['dept']}，依分流應進「$expectedHome」，劇本卻寫「$home」');

    await waitOnScreen(c.t, _homeIds[home]!);
    switch (home) {
      case '房務首頁':
        await waitFor(c.t, 'home.progress.cleaned-ratio');
      case '工務首頁':
        await waitFor(c.t, 'engHome.progress.in-hand-count');
      default:
        await c.world.waitManagerHomeLoaded(c.t, who);
        // 格子剛好是這種主管該有的那幾格，不多不少。
        final mine = World.managerQueuesFor(who);
        for (final queue in managerQueueTitles.keys) {
          if (!mine.contains(queue)) {
            expect(exists('manager.home.tile.$queue'), isFalse,
                reason: '「${c.arg(0)}」的主管首頁只該有 $mine，卻找得到 manager.home.tile.$queue');
          }
        }
    }
    for (final other in _homeIds.entries.where((e) => e.key != home)) {
      await _expectAbsent(c.t, other.value);
    }
    await _expectAbsent(c.t, _newPasswordField);
    await _expectAbsent(c.t, _passwordField);
    c.world.loggedIn ??= who;

    // 後端：登入成功會把失敗次數清零、解除鎖定，也不再要求改密碼。
    await eventuallyAsync(c.t, () async => (await _accountRow(who))['failed_login_count'], 0,
        reason: '後端權威狀態不符：登入成功後 failed_login_count 應清零');
    final row = await _accountRow(who);
    expect(row['locked_until'], isNull, reason: '後端權威狀態不符：登入成功後 locked_until 應為 null');
    expect(row['must_change_password'], isFalse, reason: '後端權威狀態不符：進了首頁之後 must_change_password 不該還是 true');
  });

  r.def('App 顯示登出被攔住，原因為 {string}', (c) async {
    await waitOnScreen(c.t, _logoutBlockedAlert);
    expect(await labelOf(c.t, _logoutBlockedAlert), contains(c.arg(0)), reason: '$_logoutBlockedAlert 的原因文字不符');
    await _expectAbsent(c.t, _logoutConfirmAlert);
    // 關掉對話框，確認還停在已登入的「我的」分頁，沒有被帶回登入畫面。
    await tapId(c.t, '$_logoutBlockedAlert.confirm-button');
    await waitGone(c.t, _logoutBlockedAlert);
    await waitOnScreen(c.t, _logoutButton);
    await _expectAbsent(c.t, _passwordField);
    await _expectAbsent(c.t, _submitButton);
  });
}
