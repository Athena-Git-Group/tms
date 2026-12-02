import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:tms_staff_app/core/test_backdoor.dart';
import 'package:tms_staff_app/core/widgets/tms_alert.dart';
import 'package:tms_staff_app/features/login/login_screen.dart';
import 'package:tms_staff_app/features/login/login_widgets.dart';

void main() {
  testWidgets('系統回報的鍵盤高度大到只剩一點空間時，登入頁不超出版面，登入鈕仍在', (tester) async {
    // iPhone 17：鍵盤彈出收起的過程中實測過回報 638 高，可用高度只剩 174。
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 62, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 62, bottom: 34);
    tester.view.viewInsets = const FakeViewPadding(bottom: 640);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const CupertinoApp(home: LoginScreen()));
    await tester.pump();

    // 版面超出時測試框架會自己判失敗。
    expect(tester.takeException(), isNull);
    expect(find.text('登入'), findsWidgets);
  });

  testWidgets('可用高度忽大忽小時，打到一半的員工編號與輸入焦點都還在', (tester) async {
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 62, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 62, bottom: 34);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const CupertinoApp(home: LoginScreen()));
    await tester.pump();
    final field = find.byType(EditableText).first;
    await tester.showKeyboard(field);
    tester.testTextInput.enterText('H-05');
    await tester.pump();

    // 鍵盤高度先衝到只剩一點空間，再回到正常。
    tester.view.viewInsets = const FakeViewPadding(bottom: 640);
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 336);
    await tester.pump();

    // 輸入連線還接在同一個輸入框上：接著打的字要進得去。
    tester.testTextInput.enterText('H-0532');
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(tester.widget<EditableText>(find.byType(EditableText).first).controller.text, 'H-0532');
    expect(tester.widget<EditableText>(find.byType(EditableText).first).focusNode.hasFocus, isTrue);
  });

  tearDown(() {
    TestHooks.instance.reset();
  });

  Future<void> pumpLogin(WidgetTester tester, {String? remembers}) async {
    TestHooks.instance.rememberedAccount.value = remembers == null
        ? null
        : RememberedAccount(loginId: remembers, name: '阿美');
    await tester.pumpWidget(const CupertinoApp(home: LoginScreen()));
    await tester.pumpAndSettle();
  }

  testWidgets('記住帳號時顯示身分卡與歡迎詞，沒有員工編號欄（Main.dc.html:2340、4525）', (tester) async {
    await pumpLogin(tester, remembers: 'H-0532');

    expect(find.text('歡迎回來，阿美'), findsOneWidget);
    expect(find.text('輸入密碼就能開始今天的班。'), findsOneWidget);
    expect(find.widgetWithText(LoginIdentityRow, '阿美'), findsOneWidget);
    expect(find.widgetWithText(LoginIdentityRow, 'H-0532'), findsOneWidget);
    expect(find.text('美'), findsOneWidget);
    expect(find.text('員工編號'), findsNothing);
    expect(find.text('不是阿美？用其他帳號登入'), findsOneWidget);
  });

  testWidgets('按切換帳號改成輸入員工編號，再按一次切回來（Main.dc.html:2369、4532）', (tester) async {
    await pumpLogin(tester, remembers: 'H-0532');

    await tester.tap(find.text('不是阿美？用其他帳號登入'));
    await tester.pumpAndSettle();

    expect(find.text('登入'), findsWidgets);
    expect(find.text('輸入員工編號和密碼。員工編號在識別證上。'), findsOneWidget);
    expect(find.text('員工編號'), findsOneWidget);
    expect(find.byType(LoginIdentityRow), findsNothing);
    expect(find.text('用 阿美（H-0532）登入'), findsOneWidget);

    await tester.tap(find.text('用 阿美（H-0532）登入'));
    await tester.pumpAndSettle();

    expect(find.text('歡迎回來，阿美'), findsOneWidget);
  });

  testWidgets('共用手機用自己的副標，而且沒有切換帳號鈕（Main.dc.html:4525、4531）', (tester) async {
    await pumpLogin(tester);

    expect(find.text('這是共用手機，請用自己的員工編號登入。員工編號在識別證上。'), findsOneWidget);
    expect(find.text('員工編號'), findsOneWidget);
    expect(
      find.bySemanticsIdentifier('login.switch-account-button'),
      findsNothing,
    );
  });

  testWidgets('兩欄都空時送出鈕按不下去，兩欄都有字才能按（Main.dc.html:4509）', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpLogin(tester);

    CupertinoButton submit() => tester.widget<CupertinoButton>(
      find.descendant(
        of: find.bySemanticsIdentifier('login.submit-button'),
        matching: find.byType(CupertinoButton),
      ),
    );

    expect(submit().onPressed, isNull);

    await tester.enterText(
      find.bySemanticsIdentifier('login.password-field'),
      'Passw0rd!',
    );
    await tester.pump();
    expect(submit().onPressed, isNull);

    await tester.enterText(
      find.bySemanticsIdentifier('login.shared-device.staff-id-field'),
      'h-0532',
    );
    await tester.pump();
    expect(submit().onPressed, isNotNull);

    expect(find.text('h-0532'), findsOneWidget);

    handle.dispose();
  });

  testWidgets('眼睛鈕切換密碼要不要遮起來（Main.dc.html:2361）', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpLogin(tester, remembers: 'H-0532');

    CupertinoTextField passwordField() => tester.widget<CupertinoTextField>(
      find.descendant(
        of: find.bySemanticsIdentifier('login.password-field'),
        matching: find.byType(CupertinoTextField),
      ),
    );

    expect(passwordField().obscureText, isTrue);

    await tester.tap(
      find.bySemanticsIdentifier('login.password-visibility-button'),
    );
    await tester.pumpAndSettle();

    expect(passwordField().obscureText, isFalse);

    handle.dispose();
  });

  testWidgets('忘記密碼走 TmsAlert，文案照原型（Main.dc.html:4534）', (tester) async {
    await pumpLogin(tester);

    await tester.tap(find.text('忘記密碼？'));
    await tester.pumpAndSettle();

    expect(find.byType(TmsAlert), findsOneWidget);
    expect(find.byType(CupertinoAlertDialog), findsNothing);
    expect(find.text('忘記密碼'), findsOneWidget);
    expect(find.text('請主管在後台重設。重設後你會拿到臨時密碼，用它登入時會直接要求設定新密碼。'), findsOneWidget);
    expect(find.text('好'), findsOneWidget);
  });

  testWidgets('語言面板列出五種語言，選完語言鈕跟著換（Main.dc.html:2374、4595）', (tester) async {
    await pumpLogin(tester);

    expect(find.text('繁體中文'), findsOneWidget);

    await tester.tap(find.bySemanticsIdentifier('login.language-button'));
    await tester.pumpAndSettle();

    expect(find.text('語言'), findsOneWidget);
    expect(find.text('完成'), findsOneWidget);
    for (final native in <String>[
      '繁體中文',
      '简体中文',
      'English',
      '日本語',
      'Tiếng Việt',
    ]) {
      expect(find.text(native), findsWidgets, reason: native);
    }

    await tester.tap(find.text('日本語'));
    await tester.pumpAndSettle();

    expect(find.text('日本語'), findsOneWidget);
    expect(find.text('繁體中文'), findsNothing);
  });
}
