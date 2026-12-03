# 系統分析規劃：員工 App 的驗收測試一次搬到 Flutter integration_test

**Plan Package**: `specs/plans/010-staff-app-integration-test-runner`
**Truth Root**: `specs/truth`
**Truth Delta**: `specs/plans/010-staff-app-integration-test-runner/truth-delta.md`

讀者先讀 `spec.md` 的「為什麼這樣定？」，技術選型讀 `research.md`。下面這些事已經定了，本檔只寫落點與理由：主線用 `integration_test` 加自寫的薄 runner、劇本以 `@appium` 標籤分線、一次搬完、後端資料準備經橋接服務重用 `BackendChannel`、不改 App 的功能（`app/mobile/lib/` 只修搬過去才抓到的三個缺陷，見 `spec.md`）。

本檔回答五個實作問題：程式放在哪裡、主線怎麼一次跑完全部劇本、怎麼在沒有模擬器的情況下檢查步驟有沒有漏、橋接服務怎麼搬進 repo、Appium 線怎麼瘦身。最後列出現況的落差與可能出錯的地方。

`ui/` 不建立：這一版沒有任何畫面改動。`/api-plan` 與 `/data-plan` 不委派：不改 API 與資料模型，`truth-delta.md` 兩段都是 NOOP。

路徑省略前綴時：主線測試是 `app/mobile/integration_test/`，Appium 線是 `app/bdd/src/test/java/com/athena/app/bdd/`，共用後端資料準備是 `app/bdd-support/src/main/java/com/athena/bddsupport/`。

## 專案結構

### 文件結構（本功能）

```text
specs/plans/010-staff-app-integration-test-runner/
├── spec.md
├── research.md
├── plan.md
├── truth-delta.md
├── checklists/requirements.md
├── tasks.md
└── implement-notes.md        （動工後才有：基準、每輪全量結果、發現的產品問題）
```

### 原始碼結構（儲存庫根目錄）

```text
app/mobile/
├── integration_test/
│   ├── bdd_test.dart                 唯一的測試入口，跑全部或指定的 feature
│   ├── features.g.dart               由 tool/embed_features.dart 產生，不進版控
│   ├── support/
│   │   ├── bdd_runner.dart           解析、標籤篩選、步驟比對、每個劇本一個 testWidgets
│   │   ├── step_registry.dart        步驟註冊與「剛好對到一個」的檢查
│   │   ├── world.dart                每個劇本的狀態與重置
│   │   ├── backend.dart              呼叫橋接服務
│   │   ├── app_hooks.dart            撥時間、離線、照片上傳失敗等 App 內開關
│   │   └── finders.dart              依 id 找元素、等待、點擊、讀文字
│   └── steps/
│       ├── common_steps.dart         共用 dsl.md 的句型
│       ├── all_steps.dart            全部步驟的註冊點，入口與步驟比對檢查共用
│       ├── <模組英文名>_steps.dart   十個模組各一支，檔名同 Java 步驟目錄（pool、repair…）
│       ├── <模組英文名>_support.dart 句數多的模組自己的 helper（manager、taskexecution、repair）
│       └── repair_given|when|then_steps.dart  工務單有 76 句，依 Given／When／Then 拆三支，由 repair_steps.dart 彙總
├── test/bdd_dry_run_test.dart        不需要模擬器的步驟比對檢查
├── tool/embed_features.dart
└── run-bdd.sh                        主線的執行腳本

app/bdd-support/
├── src/main/java/com/athena/bddsupport/bridge/SeedBridge.java
└── run-bridge.sh

app/bdd/                              只留 @appium 劇本用到的步驟
├── run-all.sh                        改成只跑 @appium
└── src/test/java/com/athena/app/bdd/
```

**結構決策**: Dart 步驟照 `dsl.md` 的歸屬分檔，一個模組一支，共用句型一支，跟現有 Java 步驟的分法一致，搬的時候一對一。spike 的 `integration_test/spike/` 與兩支 `spike_*_test.dart` 在搬完後刪掉。

## 分析流程規劃

### 系統介面的盤點

本次需求共盤點出 `4` 個系統介面。

1. `主線測試框架`
   - 端點類型：`手機端的測試程式`
   - 主要介面：`bdd_test.dart` 入口、runner 的標籤篩選與步驟比對、`World` 的重置、`run-bdd.sh`
   - 需求原文依據：`spec.md`「劇本怎麼分到兩條線？」「步驟要怎麼對應？」「每個劇本之間怎麼隔開？」

2. `主線的步驟實作`
   - 端點類型：`手機端的測試程式`
   - 主要介面：`specs/truth/features/ios-app/` 的共用 `dsl.md` 與十個模組 `dsl.md`，共 271 列句型
   - 需求原文依據：`spec.md` 情境 1；「主線的步驟驗的內容不能比原本 Java 步驟少」

3. `後端資料準備的橋接服務`
   - 端點類型：`本機的測試輔助服務`
   - 主要介面：`POST /call`（方法名與參數）轉呼叫 `BackendChannel`
   - 需求原文依據：`spec.md`「兩條線的後端資料準備都用同一份 `BackendChannel`」

