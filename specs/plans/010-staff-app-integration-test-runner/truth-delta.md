# Truth Delta: 010-staff-app-integration-test-runner

**Plan Package**: `specs/plans/010-staff-app-integration-test-runner`
**Truth Root**: `specs/truth`

## /technical-research

| 動作 | Truth 規格 | 改動摘要 | 原因 |
| --- | --- | --- | --- |
| MODIFY | `specs/truth/techstack.md` -> 測試與驗證「員工 App BDD techstack」列 | 主線從 `Appium` ＋ `Cucumber-JVM` 改成 Flutter `integration_test` ＋ `cucumber_gherkin` ＋ 自寫的薄 runner，放在 `app/mobile/integration_test/`；一套 Dart step definitions 驅動兩平台；feature 原文由 `app/mobile/tool/embed_features.dart` 轉成 Dart 常數。 | 使用者於 2026-12-02 決定正式採用；同一台機器實測全量 8 分鐘對 Appium 的 38 分鐘。 |
| ADD | `specs/truth/techstack.md` -> 測試與驗證「員工 App 系統層 BDD techstack」列 | `Appium` ＋ `Cucumber-JVM`（`app/bdd/`）保留，只跑要靠手機系統本身或要把 App 真的關掉重開的劇本：系統通知橫幅、重開後的本機狀態、系統鍵盤登入冒煙測試。 | `integration_test` 跑在 App 行程裡，碰不到行程外的東西。 |
| MODIFY | `specs/truth/techstack.md` -> 測試與驗證「App 元素定位」列 | 主線以 `find.bySemanticsIdentifier(id)` 定位、從 semantics label 讀文字；id 給不出來的內容直接讀元件；原本的 `byTestId()` 分流只用在系統層那條線。 | 主線換成 Dart 步驟；實作後約 30 處斷言要讀元件才驗得到 `dsl.md` 的必查。 |
| MODIFY | `specs/truth/techstack.md` -> 測試與驗證「App 測試後門」列 | 主線的 Dart 步驟直接呼叫後門背後的同一段程式，推播從同一條 MethodChannel 送入；HTTP endpoint 留給系統層那條線的 Java 步驟。 | Dart 步驟與 App 在同一個行程，不必繞 HTTP。 |
| MODIFY | `specs/truth/techstack.md` -> 測試與驗證「BDD 共用的後端資料準備」列 | 補上員工 App 主線經橋接服務呼叫 `BackendChannel`。 | 使用它的測試線多了一種呼叫方式。 |
| ADD | `specs/truth/techstack.md` -> 測試與驗證「員工 App 主線呼叫後端資料準備的橋接服務」列 | `app/bdd-support/` 裡只聽本機的小 HTTP 服務，收方法名與參數，轉呼叫 `BackendChannel`。 | Dart 不能直接呼叫 Java；不用 Dart 重寫一份資料準備。 |
| MODIFY | `specs/truth/techstack.md` -> 前端「員工端 App 框架」列 | 驗收測試的位置從 `app/bdd/` 改成 `app/mobile/integration_test/`，系統層的少數劇本在 `app/bdd/`；Flutter 版本從 stable 3.47 升到 stable 3.50。 | 跟著主線搬；使用者於 2026-12-02 決定正式升版，這一版的驗證都是在 3.50.1 上跑的。 |
| MODIFY | `specs/truth/techstack.md` -> 不引入「iOS 專屬 BDD runner 與 Maestro」 | 理由改成：主線採 `integration_test`、系統層採 Appium ＋ Cucumber-JVM。 | 原理由寫的是雙平台採 Appium。 |
| MODIFY | `specs/truth/techstack.md` -> 不引入「`appium-flutter-driver`、`appium-flutter-integration-driver`」 | 仍不採用；理由改成主線已直接用 `integration_test`，不需要再經 Appium 繞一層。 | 原理由「不把測試 harness 編進 App」已不成立。 |
| ADD | `specs/truth/techstack.md` -> 不引入「`bdd_widget_test`」 | 中文步驟轉不出可用的 Dart 函式名。 | spike 實測。 |
| ADD | `specs/truth/techstack.md` -> 不引入「`gherkin` 套件（含 `flutter_gherkin`）」 | 2022 年後沒有更新，不認得 `Rule:`。 | 現有 feature 全面使用 `Rule:`。 |
| ADD | `specs/truth/techstack.md` -> 不引入「以 Appium 當員工 App 驗收主線」 | Appium 只留給系統層的少數劇本。 | 同一台機器實測全量 38 分鐘對 8 分鐘；主線另外抓得到 App 內部的版面超出與元件誤用。 |

