// 步驟比對檢查：不需要模擬器、後端或橋接服務。
// 解析 specs/truth/features/ios-app 的全部 feature，確認主線要跑的每個劇本裡，
// 每一句步驟都剛好對到一個已註冊的 Dart 步驟；不執行步驟內容。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../integration_test/steps/all_steps.dart';
import '../integration_test/support/bdd_runner.dart';

// 與 specs/plans/010-staff-app-integration-test-runner/spec.md 的數字一致；feature 有增減時一起改。
const expectedScenarios = 265;
const expectedAppiumScenarios = 3;

void main() {
  final root = Directory('../../specs/truth/features/ios-app');
  final sources = {
    for (final f in root.listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.feature')))
      f.path.substring(root.path.length + 1): f.readAsStringSync(),
  };
  final scenarios = parseFeatures(sources);

  test('劇本總數與 @appium 劇本數跟規格一致', () {
    expect(scenarios.length, expectedScenarios, reason: '劇本總數');
    expect(scenarios.where((s) => s.appiumOnly).length, expectedAppiumScenarios, reason: '@appium 劇本數');
  });

  test('主線要跑的每一句步驟都剛好對到一個 Dart 步驟', () {
    final registry = buildStepRegistry();
    final problems = <String, Set<String>>{};
    for (final scenario in scenarios.where((s) => !s.appiumOnly)) {
      for (final step in scenario.steps) {
        final problem = registry.problemWith(step.text);
        if (problem != null) {
          problems.putIfAbsent(problem, () => {}).add(scenario.featurePath);
        }
      }
    }
    if (problems.isNotEmpty) {
      final lines = [
        for (final entry in problems.entries) '${entry.key}\n    用到的 feature：${entry.value.join('、')}',
      ]..sort();
      fail('有 ${problems.length} 句步驟文字對不到剛好一個步驟：\n${lines.join('\n')}');
    }
  });
}
