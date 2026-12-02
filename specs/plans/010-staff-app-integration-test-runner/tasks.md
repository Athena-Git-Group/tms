# Tasks: 員工 App 的驗收測試一次搬到 Flutter integration_test

**Plan Package**: `specs/plans/010-staff-app-integration-test-runner`
**Core Inputs**: `spec.md`, `plan.md`, `research.md`, `truth-delta.md`, `specs/truth/techstack.md`, `specs/truth/features/ios-app/**`

本檔照實際動工的順序排，每一段結束都有一個檢查點：

1. Phase 1、2：橋接服務進 repo，主線有一個入口、執行腳本與不靠模擬器的步驟比對檢查。檢查點是「待認領空狀態」3 個劇本經正式入口全過。
2. Phase 3：271 句步驟都有 Dart 實作。檢查點是步驟比對檢查沒有任何漏掉或重複的句子。
3. Phase 4A 至 4J：十個模組逐一在模擬器上變綠。檢查點是每個模組的 feature 全過。
4. Phase 4K：Appium 線只留 3 個 `@appium` 劇本，其餘 Java 步驟刪掉。
5. Phase 4L、5：plan-side 審查、主線全量連跑三輪、清掉 spike。

這一版沒有 `ui/`、不改 API 與資料模型，理由見 `plan.md` 開頭。這一版的「實作程式」是測試程式本身：`app/mobile/lib/` 除了 `spec.md` 列的三個缺陷之外不改，所以各 Feature phase 的 `[BDD-GREEN]` 是讓 Dart 步驟在真的 App 上跑過，不是寫產品碼。

Feature phase 以模組為單位、不是一支 feature 一個 phase：同模組的 feature 共用同一份 `dsl.md` 與同一支步驟檔，拆開會讓同一支檔被多個 phase 同時改。

## Task Binding Contract

- 每個開發任務都對應 `truth-delta.md` 中的 ADD / MODIFY / DELETE / NOOP 語意。
- Phase 1 `Setup` 只做本輪新增技術的基礎建設、技術環境與最後的冒煙測試；不寫 DSL 語意。
- Phase 2 `Foundational` 只建立測試共用元件、入口、helper 與落點骨架。
- Phase 3 `Test Alignment & Implementation` 把本輪用到的每一句 DSL 寫成 Dart 步驟。
- Truth 參照使用 `specs/truth/**` 路徑；plan 參照使用當前 plan package 內相對路徑。
- Feature `Shared Must Read` 除 feature、同模組 DSL、對應 `truth-delta` 列外，還列入回追到的 planner 產物。這一版四個系統介面的 planner 都是 `/technical-research`，產物是 `specs/truth/techstack.md`（truth）與 `research.md`、`plan.md`（plan-side）。
- 程式路徑省略前綴時：主線測試是 `app/mobile/integration_test/`，Java 步驟是 `app/bdd/src/test/java/com/athena/app/bdd/`，共用後端資料準備是 `app/bdd-support/src/main/java/com/athena/bddsupport/`。
- 不改 `app/mobile/lib/`，例外是使用者於 2026-12-02 決定修的三個缺陷（見 `spec.md`「搬過去才抓到的 App 缺陷怎麼處理？」）。其他產品問題記進 `implement-notes.md`，不修。
- 全程不改 `specs/truth/**`。需要改（例如某個劇本得加 `@appium`）時停下那個劇本，回交 `/dsl-refine`。

## 怎麼跑測試？

每一題的驗證都用下面這幾條，不另寫。

- 步驟比對檢查（不需要模擬器、後端）：`cd app/mobile && flutter test test/bdd_dry_run_test.dart`
- 既有的 App 單元測試與分析：`cd app/mobile && flutter test`、`cd app/mobile && flutter analyze`
- 主線（T007 之後才有）：`app/mobile/run-bdd.sh`；只跑一個模組 `app/mobile/run-bdd.sh 待認領`；只跑一支 `app/mobile/run-bdd.sh 待認領/待認領空狀態.feature`
- 主線要先有後端與資料庫：`docker compose up -d`，再 `TMS_DB_URL=jdbc:postgresql://localhost:5433/tms SPRING_PROFILES_ACTIVE=test-support JAVA_HOME="$(/usr/libexec/java_home -v 25)" ./tms/mvnw -q -f tms/pom.xml spring-boot:run`。`tms` 這個資料庫是驗收測試專用，會被清空。
- Appium 線：`UDID=<這台機器的模擬器> app/bdd/run-all.sh`
- 模擬器一次只給一個 agent 用。寫步驟與跑步驟比對檢查可以並行，跑主線與 Appium 線要排隊。

「全綠」都是指「除了 T001 記下的既有失敗之外全綠」。

## Phase 1: Setup

**Goal**: 主線需要的套件、橋接服務與執行腳本就位，冒煙測試證明一個 feature 能經正式入口在模擬器上跑過。

- [X] T001 量改動前的基準
  - Read:
    - `specs/truth/techstack.md` -> 測試與驗證
  - 在任何程式改動之前跑 `cd app/mobile && flutter test` 與 Appium 線全量（`UDID=<模擬器> app/bdd/run-all.sh`，此時還是跑全部劇本），把每個劇本的通過與否、失敗的 feature 檔名與行號、全量花的時間記到 `implement-notes.md`。
  - 不修任何既有失敗。這份清單是之後判斷「搬過去才壞」還是「本來就壞」的依據。

- [X] T002 確認主線的套件
  - Read:
    - `specs/truth/techstack.md` -> 測試與驗證「員工 App BDD techstack」列
    - `research.md` -> 決策 2
  - `app/mobile/pubspec.yaml` 的 dev 依賴有 `cucumber_gherkin`、`cucumber_messages`、`integration_test`（sdk: flutter）；工作目錄裡已經加了，確認版本後保留。
  - `app/mobile/.gitignore` 加上 `integration_test/features.g.dart`。

- [X] T003 橋接服務搬進 `app/bdd-support/`
  - Read:
    - `specs/truth/techstack.md` -> 測試與驗證「員工 App 主線呼叫後端資料準備的橋接服務」列
    - `plan.md` -> 橋接服務怎麼搬進 repo？
    - `research.md` -> 決策 3
    - `app/bdd-support/pom.xml`
  - 新增 `bridge/SeedBridge.java` 與 `app/bdd-support/run-bridge.sh`。spike 版本若還在暫存目錄可以拿來當起點，不在就照 `plan.md` 重寫。
  - 補上時間型別參數、同名方法找到不只一個時回錯誤、只聽 `127.0.0.1`。
  - `run-bridge.sh` 每次啟動前先編譯，用一般的 `java -cp` 啟動。

- [X] T004 冒煙測試
  - Read:
    - `specs/truth/techstack.md` -> 測試與驗證
  - 後端、橋接服務、模擬器開好後，用 spike 現有的 `spike_pool_empty_test.dart` 跑「待認領空狀態」，3 個劇本全過。
  - 只證明搬進 repo 的橋接服務可用；不整理 spike 的程式。

## Phase 2: Foundational

**Goal**: 主線有正式的入口、runner、共用元件與執行腳本；步驟比對檢查可以在沒有模擬器的情況下指出哪些句子還沒有步驟。

- [X] T005 建立 runner 與步驟註冊
  - Read:
    - `plan.md` -> 主線怎麼一次跑完全部劇本？
    - `app/mobile/integration_test/spike/bdd_runner.dart`
  - 只做：`support/bdd_runner.dart` 與 `support/step_registry.dart`。解析 feature、跳過 `@appium` 並印出跳過幾個、`BDD_FEATURES`／`BDD_SCENARIO`／`BDD_INCLUDE_APPIUM` 三個參數、步驟剛好對到一個的檢查、失敗訊息帶劇本名稱與中文步驟原文。
  - 不做：不寫任何句型的步驟。

- [X] T006 建立步驟比對檢查
  - Read:
    - `plan.md` -> 怎麼在沒有模擬器的情況下檢查步驟有沒有漏？
  - 只做：`app/mobile/test/bdd_dry_run_test.dart`，直接讀 `specs/truth/features/ios-app/` 的 feature，列出每個沒有 `@appium` 的劇本裡對不到或對到兩個步驟的句子。另外斷言劇本總數、`@appium` 劇本數與 `spec.md` 的數字一致（265、3）。
  - 不做：不執行步驟內容。此時這支測試會失敗並列出全部句子，這是預期的。

- [X] T007 建立入口與執行腳本
  - Read:
    - `plan.md` -> 專案結構、主線怎麼一次跑完全部劇本？
    - `app/bdd/lib/env.sh`、`app/bdd/run-all.sh`
    - `app/mobile/tool/embed_features.dart`
  - 只做：`bdd_test.dart` 入口；`app/mobile/run-bdd.sh` 依序檢查後端、啟動橋接服務、開模擬器、產生 `features.g.dart`、跑測試、結束時關掉自己啟動的東西，並印出通過數、失敗數、跳過的 `@appium` 數與花的時間。
  - 不做：不改 `app/bdd/` 的腳本。

- [X] T008 建立 World 與重置
  - Read:
    - `plan.md` -> 主線怎麼一次跑完全部劇本？
    - `app/mobile/integration_test/spike/world.dart`
    - `app/bdd/src/test/java/com/athena/app/bdd/AppiumWorld.java` -> `before()`、`resetAppState()`、`ensureLoggedInAs`、`ensureOn*`
    - `app/mobile/lib/core/test_backdoor.dart` -> `POST /reset`
  - 只做：`support/world.dart`、`support/backend.dart`、`support/finders.dart`。每個劇本開始前的重置（App 回登入頁、清行程內狀態、清本機偏好、清後端業務資料、後端時鐘歸位），以某位員工登入、前往首頁／待認領／任務頁的共用動作，依 id 找元素、等待、點擊、讀文字。
  - 不做：不寫任何句型的步驟；不用 `pumpAndSettle`；不呼叫 `main()`。

