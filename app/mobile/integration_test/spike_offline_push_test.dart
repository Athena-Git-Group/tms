// spike 入口：離線與推播劇本（真 App、真後端）。
import 'package:integration_test/integration_test.dart';

import 'spike/bdd_runner.dart';
import 'spike/features.g.dart';
import 'spike/offline_push_steps.dart';
import 'spike/world.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  var world = World();
  final steps = offlinePushSteps(() => world);
  Future<void> before(t) async {
    world = World();
    await world.reset(t);
  }

  // SPIKE_MUTATE：故意改錯三個預期（待同步筆數、標亮的房號、推播去的任務頁），確認會紅。
  String src(String uri) => const bool.fromEnvironment('SPIKE_MUTATE')
      ? features[uri]!
          .replaceAll('待同步筆數 1', '待同步筆數 2')
          .replaceAll('| 待認領，316 標亮      |', '| 待認領，999 標亮      |')
          .replaceAll('| 302 的任務頁          |', '| 303 的任務頁          |')
      : features[uri]!;

  const offline = '系統層/離線模式與連線異常.feature';
  runFeature(src(offline), offline, steps,
      before: before, only: (name) => name.contains('完成進行中的 305') || name.contains('離線列顯示'));

  // 沒接的 4 個：兩個工務單詳情（要先搬「已有以下工務單」建態）、兩個主管待認領（要重開 App）。
  const push = '推播/點開推播的去處.feature';
  runFeature(src(push), push, steps,
      before: before, only: (name) => !name.contains('櫃檯轉單') && !name.contains('W-0108') && !name.contains('王主管停在'));
}