4. `Appium 線`
   - 端點類型：`從 App 外面操作的測試程式`
   - 主要介面：`app/bdd/` 的執行腳本與 Java 步驟、`@appium` 標籤篩選
   - 需求原文依據：`spec.md` 情境 2、情境 3

### 分析流程的安排

#### Wave 1

- 平行分析介面：
  - `主線測試框架`
  - `後端資料準備的橋接服務`
- 分析重點：
  - 一個入口怎麼跑全部 feature、怎麼只跑一支、怎麼跳過 `@appium`
  - 橋接服務怎麼處理時間型別的參數與同名方法
- 安排理由：步驟實作要靠這兩樣才跑得起來。

#### Wave 2

- 平行分析介面：
  - `主線的步驟實作`
- 分析重點：
  - 271 句各自對到哪支 Java 步驟、移植時哪些做法要換
- 安排理由：依賴 Wave 1 的框架與橋接服務。

#### Wave 3

- 平行分析介面：
  - `Appium 線`
- 分析重點：
  - 3 個 `@appium` 劇本用到哪些 Java 步驟，其餘刪除
- 安排理由：要等主線全綠才能刪舊步驟。

### 委派

- `/technical-research`：四個介面的技術選型，已改 `specs/truth/techstack.md`，研究在 `research.md`。
- `/dsl-refine`：介面 2 與 4 的標籤與 `dsl.md`，已完成，見 `truth-delta.md`。
- `/api-plan`、`/data-plan`、`/ui-plan`：不委派。

## 主線怎麼一次跑完全部劇本？

`flutter test integration_test/` 會把每支測試檔各建置、安裝一次，23 支 feature 各一支檔的話，光建置就比跑劇本久。所以只留一個入口 `bdd_test.dart`，一次建置、一次啟動，在同一個 App 行程裡依序跑完所有劇本。壞處是一個劇本把 App 弄壞會影響後面的劇本，靠每個劇本開始前的重置擋住。

入口用 `--dart-define` 收三個參數：

| 參數 | 用途 | 預設 |
| --- | --- | --- |
| `BDD_FEATURES` | 只跑路徑含這段文字的 feature，逗號分隔 | 全部 |
| `BDD_SCENARIO` | 只跑名稱含這段文字的劇本 | 全部 |
| `BDD_INCLUDE_APPIUM` | 連 `@appium` 的劇本也跑，只給除錯用 | 否 |

runner 從 pickle 的標籤判斷：帶 `@appium` 的劇本不註冊成測試，並在開頭印出跳過了幾個，讓 `spec.md` 情境 2 的「每個劇本剛好跑一次」可以對帳。

每個劇本開始前的重置順序沿用 Appium 線：先讓 App 回到登入頁並清掉行程內狀態，再清後端業務資料、後端時鐘歸位。順序不能反，否則上一個劇本還沒送完的請求會寫進剛清好的資料。除了 spike 已經做的，還要清本機偏好（待認領部門、記住的帳號）與 `app_hooks.dart` 管的所有開關。

失敗訊息要有劇本名稱、失敗的那句中文步驟、預期值與實際值。spike 的 runner 已經做到後兩項，要補上步驟原文。

## 怎麼在沒有模擬器的情況下檢查步驟有沒有漏？

模擬器一次只能給一個人用，271 句步驟不可能每寫一句就上模擬器跑。`test/bdd_dry_run_test.dart` 是一支普通的 `flutter test`：解析全部 feature，對每個沒有 `@appium` 的劇本的每一步，檢查是不是剛好對到一個已註冊的步驟，不執行步驟內容。它在電腦上幾秒跑完，不需要模擬器、後端或橋接服務。

為了讓它讀得到步驟註冊，步驟檔只在函式內用到 `WidgetTester` 與 App，載入時不啟動任何東西。feature 原文它直接從 `specs/truth/features/ios-app/` 讀檔，不依賴 `features.g.dart`。

這支檢查是 Phase 3 每一題的完成條件，也是並行搬遷的前提：多個 agent 可以同時寫不同模組的步驟，只有實際跑劇本時才要排隊用模擬器。

## 橋接服務怎麼搬進 repo？

橋接服務是 `app/bdd-support/` 的 `bridge/SeedBridge.java`，約 110 行，另有 `run-bridge.sh` 用一般的 `java -cp` 啟動（用 `mvn exec:java` 啟動時找不到 PostgreSQL 驅動）。

要補三件 spike 沒做的事：

- **時間型別**：`BackendChannel` 有些方法收 `OffsetDateTime`。JSON 轉參數時要掛上時間模組，Dart 端傳 ISO 字串。
- **同名方法**：spike 只用方法名加參數個數找方法。遇到同名、同個數的多載時要再比參數型別能不能轉，找到不只一個就回錯誤，不要猜。
- **回傳物件**：`CreatedStaff` 這類回傳值 Dart 端要再傳回來當參數（例如 `loginResponse`）。維持現在的做法：整個物件轉成 JSON 回去，傳回來時再轉回物件。