- [X] T009 建立 App 內開關的共用入口
  - Read:
    - `plan.md` -> 步驟怎麼移植？
    - `app/mobile/lib/core/test_backdoor.dart` -> 全部 `case`
  - 只做：`support/app_hooks.dart`，把撥時間、離線、照片上傳失敗、離線佇列筆數、回應遺失、連線不穩、記住的帳號、讀寫刪本機偏好、送入推播各包成一個函式，直接呼叫後門背後的同一段程式。重置時全部歸位。
  - 不做：不改 `app/mobile/lib/`；不決定哪一句步驟用哪個開關。

- [X] T010 建立步驟檔骨架
  - Read:
    - `plan.md` -> 專案結構
  - 只做：`steps/common_steps.dart` 與十支模組步驟檔的空殼（檔名用對應 Java 步驟目錄的英文名：`pool`、`system`、`push`、`account`、`today`、`ask`、`handover`、`taskexecution`、`manager`、`repair`，各加 `_steps.dart`），各有一個註冊函式；`bdd_test.dart` 與 `bdd_dry_run_test.dart` 都載入全部十一支。
  - 不做：不搬 spike 的步驟（Phase 3 逐句搬）。

## Phase 3: Test Alignment & Implementation

**Goal**: `specs/truth/features/ios-app/` 的每一句 DSL 都有 Dart 步驟。這一版 `truth-delta.md` 的 `/dsl-refine` 列改的是標籤、欄名、權威位置與「怎麼做」的寫法，沒有既有的 Dart 步驟要對齊，所以每一句都是「本輪 Feature 用到、尚無 stepdef 的句」，標 `[BDD-RED]`。不寫產品行為。

**DSL 參照**:
- 每一句只屬於一個權威 `dsl.md`：同模組 `specs/truth/features/ios-app/{模組}/dsl.md`，或介面根 `specs/truth/features/ios-app/dsl.md`。不得掃其他模組。
- 下面依權威 `dsl.md` 分組，每組標明檔案。
- 讀法：用 task title 的句型對到該檔那一列，以「App 實作語意」當作測試程式碼語意。Given / When 讀 `怎麼做`、`權威狀態落地`、`回寫`；Then 讀 `必查`。該列分開寫「主線」與「`@appium` 劇本」時，只做「主線」。
- 語意以 `dsl.md` 那一列為準。Java 步驟是參考實作，用來看它查了哪些後端狀態、等了什麼；不得因為 Java 步驟少查就跟著少查，也不得照搬繞過 XCUITest 限制的寫法（見 `plan.md`「步驟怎麼移植？」）。

**Markers**:
- `[BDD-RED]`：本輪 Feature 用到、尚無 stepdef 的句。依 `dsl.md` 該列寫出 Dart 步驟。完成時步驟比對檢查不再列出這一句，失敗只能是 assertion 或產品行為，不能是找不到步驟。
- 只動測試層，不改 `app/mobile/lib/`。
- 本輪沒有 `[BDD-ALIGN]`。`[BDD-REMOVE]` 只有一句，在 Phase 4K 之前不動 Java 步驟。

**Shared Must Read**:
- 各組標明的 `dsl.md`
- `truth-delta.md` -> `/dsl-refine` 全部列
- `plan.md` -> 步驟怎麼移植？
- `app/mobile/integration_test/support/` 全部檔案
- `app/mobile/integration_test/spike/` -> 已經寫過的約 20 句可以直接搬
- 各組標明的 Java 步驟目錄

**Boundary**:
- 一條 DSL 一個 task。
- 只改該句所在的步驟檔與它直接依賴的 `support/` helper。
- 不改 `app/mobile/lib/`、不改 `specs/truth/**`、不改 Java 步驟。
- 橋接服務缺 `BackendChannel` 沒有的資料準備時，在 `BackendChannel` 加方法，不在 Dart 端直接連資料庫。
- review 啟動 subagent；步驟比對檢查不得再列出任何句子，並逐模組抽查 Dart 步驟查的後端狀態不少於 Java 步驟。有 issues 就修正再 review，直到沒有任何問題。通過前不解鎖 Phase 4。

**Parallel Hint**:
- 十一組各派一個獨立 subagent，一組一支步驟檔，互不改對方的檔：共用 T011–T034、待認領 T035–T055、系統層 T056–T062、推播 T063–T076、帳號與登入 T077–T095、今日進度 T096–T098、查一下 T099–T108、房間交辦 T109–T115、任務執行 T116–T163、主管工作台 T164–T205、工務單 T206–T281。共用組先做，其他組的 Given 多半依賴它。
- 各組只用步驟比對檢查驗證，不用模擬器。T282 等全部回來再啟動 subagent 來 review。

### 共用：`specs/truth/features/ios-app/dsl.md` -> `steps/common_steps.dart`

Java 參考：`steps/common/（搬過位置的句子在 pool/、manager/、repair/）`

- [X] T011 [P] [BDD-RED] `Given: 飯店有以下員工：`
- [X] T012 [P] [BDD-RED] `Given: "{員工}" 名下有以下任務：`
- [X] T013 [P] [BDD-RED] `Given: 已有以下工務單：`
- [X] T014 [P] [BDD-RED] `Given: 現在時間是 "{時刻}"`
- [X] T015 [P] [BDD-RED] `Given: 手機目前離線`
- [X] T016 [P] [BDD-RED] `Given: "{員工}" 上次在待認領停在 "{部門}"`
- [X] T017 [P] [BDD-RED] `Given: 房務待認領有以下任務：`
- [X] T018 [P] [BDD-RED] `Given: "{員工}" 已在 App 打開待認領`
- [X] T019 [P] [BDD-RED] `When: "{員工}" 在 App 打開首頁`
- [X] T020 [P] [BDD-RED] `When: "{員工}" 在 App 開始 "{任務}"`
- [X] T021 [P] [BDD-RED] `When: "{員工}" 在 App 打開 "{任務}" 的任務頁`
- [X] T022 [P] [BDD-RED] `When: "{員工}" 在 App 完成 "{任務}"`
- [X] T023 [P] [BDD-RED] `When: "{員工}" 的手機恢復連線`
- [X] T024 [P] [BDD-RED] `When: "{工務}" 在 App 認領 "{單號}"`
- [X] T025 [P] [BDD-RED] `Then: 畫面提示 "{提示}"`
- [X] T026 [P] [BDD-RED] `Then: "{任務}" 在 App 顯示為 "{狀態}"`
- [X] T027 [P] [BDD-RED] `Then: 這次操作沒有留在手機上等補送`
- [X] T028 [P] [BDD-RED] `Then: 後端沒有對 "{員工}" 送出任何推播`
- [X] T029 [P] [BDD-RED] `Then: 後端已對 "{員工}" 送出推播 "{標題}"`
- [X] T030 [P] [BDD-RED] `Then: 後端 "{房號}" 的房況為 "{房況}"`
- [X] T031 [P] [BDD-RED] `Then: 畫面回到 "{清單}"，"{單}" 不在清單上`
- [X] T032 [P] [BDD-RED] `Then: 畫面顯示 "這張單已被處理"，並回到 "{清單}"，"{單}" 不在清單上`
- [X] T033 [P] [BDD-RED] `Then: 「我名下的單」依序列出 {房號清單}，卡片與房務首頁的任務卡一致`
- [X] T034 [P] [BDD-RED] `Then: 「我名下的單」列出 "{單號}"，卡片與工務首頁的工務單卡一致`

### 待認領：`specs/truth/features/ios-app/待認領/dsl.md` -> `steps/pool_steps.dart`

Java 參考：`steps/pool/`

- [X] T035 [P] [BDD-RED] `Given: "{員工}" 已停用`
- [X] T036 [P] [BDD-RED] `Given: "{主管}" 第一次在這台手機打開待認領`
- [X] T037 [P] [BDD-RED] `When: "{員工}" 在 App 打開待認領`
- [X] T038 [P] [BDD-RED] `When: "{員工}" 在 App 打開房務待認領`
- [X] T039 [P] [BDD-RED] `When: "{主管}" 在待認領切到 "{部門}"`
- [X] T040 [P] [BDD-RED] `When: "{員工}" 點選待認領分類 "{類別}"`
- [X] T041 [P] [BDD-RED] `When: "{員工}" 點待認領空狀態的動作鈕`
- [X] T042 [P] [BDD-RED] `When: "{員工}" 在 App 認領房務待認領的 "{任務}"`
- [X] T043 [P] [BDD-RED] `Then: 待認領列表依序為 {房號清單}`
- [X] T044 [P] [BDD-RED] `Then: 待認領目前的部門為 "{部門}"`
- [X] T045 [P] [BDD-RED] `Then: "{任務}" 的單卡沒有搶單鈕`
- [X] T046 [P] [BDD-RED] `Then: "{任務}" 的單卡有搶單鈕`
- [X] T047 [P] [BDD-RED] `Then: 待認領列表中標示同樓層的單為 {房號清單}`
- [X] T048 [P] [BDD-RED] `Then: "{任務}" 的單卡顯示以下資訊：`
- [X] T049 [P] [BDD-RED] `Then: "{任務}" 的單卡位置顯示 "公共區域"`
- [X] T050 [P] [BDD-RED] `Then: 待認領分類標籤顯示如下：`
- [X] T051 [P] [BDD-RED] `Then: 待認領顯示空狀態 "{文案}"`
- [X] T052 [P] [BDD-RED] `Then: 待認領空狀態顯示標題 "{標題}" 與說明 "{說明}"`
- [X] T053 [P] [BDD-RED] `Then: 待認領空狀態的動作鈕是 "{文字}"`
- [X] T054 [P] [BDD-RED] `Then: 待認領空狀態沒有動作鈕`
- [X] T055 [P] [BDD-RED] `Then: "{任務}" 的單卡標示為 "{標籤}"`

