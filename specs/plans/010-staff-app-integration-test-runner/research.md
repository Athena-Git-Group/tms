# Phase 0 研究：員工 App 驗收測試主線改用 Flutter integration_test

**Plan Package**: `specs/plans/010-staff-app-integration-test-runner`

本檔回答五個技術決策：員工 App 的 Gherkin 主線用什麼跑、中文 Gherkin 用哪個解析器、後端資料準備怎麼重用、哪些劇本留在 Appium、測試怎麼操作 App 內部狀態。這一版只換測試工具，不改產品行為，範圍與完成標準見 `spec.md`；決策依據是在 iPhone 17 模擬器（Flutter 3.50.1）上做的三輪 spike，共跑過 20 個劇本。

## 決策 1：員工 App 的 Gherkin 主線用 Flutter `integration_test` 跑

- **Decision**: `specs/truth/features/ios-app/` 的劇本以 Flutter `integration_test` 為主線。測試與 App 編成同一個執行檔，在模擬器或實機上操作真的畫面、連真的後端與資料庫。程式放在 `app/mobile/integration_test/`。
- **Rationale**:
  - 速度：spike 的 20 個劇本每個約 1 秒（「待認領空狀態」3 個劇本 0.7–1.3 秒；離線與推播 17 個劇本一輪 17–19 秒）。Appium 線全量在同一台機器實測 38 分鐘、平均每個劇本約 9 秒（執行腳本註解的估計是 60–90 分鐘）；搬完後主線全量含建置約 8 分鐘。
  - 穩定度：「待認領空狀態」連跑 8 次、離線與推播 17 個劇本連跑 5 次都全過。故意改錯預期時會失敗，並印出預期值與實際值。
  - 找得到 Appium 找不到的問題：spike 抓到待認領畫面 `_fetch()` 沒擋晚到的舊回應（切分類後畫面可能顯示上一個分類的資料）。Appium 每步之間的延遲把這個時序問題蓋住了。
  - App 產品程式不用為此修改：spike 沒有動 `app/mobile/lib/`。
  - 不能呼叫 `main()` 啟動 App：`main()` 裡的 `ensureSemantics()` 不會釋放，測試結束時會報錯。測試入口自己組啟動步驟。
  - 不能用 `pumpAndSettle` 等畫面靜止：App 有輪詢與計時器，畫面永遠不會完全靜止。改成等指定節點出現且點得到。
  - 還沒驗證：Android（spike 只跑 iOS 模擬器）；全量 265 個劇本、1,474 個步驟的搬遷；實機。
- **Alternatives considered**:
  - 維持 Appium ＋ Cucumber-JVM 當主線：從 App 外面驅動，最接近真人操作，但慢一個數量級，而且絕大多數劇本驗的是 App 內的畫面行為，用不到系統層能力。
  - Patrol（在 `integration_test` 上加原生操作）：理論上能把系統通知橫幅也收進同一條線，但沒有試過，這一版不採用也不排除。

## 決策 2：中文 Gherkin 用 `cucumber_gherkin` 解析，runner 自己寫

- **Decision**: 用 `cucumber_gherkin`（Cucumber 官方 Gherkin 解析器的 Dart 版）把 feature 解析成 pickle，加一個自寫的薄 runner：每個 pickle 包成一個 `testWidgets`，步驟以正規表示式比對，沒有對應步驟或同時對到兩個步驟都算失敗。feature 原文在跑測試前由 `app/mobile/tool/embed_features.dart` 轉成 Dart 常數。
- **Rationale**:
  - `ios-app` 的 23 支 feature 全部解析成功，展開後 265 個劇本，與另外直接數檔案的結果一致。`# language: zh-TW`、`Rule:`、場景大綱、資料表都正常。
  - 官方解析器與 Cucumber-JVM 用的是同一套文法，後端、Web 與 App 三條線對同一份 feature 的解讀不會分歧。
  - feature 要先轉成 Dart 常數，是因為測試跑在手機上，讀不到 repo 裡的檔案。
  - 薄 runner 支援 `{string}`、`{int}`、`{word}` 這三種 Cucumber expression 寫法（編成正規表示式比對）與 `@appium` 標籤篩選；沒有 HTML 報表與通用的 hook。
- **Alternatives considered**:
  - `bdd_widget_test`：把步驟文字轉成 Dart 函式名，只收英數字，中文步驟轉不出可用的名稱。
  - `gherkin` 套件（與建在它上面的 `flutter_gherkin`）：2022 年後沒有更新，不認得 `Rule:`，而現有 feature 全面使用 `Rule:`。

