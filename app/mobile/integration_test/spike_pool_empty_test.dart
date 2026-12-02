// spike 入口：用真的 App、真的後端跑「待認領空狀態」這一支 feature 原文。
// flutter test integration_test/spike_pool_empty_test.dart -d <模擬器> \
//   --dart-define=TEST_BACKDOOR=true --dart-define=API_BASE_URL=http://127.0.0.1:8080/api/v1
import 'package:integration_test/integration_test.dart';

import 'spike/bdd_runner.dart';
import 'spike/features.g.dart';
import 'spike/pool_steps.dart';
import 'spike/world.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  var world = World();
  const uris = String.fromEnvironment('SPIKE_FEATURES', defaultValue: '待認領/待認領空狀態.feature');
  for (final uri in uris.split(',')) {
    // SPIKE_MUTATE：故意把預期文案改錯，確認測試會紅。
    const mutate = bool.fromEnvironment('SPIKE_MUTATE');
    final source = mutate ? features[uri]!.replaceAll('換個分類看看', '換個分類試試') : features[uri]!;
    runFeature(source, uri, poolSteps(() => world), before: (t) async {
      world = World();
      await world.reset(t);
    });
  }
}