### 系統層：`specs/truth/features/ios-app/系統層/dsl.md` -> `steps/system_steps.dart`

Java 參考：`steps/system/`

- [X] T056 [P] [BDD-RED] `Given: "{員工}" 已在 App 登入，停在首頁`
- [X] T057 [P] [BDD-RED] `Given: "{員工}" 在離線時嘗試過 "{動作}" 並被擋下`
- [X] T058 [P] [BDD-RED] `Given: "{員工}" 的連線目前不穩定`
- [X] T059 [P] [BDD-RED] `When: "{員工}" 在 App 離線時嘗試 "{動作}"`
- [X] T060 [P] [BDD-RED] `Then: "{任務}" 的完成已保存在手機，畫面標示待同步`
- [X] T061 [P] [BDD-RED] `Then: 離線列顯示 "{文案}" 與待同步筆數 {筆數}`
- [X] T062 [P] [BDD-RED] `Then: 連線異常列顯示 "{文案}"`

### 推播：`specs/truth/features/ios-app/推播/dsl.md` -> `steps/push_steps.dart`

Java 參考：`steps/push/`

- [X] T063 [P] [BDD-RED] `Given: "{員工}" 收到一則推播 "{標題}"，去處為 "{去處}"`
- [X] T064 [P] [BDD-RED] `Given: "{員工}" 的通知中心已有以下通知：`
- [X] T065 [P] [BDD-RED] `Given: "{員工}" 已在 App 打開通知中心`
- [X] T066 [P] [BDD-RED] `When: "{員工}" 點開這則推播`
- [X] T067 [P] [BDD-RED] `When: "{員工}" 在 App 打開通知中心`
- [X] T068 [P] [BDD-RED] `When: "{員工}" 在通知中心點選 "{標題}"`
- [X] T069 [P] [BDD-RED] `When: "{員工}" 在通知中心點「全部標為已讀」`
- [X] T070 [P] [BDD-RED] `Then: App 停在 "{畫面}"`
- [X] T071 [P] [BDD-RED] `Then: 任務頁提示可以恢復 "{任務}"`
- [X] T072 [P] [BDD-RED] `Then: 通知中心「{分組}」分組依序包含 {標題清單}`
- [X] T073 [P] [BDD-RED] `Then: "{標題}" 的通知顯示未讀藍點`
- [X] T074 [P] [BDD-RED] `Then: "{標題}" 的通知沒有未讀藍點`
- [X] T075 [P] [BDD-RED] `Then: 通知中心沒有「全部標為已讀」`
- [X] T076 [P] [BDD-RED] `Then: 通知中心顯示空狀態 "{文案}"`

### 帳號與登入：`specs/truth/features/ios-app/帳號與登入/dsl.md` -> `steps/account_steps.dart`

Java 參考：`steps/account/`

- [X] T077 [P] [BDD-RED] `Given: 這支手機已記住 "{員工}" 的帳號`
- [X] T078 [P] [BDD-RED] `Given: 這支手機是共用手機，沒有記住任何帳號`
- [X] T079 [P] [BDD-RED] `Given: "{員工}" 的員工編號密碼為 "{員工編號}" / "{密碼}"`
- [X] T080 [P] [BDD-RED] `Given: "{員工}" 已在 App 登入，目前手機離線`
- [X] T081 [P] [BDD-RED] `Given: "{員工}" 已在 App 登入，名下有進行中的任務 "{任務}"`
- [X] T082 [P] [BDD-RED] `Given: "{員工}" 已用臨時密碼登入，正在強制改密畫面`
- [X] T083 [P] [BDD-RED] `Given: "{員工}" 已連續輸入錯誤密碼 {次數} 次`
- [X] T084 [P] [BDD-RED] `Given: "{員工}" 的帳號是臨時密碼`
- [X] T085 [P] [BDD-RED] `When: "{員工}" 在記住帳號畫面輸入密碼 "{密碼}" 並登入`
- [X] T086 [P] [BDD-RED] `When: "{員工}" 在共用手機畫面輸入員工編號 "{員工編號}" 密碼 "{密碼}" 並登入`
- [X] T087 [P] [BDD-RED] `When: "{員工}" 設定新密碼 "{新密碼}" 並確認`
- [X] T088 [P] [BDD-RED] `When: "{員工}" 在「我的」點登出`
- [X] T089 [P] [BDD-RED] `Then: 登入畫面顯示 "{員工}" 的身分卡，只有密碼欄位`
- [X] T090 [P] [BDD-RED] `Then: 登入畫面顯示員工編號與密碼兩個欄位`
- [X] T091 [P] [BDD-RED] `Then: 登入畫面顯示錯誤 "{提示}"`
- [X] T092 [P] [BDD-RED] `Then: 登入畫面顯示帳號已鎖定，剩餘 {分鐘} 分鐘`
- [X] T093 [P] [BDD-RED] `Then: App 進入強制改密畫面，完成前無法使用其他畫面`
- [X] T094 [P] [BDD-RED] `Then: "{員工}" 登入成功，進入 "{首頁}"`
- [X] T095 [P] [BDD-RED] `Then: App 顯示登出被攔住，原因為 "{原因}"`

### 今日進度：`specs/truth/features/ios-app/今日進度/dsl.md` -> `steps/today_steps.dart`

Java 參考：`steps/today/`

- [X] T096 [P] [BDD-RED] `Then: 首頁的今日進度顯示如下：`
- [X] T097 [P] [BDD-RED] `Then: 首頁任務列中待開始的單依序為 {房號清單}`
- [X] T098 [P] [BDD-RED] `Then: 首頁空狀態顯示標題 "{標題}"、說明 "{說明}"`

### 查一下：`specs/truth/features/ios-app/查一下/dsl.md` -> `steps/ask_steps.dart`

Java 參考：`steps/ask/`

- [X] T099 [P] [BDD-RED] `Given: 後端 "{房號}" 的房間記錄有 {記錄}`
- [X] T100 [P] [BDD-RED] `Given: "{員工}" 在 "{任務}" 剛跳過 SOP 項 "{項目}"`
- [X] T101 [P] [BDD-RED] `Given: "{員工}" 已在 "{任務}" 的任務頁打開查一下`
- [X] T102 [P] [BDD-RED] `When: "{員工}" 在 "{任務}" 的任務頁打開查一下`
- [X] T103 [P] [BDD-RED] `When: "{員工}" 點選推薦問題 "{問題}"`
- [X] T104 [P] [BDD-RED] `Then: 查一下畫面的推薦問題依序為：`
- [X] T105 [P] [BDD-RED] `Then: 查一下畫面顯示回答 "{回答}"`
- [X] T106 [P] [BDD-RED] `Then: 回答下方的出處卡如下：`
- [X] T107 [P] [BDD-RED] `Then: 查一下畫面顯示 "{訊息}"，沒有任何回答內容`
- [X] T108 [P] [BDD-RED] `Then: 查一下畫面提供問主管按鈕`

### 房間交辦：`specs/truth/features/ios-app/房間交辦/dsl.md` -> `steps/handover_steps.dart`

Java 參考：`steps/handover/`

- [X] T109 [P] [BDD-RED] `Given: "{員工}" {時刻} 凍結的交班單中 "{房號}" 的項目為 "{內容}"`
- [X] T110 [P] [BDD-RED] `Given: 後端的 "{房號}" 是 "{原負責人}" 清完後被判定 "{項目}" 不合格、因原負責人下班改由 "{接手人}" 接手的單`
- [X] T111 [P] [BDD-RED] `Then: 交辦區顯示以下項目：`
- [X] T112 [P] [BDD-RED] `Then: 交辦區的未讀標示為 "{可見狀態}"`
- [X] T113 [P] [BDD-RED] `Then: 任務頁的退回資訊逐欄顯示如下：`
- [X] T114 [P] [BDD-RED] `Then: 任務頁的退回資訊顯示操作提示內文`
- [X] T115 [P] [BDD-RED] `Then: 交辦區沒有主管交代`

### 任務執行：`specs/truth/features/ios-app/任務執行/dsl.md` -> `steps/taskexecution_steps.dart`

Java 參考：`steps/taskexecution/`