## 決策 3：後端資料準備經橋接服務重用 `BackendChannel`

- **Decision**: 在 `app/bdd-support/` 加一支只聽本機的小 HTTP 服務（JDK 內建 `HttpServer`）。它收方法名與參數，轉呼叫 `BackendChannel` 的同名方法，回傳 JSON。Dart 步驟經它建員工、建單、查資料庫。
- **Rationale**:
  - `BackendChannel` 有 3,087 行，手機 App 與櫃檯 Web 共用。用 Dart 重寫一份，兩份遲早不一致。
  - spike 的橋接服務約 70 行，以反射依方法名與參數個數找方法，`BackendChannel` 本身沒有修改。
  - 要用一般的 `java -cp` 啟動：用 `mvn exec:java` 啟動時 `DriverManager` 找不到 PostgreSQL 驅動。
  - 還沒驗證：時間型別（`OffsetDateTime`）的參數；同名同參數個數的多載方法。
  - 橋接服務放在 `app/bdd-support/` 的 `bridge` 套件。
- **Alternatives considered**:
  - 用 Dart 重寫資料準備：多一份要維護的程式，而且櫃檯 Web 那條線仍要 Java 版。
  - 讓 Dart 步驟只打正式 API 建資料：很多前置狀態（指定狀態的單、撥後端時鐘）正式 API 做不到，現在就是直接寫資料庫。

## 決策 4：要靠手機系統本身的劇本留在 Appium

- **Decision**: `app/bdd/` 的 Appium ＋ Cucumber-JVM 保留，只跑三類劇本：點系統通知橫幅進 App、重開 App 後仍留著的本機狀態、用系統鍵盤登入的冒煙測試。共 3 個劇本。
- **Rationale**:
  - `integration_test` 跑在 App 行程裡，碰不到行程外的東西：系統通知橫幅、`AppDelegate.swift` 把通知轉給 Dart 的那幾行、行程被關掉後由通知喚起時走的 `getInitialPush`。
  - 推播劇本大多驗的是「點開後停在哪個畫面」，這段可以從 App 收推播的同一條 MethodChannel 送入來驗（spike 過了 15 個）。橫幅到 Dart 的接線每則推播都一樣，留一兩個驗接線就夠。
  - 冷啟動不在這一版：原本「App 沒有執行時」的劇本實際只把 App 退到背景，沒有關掉行程。App 的登入狀態只存在記憶體，行程關掉後由通知打開時是未登入，`push_gateway.dart` 對去處為首頁的推播會直接開出房務首頁的外殼。這是讀程式得出的，沒有在模擬器上重現。要驗冷啟動得先定產品行為，所以這個劇本改名後留在主線，冷啟動另開一版。
  - 劇本以 `@appium` 標籤標示留在這條線，哪 3 個劇本見 `spec.md`。標籤要加進 feature，走 `gherkin-and-dsl` 與 `dsl-refine`。
- **Alternatives considered**:
  - 全部搬到 `integration_test`、不留 Appium：系統通知接線與冷啟動完全沒人測。
  - 用 Patrol 取代這條 Appium 線：沒有試過，見決策 1。

## 決策 5：Dart 步驟直接呼叫 App 內的程式，不經後門的 HTTP

- **Decision**: 主線的 Dart 步驟與 App 在同一個行程，直接呼叫測試後門背後的同一段程式（例如 `ConnectionStatus.instance.setOffline`），推播以 `onPushOpened` 從 `com.athena.tms/push` 這條 MethodChannel 送入。元素用 `find.bySemanticsIdentifier` 找，文字從 semantics label 讀。後門的 HTTP endpoint 留給 Appium 那條線。
- **Rationale**:
  - 保真度與 Appium 線相同：Appium 線的離線也是打後門切 App 內的開關，不是真的斷網；拍照在測試版一樣回固定的測試照片。
  - `Semantics(identifier:)` 的 id 兩條線共用，App 不用為測試加第二套標記。
  - 還沒驗證：前置用的「刪本機偏好後重開 App」改成行程內清偏好再重建畫面（待認領 8 個、推播 2 個劇本用到）；撥裝置時間與強制照片上傳失敗在 Dart 步驟的寫法。
- **Alternatives considered**:
  - Dart 步驟也一律打後門的 HTTP：多繞一層，沒有多驗到任何東西。
  - 以畫面文字找元素：文案一改測試就壞，現有的 id 已經夠用。
