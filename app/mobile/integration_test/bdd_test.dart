// 員工 App 驗收測試主線的唯一入口：一次建置、一次啟動，在同一個 App 行程裡依序跑完選到的劇本。
// 平常用 app/mobile/run-bdd.sh 跑；它會先產生 features.g.dart。
//
// --dart-define 參數：
//   BDD_FEATURES        只跑路徑含這段文字的 feature，逗號分隔（預設全部）
//   BDD_SCENARIO        只跑名稱含這段文字的劇本（預設全部）
//   BDD_INCLUDE_APPIUM  true 時連 @appium 的劇本也跑，只給除錯用
import 'package:integration_test/integration_test.dart';

import 'features.g.dart';
import 'steps/all_steps.dart';
import 'support/bdd_runner.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  registerScenarios(
    parseFeatures(features),
    buildStepRegistry(),
    filter: const ScenarioFilter(
      features: String.fromEnvironment('BDD_FEATURES'),
      scenario: String.fromEnvironment('BDD_SCENARIO'),
      includeAppium: bool.fromEnvironment('BDD_INCLUDE_APPIUM'),
    ),
  );
}