- [X] T116 [P] [BDD-RED] `Given: "{任務}" 已中斷 {分鐘} 分鐘`
- [X] T117 [P] [BDD-RED] `Given: "{員工}" 已在離線時完成 "{任務}"，這一筆還押在手機上`
- [X] T118 [P] [BDD-RED] `Given: "{員工}" 剛在 App 完成 "{任務}"，完成畫面停在畫面上`
- [X] T119 [P] [BDD-RED] `Given: 飯店關閉了完成慶祝的氣氛呈現`
- [X] T120 [P] [BDD-RED] `Given: "{員工}" 已在 App 跳過 "{任務}" 的 SOP 項 "{項目}"`
- [X] T121 [P] [BDD-RED] `Given: "{員工}" 已在 App 打開 "{任務}" 的任務頁`
- [X] T122 [P] [BDD-RED] `Given: "{任務}" 剛被主管改派給別人，"{員工}" 的畫面還沒更新`
- [X] T123 [P] [BDD-RED] `Given: "{任務}" 剛被主管作廢，"{員工}" 的畫面還沒更新`
- [X] T124 [P] [BDD-RED] `When: "{員工}" 在 App 跳過 "{任務}" 的 SOP 項 "{項目}"`
- [X] T125 [P] [BDD-RED] `When: "{員工}" 在 App 恢復 "{任務}"`
- [X] T126 [P] [BDD-RED] `When: "{員工}" 在 App 從完成畫面前往下一步`
- [X] T127 [P] [BDD-RED] `When: "{員工}" 在 App 從完成畫面回到首頁`
- [X] T128 [P] [BDD-RED] `When: 過了 {分鐘} 分鐘`
- [X] T129 [P] [BDD-RED] `When: "{員工}" 在 App 為 "{任務}" 選擇延後原因 "{原因}" 並確認`
- [X] T130 [P] [BDD-RED] `When: "{員工}" 在 App 為 "{任務}" 選擇中斷原因 "{原因}" 並確認`
- [X] T131 [P] [BDD-RED] `When: "{員工}" 在 App 為 "{任務}" 的中斷面板選「需要工務協助」`
- [X] T132 [P] [BDD-RED] `When: "{員工}" 在 App 為 "{任務}" 選擇延後原因「其他原因」，填入 "{說明}" 並確認`
- [X] T133 [P] [BDD-RED] `When: "{員工}" 在 App 為 "{任務}" 的延後面板選「其他原因」並輸入 {字數} 字的說明`
- [X] T134 [P] [BDD-RED] `When: "{員工}" 在待認領點開 "{任務}" 的單卡`
- [X] T135 [P] [BDD-RED] `Then: 任務頁顯示已做 {分鐘} 分鐘，且計時正在走`
- [X] T136 [P] [BDD-RED] `Then: "{任務}" 的面板換成工務單表單，原任務還沒有被中斷`
- [X] T137 [P] [BDD-RED] `Then: 任務頁不再顯示停住原因`
- [X] T138 [P] [BDD-RED] `Then: 任務頁顯示已做 {分鐘} 分鐘，且計時沒有在走`
- [X] T139 [P] [BDD-RED] `Then: 完成被擋下，畫面顯示後端拒絕的原因`
- [X] T140 [P] [BDD-RED] `Then: 任務頁顯示打掃步驟條，目前停在 "{步驟}"`
- [X] T141 [P] [BDD-RED] `Then: 任務頁顯示備品步驟條，目前停在 "{步驟}"`
- [X] T142 [P] [BDD-RED] `Then: 任務頁的步驟條還沒有目前步驟，標示 "待認領"`
- [X] T143 [P] [BDD-RED] `Then: 任務頁只顯示一個主按鈕，文字為 "{按鈕文字}"`
- [X] T144 [P] [BDD-RED] `Then: "{任務}" 的 SOP 進度顯示 "{關鍵字}"`
- [X] T145 [P] [BDD-RED] `Then: 任務頁顯示 "{超時文字}"`
- [X] T146 [P] [BDD-RED] `Then: 完成畫面顯示這次用時 {分鐘} 分、當初預估 {分鐘2} 分`
- [X] T147 [P] [BDD-RED] `Then: 完成畫面只顯示這次用時 {分鐘} 分`
- [X] T148 [P] [BDD-RED] `Then: 完成畫面的標題帶出房號 "{房號}"`
- [X] T149 [P] [BDD-RED] `Then: 完成畫面說明 "{說明}"`
- [X] T150 [P] [BDD-RED] `Then: 完成畫面的下一步指向 "{房號}"`
- [X] T151 [P] [BDD-RED] `Then: 完成畫面提示今天排定的房都清完了，下一步是去待認領`
- [X] T152 [P] [BDD-RED] `Then: 完成畫面顯示今日進度為第 {單數} 單`
- [X] T153 [P] [BDD-RED] `Then: 完成畫面不顯示今日進度`
- [X] T154 [P] [BDD-RED] `Then: 完成畫面說明這一筆還沒送出`
- [X] T155 [P] [BDD-RED] `Then: 完成畫面蓋在 "{任務}" 的任務頁上`
- [X] T156 [P] [BDD-RED] `Then: 完成畫面不出現慶祝的氣氛`
- [X] T157 [P] [BDD-RED] `Then: 完成畫面底部有回到首頁的出口，且它不是最強調的動作`
- [X] T158 [P] [BDD-RED] `Then: 畫面停在 "{任務}" 的任務頁`
- [X] T159 [P] [BDD-RED] `Then: 畫面停在待認領`
- [X] T160 [P] [BDD-RED] `Then: 畫面停在首頁`
- [X] T161 [P] [BDD-RED] `Then: 任務頁顯示停住原因 "{原因}"`
- [X] T162 [P] [BDD-RED] `Then: 延後面板的送出鈕為 "{按鈕狀態}"`
- [X] T163 [P] [BDD-RED] `Then: 延後面板顯示字數 "{字數文字}"`

### 主管工作台：`specs/truth/features/ios-app/主管工作台/dsl.md` -> `steps/manager_steps.dart`

Java 參考：`steps/manager/`

- [X] T164 [P] [BDD-RED] `Given: "{主管}" 已在 App 打開主管首頁`
- [X] T165 [P] [BDD-RED] `Given: "{主管}" 已在 App 打開 "{清單}"`
- [X] T166 [P] [BDD-RED] `Given: 飯店目前設定的查房項目如下：`
- [X] T167 [P] [BDD-RED] `Given: 飯店設定允許主管查自己清的房為 "{開關}"`
- [X] T168 [P] [BDD-RED] `Given: 飯店目前沒有任何啟用的查房項目`
- [X] T169 [P] [BDD-RED] `Given: "{主管}" 已從待查房清單打開 "{任務}"，還沒判任何一項`
- [X] T170 [P] [BDD-RED] `Given: "{主管}" 已從待查房清單打開 "{任務}"，判定如下：`
- [X] T171 [P] [BDD-RED] `Given: 飯店在 "{主管}" 送出前新增了查房項目 "{項目}"`
- [X] T172 [P] [BDD-RED] `Given: "{任務}" 剛被 "{另一位主管}" 查完，"{主管}" 的畫面還沒更新`
- [X] T173 [P] [BDD-RED] `Given: "{主管}" 剛送出 "{任務}" 的查房，結果畫面停在畫面上`
- [X] T174 [P] [BDD-RED] `When: "{主管}" 在主管首頁點 "{格}"`
- [X] T175 [P] [BDD-RED] `When: "{主管}" 從待查房清單打開 "{任務}"`
- [X] T176 [P] [BDD-RED] `When: "{主管}" 把 "{項目}" 判 "{判定}"`
- [X] T177 [P] [BDD-RED] `When: "{主管}" 把以下項目判定後送出：`
- [X] T178 [P] [BDD-RED] `When: "{主管}" 送出查房`
- [X] T179 [P] [BDD-RED] `When: "{主管}" 從結果畫面回到待查房清單`
- [X] T180 [P] [BDD-RED] `When: "{主管}" 在「我名下的單」點 "{單號}"`
- [X] T181 [P] [BDD-RED] `Then: 首頁的格子依序顯示：`
- [X] T182 [P] [BDD-RED] `Then: 首頁只有待驗收一格，數字為 {數字}`
- [X] T183 [P] [BDD-RED] `Then: 首頁沒有待查房格，也沒有任何進待查房清單的入口`
- [X] T184 [P] [BDD-RED] `Then: "{格}" 格顯示 {數字}`
- [X] T185 [P] [BDD-RED] `Then: 清單依序為 {清單}`
- [X] T186 [P] [BDD-RED] `Then: 清單上沒有 "{單}"`
- [X] T187 [P] [BDD-RED] `Then: "{單}" 那一列標出日期 "{日期}" 與時刻 "{時刻}"`
- [X] T188 [P] [BDD-RED] `Then: "{單}" 那一列只顯示時刻 "{時刻}"`
- [X] T189 [P] [BDD-RED] `Then: 每一列都看得到房號與內容`
- [X] T190 [P] [BDD-RED] `Then: 每一列都看得到工務單號與完修結果`
- [X] T191 [P] [BDD-RED] `Then: "{單號}" 那一列標示 "{標籤}"`
- [X] T192 [P] [BDD-RED] `Then: 清單說明目前沒有等他處理的單，畫面不是空白`
- [X] T193 [P] [BDD-RED] `Then: 主管首頁沒有問候列與今日進度`
- [X] T194 [P] [BDD-RED] `Then: App 開啟 "{單號}" 的工務單詳情，底部動作與工務員工相同`
- [X] T195 [P] [BDD-RED] `Then: 「我名下的單」說明目前沒有名下的單`
- [X] T196 [P] [BDD-RED] `Then: 首頁沒有主管的格子`
- [X] T197 [P] [BDD-RED] `Then: 底部分頁依序是 {分頁清單}`
- [X] T198 [P] [BDD-RED] `Then: 查房畫面列出以下項目，每一項都還沒判：`
- [X] T199 [P] [BDD-RED] `Then: 查房送出鈕為 "{按鈕狀態}"`
- [X] T200 [P] [BDD-RED] `Then: 查房畫面沒有備註欄`
- [X] T201 [P] [BDD-RED] `Then: 查房畫面說明目前沒有查房項目，送出即視為全部通過`
- [X] T202 [P] [BDD-RED] `Then: 查房結果畫面說明 "{任務}" 查房通過、已結案`
- [X] T203 [P] [BDD-RED] `Then: 查房結果畫面說明 "{任務}" 退回重做，回到 "{員工}" 名下，不合格項為 "{項目}"`
- [X] T204 [P] [BDD-RED] `Then: 查房結果畫面說明 "{任務}" 退回重做，"{員工}" 已下班，回到房務待認領`
- [X] T205 [P] [BDD-RED] `Then: 查房畫面重新載入以下項目並清空判定：`

### 工務單：`specs/truth/features/ios-app/工務單/dsl.md` -> `steps/repair_steps.dart`

Java 參考：`steps/repair/`