## /api-plan

| 動作 | Truth 規格 | 改動摘要 | 原因 |
| --- | --- | --- | --- |
| NOOP | `specs/truth/contracts/` -> 全部 | 已檢查，不需變更。 | 只換測試工具，不改 API。 |

## /data-plan

| 動作 | Truth 規格 | 改動摘要 | 原因 |
| --- | --- | --- | --- |
| NOOP | `specs/truth/data/` -> 全部 | 已檢查，不需變更。 | 只換測試工具，不改資料模型。 |

## /dsl-refine

| 動作 | Truth 規格 | 改動摘要 | 原因 |
| --- | --- | --- | --- |
| MODIFY | `specs/truth/features/ios-app/推播/點開推播的去處.feature` -> 場景「工務員工阿德點開去處為首頁的推播，停在工務首頁」 | 加上 `@appium` 標籤；步驟與預期不變。 | 留一個劇本驗系統通知橫幅到 App 的接線。 |
| MODIFY | `specs/truth/features/ios-app/待認領/待認領列表.feature` -> 場景「王主管上次停在工務，重開後仍是工務」 | 加上 `@appium` 標籤；步驟與預期不變。 | 規則講的是重開 App，主線不關行程。 |
| MODIFY | `specs/truth/features/ios-app/帳號與登入/登入與登出守衛.feature` -> 場景「阿美在共用手機畫面輸入正確憑證」 | 加上 `@appium` 標籤；步驟與預期不變。 | 留一個用系統鍵盤登入的冒煙測試。 |
| MODIFY | `specs/truth/features/ios-app/dsl.md` -> 「BDD techstack」段 | 改寫成兩條線：沒有 `@appium` 的劇本走主線（`integration_test`、Dart 步驟），有 `@appium` 的走系統層（Appium、Java 步驟）；寫明標籤加在劇本上、什麼劇本才加；拿掉「App 尚未實作」的說法。 | 跟 `techstack.md` 對齊。 |
| ADD | `specs/truth/features/ios-app/dsl.md` -> 共通實作約定「文字輸入」 | 主線直接把文字填進輸入框；`@appium` 劇本經系統鍵盤。 | 兩條線的輸入方式不同，要寫明。 |
| MODIFY | `specs/truth/features/ios-app/dsl.md` -> 共通實作約定「元素定位」 | 補上兩條線共用同一組 id，以及主線在 id 給不出來時可以直接讀元件。 | 同上；與實際的步驟一致。 |
| MODIFY | `specs/truth/features/ios-app/dsl.md` -> `Given: "{員工}" 上次在待認領停在 "{部門}"` | `怎麼做` 分開寫：主線寫入本機偏好後讓 App 回到剛開的狀態、不關行程；`@appium` 劇本關掉再重新啟動。句型、參數與要達到的狀態不變。 | 這句同時被主線與 `@appium` 劇本使用。 |
| MODIFY | `specs/truth/features/ios-app/推播/dsl.md` -> `Given: "{員工}" 收到一則推播 "{標題}"，去處為 "{去處}"` | `怎麼做` 分開寫：主線準備 payload、留到點開時送入；`@appium` 劇本把 App 退到背景並把推播送到裝置。payload 內容的契約不變。 | 主線不經手機系統。 |
| MODIFY | `specs/truth/features/ios-app/推播/dsl.md` -> `When: "{員工}" 點開這則推播` | `怎麼做` 分開寫：主線從 App 收「使用者點開推播」的同一個入口送入 payload；`@appium` 劇本點系統通知橫幅或系統通知中心。 | 同上。 |
| MODIFY | `specs/truth/features/ios-app/**/dsl.md` -> 30 張句型表的欄名 | `App 實作語意（Appium）` 改成 `App 實作語意`；各列內容不變。 | 主線不是 Appium。 |
| MODIFY | `specs/truth/features/ios-app/推播/點開推播的去處.feature` -> 場景「王主管在 App 沒有執行時點開去處為首頁的推播，停在主管首頁」 | 場景改名為「王主管點開去處為首頁的推播，停在主管首頁」，在主線跑；步驟與預期不變。 | 使用者於 2026-12-02 決定：App 的登入狀態只存在記憶體，行程關掉後由通知打開時是未登入，冷啟動要先定產品行為，另開一版處理。原本的實作也只把 App 退到背景，實際驗到的範圍沒有變少。 |
| DELETE | `specs/truth/features/ios-app/推播/dsl.md` -> `Given: "{員工}" 收到一則推播 "{標題}"，去處為 "{去處}"` 的「案例標題寫明 App 沒有執行時由推播冷啟動」 | 拿掉這一句；這句型不再依劇本標題決定要不要關掉 App。 | 同上；沒有任何劇本再用到，而且這段從來沒有被實作。 |
| MODIFY | `specs/truth/features/ios-app/待認領/dsl.md` → `specs/truth/features/ios-app/dsl.md` -> `Given: 房務待認領有以下任務：` | 權威位置搬移，語意不變。 | 「任務執行」也用這一句，稽核原本回報找不到 DSL 列。 |
| MODIFY | `specs/truth/features/ios-app/待認領/dsl.md` → `specs/truth/features/ios-app/dsl.md` -> `Given: "{員工}" 已在 App 打開待認領` | 權威位置搬移，語意不變。 | 同上。 |
| MODIFY | `specs/truth/features/ios-app/待認領/dsl.md` → `specs/truth/features/ios-app/任務執行/dsl.md` -> `When: "{員工}" 在待認領點開 "{任務}" 的單卡` | 權威位置搬移，語意不變。 | 只有「任務執行」的劇本用這一句。 |
| MODIFY | `specs/truth/features/ios-app/工務單/dsl.md` → `specs/truth/features/ios-app/dsl.md` -> `When: "{工務}" 在 App 認領 "{單號}"` | 權威位置搬移；參數說明補上「工務員工或工務主管」，其餘不變。 | 「待認領」的劇本由工務主管用這一句。 |
| MODIFY | `specs/truth/features/ios-app/主管工作台/dsl.md` → `specs/truth/features/ios-app/dsl.md` -> `Then: 「我名下的單」依序列出 {房號清單}，卡片與房務首頁的任務卡一致` | 權威位置搬移，語意不變。 | 「待認領」也用這一句。 |
| MODIFY | `specs/truth/features/ios-app/主管工作台/dsl.md` → `specs/truth/features/ios-app/dsl.md` -> `Then: 「我名下的單」列出 "{單號}"，卡片與工務首頁的工務單卡一致` | 權威位置搬移，語意不變。 | 同上。 |
| MODIFY | `specs/truth/features/ios-app/任務執行/dsl.md` -> `Then: "{任務}" 的 SOP 進度顯示 "{關鍵字}"` | 進度分子從「勾選與跳過都計入」改成「只算已勾選，跳過的不計入」，並寫明與後端已勾選的項數一致；分母從「SOP 總項數」寫明為「啟用中的打掃 SOP 總項數」。 | 使用者於 2026-12-02 決定：跳過一項後進度是 `0 / 1`。設計原型、App、後端與原本的 Java 步驟都只算勾選，原本那一格是整理時寫錯；搬到主線後照 `dsl.md` 驗才第一次對出來。產品行為不變。 |
| NOOP | `specs/truth/features/ios-app/工務單/dsl.md` -> `Then: 工務單與照片保存在手機，畫面標示待送出` | 「重新開啟 App 後仍在」這一句沒有動。 | `spec.md` 定這一版不補這段驗證。 |