只聽 `127.0.0.1`，沒有驗證，只在跑員工 App 驗收時啟動。它能直接改資料庫，不能在正式環境或共用機器上開。

## 步驟怎麼移植？

每句以 `dsl.md` 那一列為準，Java 步驟當參考實作。Java 步驟裡有三類做法要換：

| Java 步驟的做法 | Dart 步驟的做法 |
| --- | --- |
| 打測試後門的 HTTP（`/clock`、`/offline`、`/upload-fail`、`/offline-queue`、`/drop-write-response`、`/flaky-connection`、`/remembered-account`、`/session`） | 經 `app_hooks.dart` 直接呼叫後門背後的同一段程式；`/session` 與 `/reset` 沿用 spike 的做法 |
| 用 `simctl` 讀寫、刪除本機偏好，再重開 App | 用 `SharedPreferences` 讀寫、刪除，再讓 App 回到剛開的狀態 |
| `simctl push` 加點系統橫幅 | 從 `com.athena.tms/push` 送入 `onPushOpened` |
| 用剪貼簿貼上中文、等鍵盤版面穩定 | `enterText`，不需要這些繞路 |
| XCUITest 的元素類別與 predicate（例如找某個 label 的按鈕） | 用 id 或 semantics label 找；id 給不出來的內容（列的順序、元件收到的資料、沒有 id 的徽章）直接讀元件；Java 步驟繞過 XCUITest 限制的寫法不要照搬 |

每個 Then 仍要查後端權威狀態，Java 步驟查了什麼，Dart 步驟就要查什麼。

## Appium 線怎麼瘦身？

等主線全綠之後才動。只跑 `@appium` 的篩選寫在 runner `RunTruthFeaturesTest`（Cucumber 的 `cucumber.filter.tags`）；runner 的設定會蓋過命令列參數，所以 `run-all.sh` 不重複傳。`run-module.sh` 與 `run-f3.sh` 刪掉，3 個劇本不需要分模組跑。

Java 步驟用 Cucumber 的 dry-run 加「未使用步驟」報表找出沒有被 3 個劇本用到的，連同只被它們用到的 helper 一起刪。`AppiumWorld.java` 裡沒人呼叫的方法跟著刪。`BackendChannel` 不動，櫃檯 Web 還在用。

## 程式現況跟本版差在哪裡、由誰補？

| 現況 | 本版要變成 | 落點 |
| --- | --- | --- |
| spike 有 2 支入口、各跑指定的 feature | 1 支入口跑全部 | `bdd_test.dart` |
| spike 的 runner 不看標籤 | 跳過 `@appium` | `support/bdd_runner.dart` |
| spike 有約 20 句步驟 | 271 句 | `steps/` |
| 沒有不靠模擬器的檢查 | 有 | `test/bdd_dry_run_test.dart` |
| 橋接服務在暫存目錄 | 在 repo | `app/bdd-support/` |
| 沒有主線的執行腳本 | 有，會檢查後端、啟動橋接服務、產生 `features.g.dart`、跑測試 | `app/mobile/run-bdd.sh` |
| Appium 線跑全部劇本 | 只跑 `@appium` | `app/bdd/run-all.sh` |
| Java 步驟 271 個、約 7,900 行 | 只留 3 個劇本用到的 | `app/bdd/` |
| `pubspec.yaml` 已加三個 dev 依賴但沒提交 | 提交 | `app/mobile/pubspec.yaml` |

## 哪裡可能出錯？

- **一個行程跑 262 個劇本，狀態漏清**：某個劇本留下的計時器、輪詢或本機偏好影響後面的劇本，表現是單獨跑會過、全量跑不過。對策是全量連跑三輪，並在 `implement-notes.md` 記下每個只在全量失敗的劇本與原因。
- **搬過去才發現的 App 產品問題**：spike 已經遇到一個（待認領切分類的競態）。步驟可以等載入完成再操作，但不能為了讓劇本過而少驗東西。每個都記進 `implement-notes.md` 交給使用者決定；會讓主線劇本失敗的三個已在這一版修掉，見 `spec.md`。
- **行程內重建畫面驗不到原本要驗的事**：用「刪偏好後重開 App」當前置的 10 個劇本。真的驗不到就加 `@appium` 留在 Appium 線，並回頭改 `spec.md` 的數字與 `truth-delta.md`。
- **Java 步驟靠 XCUITest 特性才成立的斷言**：例如「元素在畫面上但不可見」。移植時回到 `dsl.md` 的「必查」，用 Flutter 的方式達到同一件事。
- **橋接服務與後端版本不一致**：`BackendChannel` 直接寫資料庫，後端資料表改了而橋接服務沒重新編譯就會出錯。`run-bridge.sh` 每次啟動前先編譯。
- **重用已經在跑的橋接服務**：`run-bdd.sh` 發現埠上已有橋接服務就直接用，不會重新編譯。改過 `BackendChannel` 之後要先關掉舊的那一個，否則用到的是舊程式。