- [X] T206 [P] [BDD-RED] `Given: 裝置時間是 "{日期時刻}"`
- [X] T207 [P] [BDD-RED] `Given: "{員工}" 在 "{任務}" 的報修畫面選了類別 "{類別}"，附了 {張數} 張照片`
- [X] T208 [P] [BDD-RED] `Given: 第 {序號} 張照片的上傳會失敗`
- [X] T209 [P] [BDD-RED] `Given: "{員工}" 的手機有 {張數} 張待送出的 {房號} 冷氣工務單`
- [X] T210 [P] [BDD-RED] `Given: 恢復連線後的前 {次數} 次送出會因網路不穩而重送`
- [X] T211 [P] [BDD-RED] `Given: 後端已有 "{報修人}" 報的 "{房號}" 冷氣工務單 "{單號}"，狀態為 "{狀態}"`
- [X] T212 [P] [BDD-RED] `Given: "{房號}" 今天是 VIP 房，住客 "{時刻}" 入住`
- [X] T213 [P] [BDD-RED] `Given: "{主管}" 已將 "{單號}" 降級為一般件，原因為 "{原因}"`
- [X] T214 [P] [BDD-RED] `Given: "{工務}" 手上有 {張數} 張維修中的工務單，今天已完修 {已完修張數} 張，其中 {急件數} 張是急件`
- [X] T215 [P] [BDD-RED] `Given: "{工務}" 已在 App 打開工務待認領`
- [X] T216 [P] [BDD-RED] `Given: "{員工}" 已在 App 打開 "{單號}" 的工務單詳情`
- [X] T217 [P] [BDD-RED] `Given: "{單號}" 剛被 "{主管}" 驗收，"{員工}" 的畫面還沒更新`
- [X] T218 [P] [BDD-RED] `Given: "{單號}" 剛被 "{主管}" 以原因 "{原因}" 判定驗收不通過，"{員工}" 的畫面還沒更新`
- [X] T219 [P] [BDD-RED] `Given: "{工務}" 今天的班已經結束`
- [X] T220 [P] [BDD-RED] `Given: "{主管}" 剛送出 "{單號}" 的驗收不通過，結果卡停在畫面上`
- [X] T221 [P] [BDD-RED] `Given: "{員工}" 已搶先認領 "{單號}"`
- [X] T222 [P] [BDD-RED] `When: "{員工}" 在 "{任務}" 的報修畫面拍 {張數} 張照片`
- [X] T223 [P] [BDD-RED] `When: "{員工}" 送出工務單`
- [X] T224 [P] [BDD-RED] `When: "{員工}" 在 "{任務}" 的報修畫面選擇類別 "{類別}"`
- [X] T225 [P] [BDD-RED] `When: "{員工}" 在 App 打開 "{單號}" 的工務單詳情`
- [X] T226 [P] [BDD-RED] `When: "{工務}" 在 App 打開工務首頁`
- [X] T227 [P] [BDD-RED] `When: "{工務}" 在 App 打開工務待認領`
- [X] T228 [P] [BDD-RED] `When: "{工務}" 點選工務待認領分類 "{來源}"`
- [X] T229 [P] [BDD-RED] `When: "{工務}" 在工務單詳情點「放回待認領」`
- [X] T230 [P] [BDD-RED] `When: "{工務}" 在工務單詳情完修，回報結果 "{結果}"，附 {張數} 張照片`
- [X] T231 [P] [BDD-RED] `When: "{工務}" 在工務單詳情打開完修回報，選結果 "{結果}"，附 {張數} 張照片`
- [X] T232 [P] [BDD-RED] `When: "{主管}" 在工務單詳情按通過`
- [X] T233 [P] [BDD-RED] `When: "{主管}" 在工務單詳情按不通過，寫下原因 "{原因}" 並送出`
- [X] T234 [P] [BDD-RED] `When: "{主管}" 在工務單詳情打開不通過面板，不寫原因`
- [X] T235 [P] [BDD-RED] `When: "{主管}" 從驗收結果卡回到待驗收清單`
- [X] T236 [P] [BDD-RED] `When: "{工務}" 在工務首頁點「開工單」，填寫以下資訊並送出：`
- [X] T237 [P] [BDD-RED] `Then: 不出現完成畫面`
- [X] T238 [P] [BDD-RED] `Then: 這張照片的浮水印為 "{浮水印}"`
- [X] T239 [P] [BDD-RED] `Then: 後端沒有收到這張工務單`
- [X] T240 [P] [BDD-RED] `Then: 報修畫面仍只有 {張數} 張照片`
- [X] T241 [P] [BDD-RED] `Then: 送出鈕為 "{按鈕狀態}"`
- [X] T242 [P] [BDD-RED] `Then: 完修回報的送出鈕為 "{按鈕狀態}"`
- [X] T243 [P] [BDD-RED] `Then: 後端沒有收到這次完修`
- [X] T244 [P] [BDD-RED] `Then: 照片欄位提示 "{提示}"`
- [X] T245 [P] [BDD-RED] `Then: 加入照片的按鈕已消失`
- [X] T246 [P] [BDD-RED] `Then: 報修畫面標示第 {序號} 張照片上傳失敗，並提供只重試這一張`
- [X] T247 [P] [BDD-RED] `Then: 工務單與照片保存在手機，畫面標示待送出`
- [X] T248 [P] [BDD-RED] `Then: 後端只有 {張數} 張 {房號} 冷氣工務單`
- [X] T249 [P] [BDD-RED] `Then: 畫面不再標示待送出`
- [X] T250 [P] [BDD-RED] `Then: 畫面提供補充照片到 "{單號}" 的選項`
- [X] T251 [P] [BDD-RED] `Then: 畫面顯示系統判定為急件，理由 "{理由}"`
- [X] T252 [P] [BDD-RED] `Then: 畫面顯示系統判定為一般件`
- [X] T253 [P] [BDD-RED] `Then: 畫面顯示急件判定由系統依飯店設定規則決定，房務不能更改`
- [X] T254 [P] [BDD-RED] `Then: 工務單詳情顯示狀態摘要卡 "{摘要卡文案}"`
- [X] T255 [P] [BDD-RED] `Then: 工務單詳情沒有撤回按鈕`
- [X] T256 [P] [BDD-RED] `Then: 工務單詳情顯示急件降級原因 "{原因}"`
- [X] T257 [P] [BDD-RED] `Then: 工務單詳情顯示最近一次不通過的原因 "{原因}" 與判定人 "{主管}"`
- [X] T258 [P] [BDD-RED] `Then: 工務單詳情沒有任何主管審核的狀態或動作`
- [X] T259 [P] [BDD-RED] `Then: 工務單詳情沒有通過或不通過的動作`
- [X] T260 [P] [BDD-RED] `Then: 工務首頁顯示手上 {張數} 張、今天已完修 {已完修張數} 張、急件 {急件數} 張`
- [X] T261 [P] [BDD-RED] `Then: 工務待認領分類標籤顯示如下：`
- [X] T262 [P] [BDD-RED] `Then: 工務待認領中 "{單號}" 的類別標示為 "{類別}"`
- [X] T263 [P] [BDD-RED] `Then: 工務待認領中 "{單號}" 的來源標示為 "{來源}"`
- [X] T264 [P] [BDD-RED] `Then: 工務待認領依序為 {單號清單}`
- [X] T265 [P] [BDD-RED] `Then: 工務待認領中 "{單號}" 標示驗收退回，原因 "{原因}"`
- [X] T266 [P] [BDD-RED] `Then: 工務認領撞單，畫面顯示「已被 "{員工}" 認領」`
- [X] T267 [P] [BDD-RED] `Then: 工務單詳情沒有「放回待認領」按鈕`
- [X] T268 [P] [BDD-RED] `Then: "{單號}" 回到工務待認領，不再指派給任何人`
- [X] T269 [P] [BDD-RED] `Then: 工務單詳情顯示已完修，結果為 "{結果}"`
- [X] T270 [P] [BDD-RED] `Then: 工務單詳情的步驟條依序為 "{步驟清單}"，目前在 "{目前步驟}"`
- [X] T271 [P] [BDD-RED] `Then: 工務單詳情的步驟條第四步「驗收」為 "{完成狀態}"`
- [X] T272 [P] [BDD-RED] `Then: 工務單詳情的主管動作為 "{動作}"`
- [X] T273 [P] [BDD-RED] `Then: 工務單詳情顯示報修內容：`
- [X] T274 [P] [BDD-RED] `Then: 工務單詳情的 "{種類}" 照片 {張數} 張都顯示出圖片`
- [X] T275 [P] [BDD-RED] `Then: 工務單詳情顯示完修照片 {張數} 張與處理說明 "{說明}"`
- [X] T276 [P] [BDD-RED] `Then: 不通過面板的送出鈕為 "{按鈕狀態}"`
- [X] T277 [P] [BDD-RED] `Then: 後端沒有收到這次驗收不通過`
- [X] T278 [P] [BDD-RED] `Then: 驗收結果卡說明 "{單號}" 退回重修，回到 "{處理人}" 名下`
- [X] T279 [P] [BDD-RED] `Then: 驗收結果卡說明 "{單號}" 退回重修，"{處理人}" 已下班，回到工務待認領`
- [X] T280 [P] [BDD-RED] `Then: "{單號}" 已由 "{主管}" 驗收，驗收時間為現在`
- [X] T281 [P] [BDD-RED] `Then: App 停在新建工務單的詳情`

- [X] T282 subagent review (phase quality gate)

## Phase 4A: MODIFY Feature Files - ios-app/待認領

**Goal**: `待認領` 模組的劇本在主線全過，驗的內容不比 Java 步驟少。

**Shared Must Read**:
- `specs/truth/features/ios-app/待認領/待認領列表.feature` -> Feature 全文
- `specs/truth/features/ios-app/待認領/待認領空狀態.feature` -> Feature 全文
- `specs/truth/features/ios-app/待認領/dsl.md` -> 全部 Given／When／Then
- `specs/truth/features/ios-app/dsl.md` -> 共通實作約定與本模組用到的共用句型
- `truth-delta.md` -> `/dsl-refine` 中路徑含 `待認領` 的列、欄名與「BDD techstack」段兩列
- `truth-delta.md` -> `/technical-research`「員工 App BDD techstack」「App 元素定位」「App 測試後門」列
- `research.md` -> 決策 1、決策 5
- `plan.md` -> 步驟怎麼移植？、哪裡可能出錯？
- `implement-notes.md` -> T001 的基準中本模組的既有失敗

**Boundary**:
- 只改 `steps/pool_steps.dart`、`steps/common_steps.dart` 與 `support/`。不改 `app/mobile/lib/`、不改 `specs/truth/**`。
- 劇本失敗的原因是 App 的產品問題時，記進 `implement-notes.md`（劇本、現象、判斷依據），不修 App，也不為了讓劇本過而少驗。
- 某個劇本在主線驗不到原本要驗的事時，停下那個劇本並回交 `/dsl-refine`，不自行加標籤。
- 「待認領列表」有 8 個劇本用「第一次在這台手機打開待認領」或「上次在待認領停在」當前置，主線改成清或寫本機偏好後讓 App 回到剛開的狀態；「王主管上次停在工務，重開後仍是工務」帶 `@appium`，主線跳過。

**Test Scope**:
- `specs/truth/features/ios-app/待認領/待認領列表.feature`（主線：`app/mobile/run-bdd.sh 待認領/待認領列表.feature`）
- `specs/truth/features/ios-app/待認領/待認領空狀態.feature`（主線：`app/mobile/run-bdd.sh 待認領/待認領空狀態.feature`）

- [X] T283 [BDD-GREEN] 讓 Test Scope 全綠
- [X] T284 [BDD-REFACTOR] 在綠燈下把本模組步驟裡重複的等待、導頁與後端查詢收進 `support/`，再跑一次 Test Scope

## Phase 4B: MODIFY Feature Files - ios-app/系統層

**Goal**: `系統層` 模組的劇本在主線全過，驗的內容不比 Java 步驟少。

**Shared Must Read**:
- `specs/truth/features/ios-app/系統層/離線模式與連線異常.feature` -> Feature 全文
- `specs/truth/features/ios-app/系統層/dsl.md` -> 全部 Given／When／Then
- `specs/truth/features/ios-app/dsl.md` -> 共通實作約定與本模組用到的共用句型
- `truth-delta.md` -> `/dsl-refine` 中路徑含 `系統層` 的列、欄名與「BDD techstack」段兩列
- `truth-delta.md` -> `/technical-research`「員工 App BDD techstack」「App 元素定位」「App 測試後門」列
- `research.md` -> 決策 1、決策 5
- `plan.md` -> 步驟怎麼移植？、哪裡可能出錯？
- `implement-notes.md` -> T001 的基準中本模組的既有失敗

**Boundary**:
- 只改 `steps/system_steps.dart`、`steps/common_steps.dart` 與 `support/`。不改 `app/mobile/lib/`、不改 `specs/truth/**`。
- 劇本失敗的原因是 App 的產品問題時，記進 `implement-notes.md`（劇本、現象、判斷依據），不修 App，也不為了讓劇本過而少驗。
- 某個劇本在主線驗不到原本要驗的事時，停下那個劇本並回交 `/dsl-refine`，不自行加標籤。
- 離線是切 App 內的開關，不是真的斷網，與 Appium 線相同。

**Test Scope**:
- `specs/truth/features/ios-app/系統層/離線模式與連線異常.feature`（主線：`app/mobile/run-bdd.sh 系統層/離線模式與連線異常.feature`）

- [X] T285 [BDD-GREEN] 讓 Test Scope 全綠
- [X] T286 [BDD-REFACTOR] 在綠燈下把本模組步驟裡重複的等待、導頁與後端查詢收進 `support/`，再跑一次 Test Scope

## Phase 4C: MODIFY Feature Files - ios-app/推播

**Goal**: `推播` 模組的劇本在主線全過，驗的內容不比 Java 步驟少。

**Shared Must Read**:
- `specs/truth/features/ios-app/推播/通知中心.feature` -> Feature 全文
- `specs/truth/features/ios-app/推播/點開推播的去處.feature` -> Feature 全文
- `specs/truth/features/ios-app/推播/dsl.md` -> 全部 Given／When／Then
- `specs/truth/features/ios-app/dsl.md` -> 共通實作約定與本模組用到的共用句型
- `truth-delta.md` -> `/dsl-refine` 中路徑含 `推播` 的列、欄名與「BDD techstack」段兩列
- `truth-delta.md` -> `/technical-research`「員工 App BDD techstack」「App 元素定位」「App 測試後門」列
- `research.md` -> 決策 1、決策 5
- `plan.md` -> 步驟怎麼移植？、哪裡可能出錯？
- `implement-notes.md` -> T001 的基準中本模組的既有失敗

**Boundary**:
- 只改 `steps/push_steps.dart`、`steps/common_steps.dart` 與 `support/`。不改 `app/mobile/lib/`、不改 `specs/truth/**`。
- 劇本失敗的原因是 App 的產品問題時，記進 `implement-notes.md`（劇本、現象、判斷依據），不修 App，也不為了讓劇本過而少驗。
- 某個劇本在主線驗不到原本要驗的事時，停下那個劇本並回交 `/dsl-refine`，不自行加標籤。
- 主線從 `com.athena.tms/push` 送入 `onPushOpened`；「工務員工阿德點開去處為首頁的推播」帶 `@appium`，主線跳過。同一個推播在 5 秒內重複送入會被 App 當成重複而略過，每個劇本用不同的訊息編號。

**Test Scope**:
- `specs/truth/features/ios-app/推播/通知中心.feature`（主線：`app/mobile/run-bdd.sh 推播/通知中心.feature`）
- `specs/truth/features/ios-app/推播/點開推播的去處.feature`（主線：`app/mobile/run-bdd.sh 推播/點開推播的去處.feature`）

- [X] T287 [BDD-GREEN] 讓 Test Scope 全綠
- [X] T288 [BDD-REFACTOR] 在綠燈下把本模組步驟裡重複的等待、導頁與後端查詢收進 `support/`，再跑一次 Test Scope

## Phase 4D: MODIFY Feature Files - ios-app/帳號與登入

**Goal**: `帳號與登入` 模組的劇本在主線全過，驗的內容不比 Java 步驟少。

**Shared Must Read**:
- `specs/truth/features/ios-app/帳號與登入/登入與登出守衛.feature` -> Feature 全文
- `specs/truth/features/ios-app/帳號與登入/dsl.md` -> 全部 Given／When／Then
- `specs/truth/features/ios-app/dsl.md` -> 共通實作約定與本模組用到的共用句型
- `truth-delta.md` -> `/dsl-refine` 中路徑含 `帳號與登入` 的列、欄名與「BDD techstack」段兩列
- `truth-delta.md` -> `/technical-research`「員工 App BDD techstack」「App 元素定位」「App 測試後門」列
- `research.md` -> 決策 1、決策 5
- `plan.md` -> 步驟怎麼移植？、哪裡可能出錯？
- `implement-notes.md` -> T001 的基準中本模組的既有失敗

**Boundary**:
- 只改 `steps/account_steps.dart`、`steps/common_steps.dart` 與 `support/`。不改 `app/mobile/lib/`、不改 `specs/truth/**`。
- 劇本失敗的原因是 App 的產品問題時，記進 `implement-notes.md`（劇本、現象、判斷依據），不修 App，也不為了讓劇本過而少驗。
- 某個劇本在主線驗不到原本要驗的事時，停下那個劇本並回交 `/dsl-refine`，不自行加標籤。
- 「阿美在共用手機畫面輸入正確憑證」帶 `@appium`，主線跳過；其餘登入劇本用 `enterText` 輸入。

**Test Scope**:
- `specs/truth/features/ios-app/帳號與登入/登入與登出守衛.feature`（主線：`app/mobile/run-bdd.sh 帳號與登入/登入與登出守衛.feature`）

- [X] T289 [BDD-GREEN] 讓 Test Scope 全綠
- [X] T290 [BDD-REFACTOR] 在綠燈下把本模組步驟裡重複的等待、導頁與後端查詢收進 `support/`，再跑一次 Test Scope

## Phase 4E: MODIFY Feature Files - ios-app/今日進度

**Goal**: `今日進度` 模組的劇本在主線全過，驗的內容不比 Java 步驟少。

**Shared Must Read**:
- `specs/truth/features/ios-app/今日進度/首頁今日進度.feature` -> Feature 全文
- `specs/truth/features/ios-app/今日進度/dsl.md` -> 全部 Given／When／Then
- `specs/truth/features/ios-app/dsl.md` -> 共通實作約定與本模組用到的共用句型
- `truth-delta.md` -> `/dsl-refine` 中路徑含 `今日進度` 的列、欄名與「BDD techstack」段兩列
- `truth-delta.md` -> `/technical-research`「員工 App BDD techstack」「App 元素定位」「App 測試後門」列
- `research.md` -> 決策 1、決策 5
- `plan.md` -> 步驟怎麼移植？、哪裡可能出錯？
- `implement-notes.md` -> T001 的基準中本模組的既有失敗

**Boundary**:
- 只改 `steps/today_steps.dart`、`steps/common_steps.dart` 與 `support/`。不改 `app/mobile/lib/`、不改 `specs/truth/**`。
- 劇本失敗的原因是 App 的產品問題時，記進 `implement-notes.md`（劇本、現象、判斷依據），不修 App，也不為了讓劇本過而少驗。
- 某個劇本在主線驗不到原本要驗的事時，停下那個劇本並回交 `/dsl-refine`，不自行加標籤。

**Test Scope**:
- `specs/truth/features/ios-app/今日進度/首頁今日進度.feature`（主線：`app/mobile/run-bdd.sh 今日進度/首頁今日進度.feature`）

- [X] T291 [BDD-GREEN] 讓 Test Scope 全綠
- [X] T292 [BDD-REFACTOR] 在綠燈下把本模組步驟裡重複的等待、導頁與後端查詢收進 `support/`，再跑一次 Test Scope

## Phase 4F: MODIFY Feature Files - ios-app/查一下

**Goal**: `查一下` 模組的劇本在主線全過，驗的內容不比 Java 步驟少。

**Shared Must Read**:
- `specs/truth/features/ios-app/查一下/查一下畫面.feature` -> Feature 全文
- `specs/truth/features/ios-app/查一下/dsl.md` -> 全部 Given／When／Then
- `specs/truth/features/ios-app/dsl.md` -> 共通實作約定與本模組用到的共用句型
- `truth-delta.md` -> `/dsl-refine` 中路徑含 `查一下` 的列、欄名與「BDD techstack」段兩列
- `truth-delta.md` -> `/technical-research`「員工 App BDD techstack」「App 元素定位」「App 測試後門」列
- `research.md` -> 決策 1、決策 5
- `plan.md` -> 步驟怎麼移植？、哪裡可能出錯？
- `implement-notes.md` -> T001 的基準中本模組的既有失敗

**Boundary**:
- 只改 `steps/ask_steps.dart`、`steps/common_steps.dart` 與 `support/`。不改 `app/mobile/lib/`、不改 `specs/truth/**`。
- 劇本失敗的原因是 App 的產品問題時，記進 `implement-notes.md`（劇本、現象、判斷依據），不修 App，也不為了讓劇本過而少驗。
- 某個劇本在主線驗不到原本要驗的事時，停下那個劇本並回交 `/dsl-refine`，不自行加標籤。

**Test Scope**:
- `specs/truth/features/ios-app/查一下/查一下畫面.feature`（主線：`app/mobile/run-bdd.sh 查一下/查一下畫面.feature`）

- [X] T293 [BDD-GREEN] 讓 Test Scope 全綠
- [X] T294 [BDD-REFACTOR] 在綠燈下把本模組步驟裡重複的等待、導頁與後端查詢收進 `support/`，再跑一次 Test Scope

## Phase 4G: MODIFY Feature Files - ios-app/房間交辦

**Goal**: `房間交辦` 模組的劇本在主線全過，驗的內容不比 Java 步驟少。

**Shared Must Read**:
- `specs/truth/features/ios-app/房間交辦/任務頁交辦區.feature` -> Feature 全文
- `specs/truth/features/ios-app/房間交辦/查房退回資訊.feature` -> Feature 全文
- `specs/truth/features/ios-app/房間交辦/dsl.md` -> 全部 Given／When／Then
- `specs/truth/features/ios-app/dsl.md` -> 共通實作約定與本模組用到的共用句型
- `truth-delta.md` -> `/dsl-refine` 中路徑含 `房間交辦` 的列、欄名與「BDD techstack」段兩列
- `truth-delta.md` -> `/technical-research`「員工 App BDD techstack」「App 元素定位」「App 測試後門」列
- `research.md` -> 決策 1、決策 5
- `plan.md` -> 步驟怎麼移植？、哪裡可能出錯？
- `implement-notes.md` -> T001 的基準中本模組的既有失敗

**Boundary**:
- 只改 `steps/handover_steps.dart`、`steps/common_steps.dart` 與 `support/`。不改 `app/mobile/lib/`、不改 `specs/truth/**`。
- 劇本失敗的原因是 App 的產品問題時，記進 `implement-notes.md`（劇本、現象、判斷依據），不修 App，也不為了讓劇本過而少驗。
- 某個劇本在主線驗不到原本要驗的事時，停下那個劇本並回交 `/dsl-refine`，不自行加標籤。

**Test Scope**:
- `specs/truth/features/ios-app/房間交辦/任務頁交辦區.feature`（主線：`app/mobile/run-bdd.sh 房間交辦/任務頁交辦區.feature`）
- `specs/truth/features/ios-app/房間交辦/查房退回資訊.feature`（主線：`app/mobile/run-bdd.sh 房間交辦/查房退回資訊.feature`）

- [X] T295 [BDD-GREEN] 讓 Test Scope 全綠
- [X] T296 [BDD-REFACTOR] 在綠燈下把本模組步驟裡重複的等待、導頁與後端查詢收進 `support/`，再跑一次 Test Scope

## Phase 4H: MODIFY Feature Files - ios-app/任務執行

**Goal**: `任務執行` 模組的劇本在主線全過，驗的內容不比 Java 步驟少。

**Shared Must Read**:
- `specs/truth/features/ios-app/任務執行/任務卡狀態與提示.feature` -> Feature 全文
- `specs/truth/features/ios-app/任務執行/任務頁核心互動.feature` -> Feature 全文
- `specs/truth/features/ios-app/任務執行/完成畫面.feature` -> Feature 全文
- `specs/truth/features/ios-app/任務執行/延後與中斷原因面板.feature` -> Feature 全文
- `specs/truth/features/ios-app/任務執行/從任務頁接回中斷的單.feature` -> Feature 全文
- `specs/truth/features/ios-app/任務執行/dsl.md` -> 全部 Given／When／Then
- `specs/truth/features/ios-app/dsl.md` -> 共通實作約定與本模組用到的共用句型
- `truth-delta.md` -> `/dsl-refine` 中路徑含 `任務執行` 的列、欄名與「BDD techstack」段兩列
- `truth-delta.md` -> `/technical-research`「員工 App BDD techstack」「App 元素定位」「App 測試後門」列
- `research.md` -> 決策 1、決策 5
- `plan.md` -> 步驟怎麼移植？、哪裡可能出錯？
- `implement-notes.md` -> T001 的基準中本模組的既有失敗

**Boundary**:
- 只改 `steps/taskexecution_steps.dart`、`steps/common_steps.dart` 與 `support/`。不改 `app/mobile/lib/`、不改 `specs/truth/**`。
- 劇本失敗的原因是 App 的產品問題時，記進 `implement-notes.md`（劇本、現象、判斷依據），不修 App，也不為了讓劇本過而少驗。
- 某個劇本在主線驗不到原本要驗的事時，停下那個劇本並回交 `/dsl-refine`，不自行加標籤。

**Test Scope**:
- `specs/truth/features/ios-app/任務執行/任務卡狀態與提示.feature`（主線：`app/mobile/run-bdd.sh 任務執行/任務卡狀態與提示.feature`）
- `specs/truth/features/ios-app/任務執行/任務頁核心互動.feature`（主線：`app/mobile/run-bdd.sh 任務執行/任務頁核心互動.feature`）
- `specs/truth/features/ios-app/任務執行/完成畫面.feature`（主線：`app/mobile/run-bdd.sh 任務執行/完成畫面.feature`）
- `specs/truth/features/ios-app/任務執行/延後與中斷原因面板.feature`（主線：`app/mobile/run-bdd.sh 任務執行/延後與中斷原因面板.feature`）
- `specs/truth/features/ios-app/任務執行/從任務頁接回中斷的單.feature`（主線：`app/mobile/run-bdd.sh 任務執行/從任務頁接回中斷的單.feature`）

- [X] T297 [BDD-GREEN] 讓 Test Scope 全綠
- [X] T298 [BDD-REFACTOR] 在綠燈下把本模組步驟裡重複的等待、導頁與後端查詢收進 `support/`，再跑一次 Test Scope

## Phase 4I: MODIFY Feature Files - ios-app/主管工作台

**Goal**: `主管工作台` 模組的劇本在主線全過，驗的內容不比 Java 步驟少。

**Shared Must Read**:
- `specs/truth/features/ios-app/主管工作台/主管清單.feature` -> Feature 全文
- `specs/truth/features/ios-app/主管工作台/主管首頁.feature` -> Feature 全文
- `specs/truth/features/ios-app/主管工作台/查房.feature` -> Feature 全文
- `specs/truth/features/ios-app/主管工作台/dsl.md` -> 全部 Given／When／Then
- `specs/truth/features/ios-app/dsl.md` -> 共通實作約定與本模組用到的共用句型
- `truth-delta.md` -> `/dsl-refine` 中路徑含 `主管工作台` 的列、欄名與「BDD techstack」段兩列
- `truth-delta.md` -> `/technical-research`「員工 App BDD techstack」「App 元素定位」「App 測試後門」列
- `research.md` -> 決策 1、決策 5
- `plan.md` -> 步驟怎麼移植？、哪裡可能出錯？
- `implement-notes.md` -> T001 的基準中本模組的既有失敗

**Boundary**:
- 只改 `steps/manager_steps.dart`、`steps/common_steps.dart` 與 `support/`。不改 `app/mobile/lib/`、不改 `specs/truth/**`。
- 劇本失敗的原因是 App 的產品問題時，記進 `implement-notes.md`（劇本、現象、判斷依據），不修 App，也不為了讓劇本過而少驗。
- 某個劇本在主線驗不到原本要驗的事時，停下那個劇本並回交 `/dsl-refine`，不自行加標籤。

**Test Scope**:
- `specs/truth/features/ios-app/主管工作台/主管清單.feature`（主線：`app/mobile/run-bdd.sh 主管工作台/主管清單.feature`）
- `specs/truth/features/ios-app/主管工作台/主管首頁.feature`（主線：`app/mobile/run-bdd.sh 主管工作台/主管首頁.feature`）
- `specs/truth/features/ios-app/主管工作台/查房.feature`（主線：`app/mobile/run-bdd.sh 主管工作台/查房.feature`）

- [X] T299 [BDD-GREEN] 讓 Test Scope 全綠
- [X] T300 [BDD-REFACTOR] 在綠燈下把本模組步驟裡重複的等待、導頁與後端查詢收進 `support/`，再跑一次 Test Scope

## Phase 4J: MODIFY Feature Files - ios-app/工務單

**Goal**: `工務單` 模組的劇本在主線全過，驗的內容不比 Java 步驟少。

**Shared Must Read**:
- `specs/truth/features/ios-app/工務單/主管視角.feature` -> Feature 全文
- `specs/truth/features/ios-app/工務單/報修照片與送出.feature` -> Feature 全文
- `specs/truth/features/ios-app/工務單/工務單房務端生命週期.feature` -> Feature 全文
- `specs/truth/features/ios-app/工務單/工務視角.feature` -> Feature 全文
- `specs/truth/features/ios-app/工務單/開單提示.feature` -> Feature 全文
- `specs/truth/features/ios-app/工務單/dsl.md` -> 全部 Given／When／Then
- `specs/truth/features/ios-app/dsl.md` -> 共通實作約定與本模組用到的共用句型
- `truth-delta.md` -> `/dsl-refine` 中路徑含 `工務單` 的列、欄名與「BDD techstack」段兩列
- `truth-delta.md` -> `/technical-research`「員工 App BDD techstack」「App 元素定位」「App 測試後門」列
- `research.md` -> 決策 1、決策 5
- `plan.md` -> 步驟怎麼移植？、哪裡可能出錯？
- `implement-notes.md` -> T001 的基準中本模組的既有失敗

**Boundary**:
- 只改 `steps/repair_steps.dart`、`steps/common_steps.dart` 與 `support/`。不改 `app/mobile/lib/`、不改 `specs/truth/**`。
- 劇本失敗的原因是 App 的產品問題時，記進 `implement-notes.md`（劇本、現象、判斷依據），不修 App，也不為了讓劇本過而少驗。
- 某個劇本在主線驗不到原本要驗的事時，停下那個劇本並回交 `/dsl-refine`，不自行加標籤。
- 拍照在測試版回固定的測試照片，與 Appium 線相同；強制第 N 張上傳失敗經 `app_hooks.dart`。

**Test Scope**:
- `specs/truth/features/ios-app/工務單/主管視角.feature`（主線：`app/mobile/run-bdd.sh 工務單/主管視角.feature`）
- `specs/truth/features/ios-app/工務單/報修照片與送出.feature`（主線：`app/mobile/run-bdd.sh 工務單/報修照片與送出.feature`）
- `specs/truth/features/ios-app/工務單/工務單房務端生命週期.feature`（主線：`app/mobile/run-bdd.sh 工務單/工務單房務端生命週期.feature`）
- `specs/truth/features/ios-app/工務單/工務視角.feature`（主線：`app/mobile/run-bdd.sh 工務單/工務視角.feature`）
- `specs/truth/features/ios-app/工務單/開單提示.feature`（主線：`app/mobile/run-bdd.sh 工務單/開單提示.feature`）

- [X] T301 [BDD-GREEN] 讓 Test Scope 全綠
- [X] T302 [BDD-REFACTOR] 在綠燈下把本模組步驟裡重複的等待、導頁與後端查詢收進 `support/`，再跑一次 Test Scope

## Phase 4K: Appium 線只留 `@appium` 劇本

**Goal**: Appium 線只跑 3 個 `@appium` 劇本而且全過；沒有被它們用到的 Java 步驟與 helper 都刪掉；「收到一則推播」不再依劇本標題決定要不要關掉 App。

**Shared Must Read**:
- `specs/truth/features/ios-app/推播/點開推播的去處.feature` -> 帶 `@appium` 的場景
- `specs/truth/features/ios-app/待認領/待認領列表.feature` -> 帶 `@appium` 的場景
- `specs/truth/features/ios-app/帳號與登入/登入與登出守衛.feature` -> 帶 `@appium` 的場景
- `specs/truth/features/ios-app/dsl.md` -> 「BDD techstack」段、`上次在待認領停在` 的「`@appium` 劇本」做法
- `specs/truth/features/ios-app/推播/dsl.md` -> `收到一則推播`、`點開這則推播` 的「`@appium` 劇本」做法
- `truth-delta.md` -> `/dsl-refine` 三列加標籤的 MODIFY、一列 DELETE（「案例標題寫明 App 沒有執行時由推播冷啟動」）
- `truth-delta.md` -> `/technical-research`「員工 App 系統層 BDD techstack」列
- `research.md` -> 決策 4
- `plan.md` -> Appium 線怎麼瘦身？
- `app/bdd/run-all.sh`、`app/bdd/run-module.sh`、`app/bdd/run-f3.sh`、`app/bdd/lib/env.sh`
- `app/bdd/src/test/java/com/athena/app/bdd/` -> 全部

**Boundary**:
- 主線十個模組（Phase 4A 至 4J）全綠之前不開始。
- 不改 `BackendChannel` 的既有方法，櫃檯 Web 還在用。
- 不改 `app/mobile/lib/`、不改 `specs/truth/**`。

**Test Scope**:
- 帶 `@appium` 的 3 個場景（`UDID=<模擬器> app/bdd/run-all.sh`）
- `cd app/mobile && flutter test test/bdd_dry_run_test.dart`

- [X] T303 [BDD-REMOVE] `Given: "{員工}" 收到一則推播 "{標題}"，去處為 "{去處}"` 的「App 沒有執行時由推播冷啟動」：Java 步驟與註解裡若有依劇本標題分支或宣稱冷啟動的地方，移除
  - Read: `steps/push/PushGivenSteps.java`、`AppiumWorld.java` -> `sendPush`、`backgroundApp`
- [X] T304 [CODE-REMOVE] `run-all.sh` 與 runner 只跑 `@appium`；刪掉 `run-module.sh`、`run-f3.sh` 與對應的 runner 類別
- [X] T305 [CODE-REMOVE] 刪掉沒有被 3 個 `@appium` 劇本用到的 Java 步驟、context 類別與 `AppiumWorld.java` 裡沒人呼叫的方法（用 Cucumber dry-run 的未使用步驟報表找）
- [X] T306 [REGRESSION] 跑 Test Scope：Appium 線只跑 3 個而且全過；留下的每個 Java 步驟都至少被一個 `@appium` 劇本用到；兩條線跑過的劇本合起來是 265 個、沒有重複

## Phase 4L: research 與 plan quality gate

**Goal**: 測試程式對齊本輪回追到的 plan-side 產物。`Test Scope` 全綠不能代替本題。

**Read**:
- `research.md` -> 五個決策與各自「還沒驗證」的項目
- `plan.md` -> 專案結構、五個實作問題、哪裡可能出錯？
- `spec.md` -> 系統要守哪些規則？、怎樣才算做完？
- `app/mobile/integration_test/`、`app/mobile/test/bdd_dry_run_test.dart`、`app/mobile/run-bdd.sh`
- `app/bdd-support/src/main/java/com/athena/bddsupport/bridge/`、`app/bdd-support/run-bridge.sh`
- `app/bdd/`
- `implement-notes.md`

**Boundary**:
- 不改 truth、不加 feature、不重跑 GREEN 當通過條件。
- 檢查：程式結構與 `plan.md` 一致；`research.md` 每個「還沒驗證」的項目在 `implement-notes.md` 都有結果；每句 Dart 步驟查的後端狀態不少於它取代的 Java 步驟；`app/mobile/lib/` 的 diff 只有 `spec.md` 列的三個缺陷，各有單元測試。

- [X] T307 subagent review (research 與 plan quality gate)

## Phase 5: 全量驗證與收尾

**Goal**: `spec.md`「怎樣才算做完？」的六條都有證據。

- [X] T308 主線全量連跑三輪
  - Read:
    - `spec.md` -> 怎樣才算做完？
    - `plan.md` -> 哪裡可能出錯？
  - `app/mobile/run-bdd.sh` 不帶參數連跑三輪，中間不改任何東西。每一輪的通過數、失敗數、跳過數與花的時間記進 `implement-notes.md`。
  - 262 個劇本三輪都全過、每輪 15 分鐘內才算完成。只在全量失敗、單獨跑會過的劇本，找出是哪個狀態沒清乾淨並修在重置裡，再重跑三輪。

- [X] T309 清掉 spike
  - 刪掉 `app/mobile/integration_test/spike/`、`spike_pool_empty_test.dart`、`spike_offline_push_test.dart`。
  - `cd app/mobile && flutter analyze` 與 `flutter test` 照基準。

- [X] T310 更新說明文件
  - Read:
    - `README.md`、`app/bdd/` 與 `app/mobile/` 底下提到怎麼跑驗收測試的文件
  - 把「怎麼跑員工 App 的驗收測試」改成兩條線的跑法；提到 60–90 分鐘、`run-module.sh` 的地方一併改掉。
  - `docs/` 底下若有文件寫到 Appium 是員工 App 的驗收主線，照 `CLAUDE.md` 的文件寫法改，並同步線上 Artifact 與 `INDEX.md`。

- [X] T311 整理發現的產品問題
  - Read:
    - `implement-notes.md`
    - `spec.md` -> 還有什麼沒定？
  - 把搬遷中記下的 App 產品問題整理成一份清單交給使用者決定怎麼處理，至少包含：待認領切分類時可能顯示上一個分類的資料；未登入時點去處為首頁的推播會跳過登入頁（這一項是讀程式得出的，先在模擬器上重現再列入）。
  - 不修 App。
