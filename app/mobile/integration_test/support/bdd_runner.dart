// 薄 runner：官方 cucumber_gherkin 把 feature 解析成 pickle（背景、Rule、場景大綱都已展開），
// 每個 pickle 註冊成一個 testWidgets。解析與篩選不依賴 App，test/bdd_dry_run_test.dart 也用。
import 'package:cucumber_gherkin/cucumber_gherkin.dart';
import 'package:cucumber_messages/cucumber_messages.dart' as m;
import 'package:flutter_test/flutter_test.dart';

import 'step_registry.dart';
import 'world.dart';

/// 帶這個標籤的劇本只在 Appium 線跑，主線跳過。
const appiumTag = '@appium';

class ScenarioStep {
  ScenarioStep(this.text, this.rows);

  final String text;
  final List<List<String>>? rows;
}

class Scenario {
  Scenario(this.featurePath, this.name, this.tags, this.steps);

  /// 相對於 specs/truth/features/ios-app 的路徑，例如 `待認領/待認領空狀態.feature`。
  final String featurePath;
  final String name;
  final Set<String> tags;
  final List<ScenarioStep> steps;

  bool get appiumOnly => tags.contains(appiumTag);
}

/// 把一支 feature 的原文解析成劇本。解析失敗直接丟例外，不默默跳過。
List<Scenario> parseFeature(String featurePath, String source) {
  final envelopes = generateMessages(
    source,
    featurePath,
    GherkinOptions(includeSource: false, includeGherkinDocument: false, includePickles: true),
  );
  final errors = [
    for (final e in envelopes)
      if (e.parseError != null) e.parseError!.message,
  ];
  if (errors.isNotEmpty) {
    throw FormatException('$featurePath 解析失敗：\n${errors.join('\n')}');
  }
  return [
    for (final e in envelopes)
      if (e.pickle case final m.Pickle p?)
        Scenario(
          featurePath,
          p.name,
          {for (final tag in p.tags) tag.name},
          [
            for (final s in p.steps)
              ScenarioStep(
                s.text,
                s.argument?.dataTable?.rows.map((r) => [for (final c in r.cells) c.value]).toList(),
              ),
          ],
        ),
  ];
}

/// 依路徑排序後解析全部 feature。
List<Scenario> parseFeatures(Map<String, String> sources) {
  final paths = sources.keys.toList()..sort();
  return [for (final path in paths) ...parseFeature(path, sources[path]!)];
}

class ScenarioFilter {
  const ScenarioFilter({this.features = '', this.scenario = '', this.includeAppium = false});

  /// 只跑路徑含其中一段文字的 feature，逗號分隔；空字串是全部。
  final String features;

  /// 只跑名稱含這段文字的劇本；空字串是全部。
  final String scenario;

  /// 連 `@appium` 的劇本也跑，只給除錯用。
  final bool includeAppium;

  bool selects(Scenario s) {
    final wanted = features.split(',').map((f) => f.trim()).where((f) => f.isNotEmpty);
    if (wanted.isNotEmpty && !wanted.any(s.featurePath.contains)) return false;
    return scenario.isEmpty || s.name.contains(scenario);
  }
}

/// 一句步驟失敗時，把劇本名稱與步驟原文放在訊息最前面。
class StepFailure implements Exception {
  StepFailure(this.scenario, this.stepText, this.cause);

  final Scenario scenario;
  final String stepText;
  final Object cause;

  @override
  String toString() => '劇本「${scenario.name}」（${scenario.featurePath}）失敗在這一句：\n'
      '  $stepText\n$cause';
}

/// 把選到的劇本註冊成測試。每個劇本開始前都換一個新的 [World] 並重置 App 與後端。
void registerScenarios(
  List<Scenario> all,
  StepRegistry registry, {
  ScenarioFilter filter = const ScenarioFilter(),
}) {
  final selected = all.where(filter.selects).toList();
  final skipped = filter.includeAppium ? <Scenario>[] : selected.where((s) => s.appiumOnly).toList();
  final toRun = selected.where((s) => !skipped.contains(s)).toList();
  // run-bdd.sh 讀這幾行做對帳：每個劇本剛好在一條線上跑一次。
  // ignore: avoid_print
  print('BDD_PLAN total=${all.length} selected=${selected.length} run=${toRun.length} '
      'skipped_appium=${skipped.length}');

  final byFeature = <String, List<Scenario>>{};
  for (final s in toRun) {
    byFeature.putIfAbsent(s.featurePath, () => []).add(s);
  }
  for (final entry in byFeature.entries) {
    group(entry.key, () {
      for (final (i, scenario) in entry.value.indexed) {
        testWidgets('${scenario.name} #${i + 1}', (t) async {
          final watch = Stopwatch()..start();
          final world = World();
          var outcome = 'fail';
          try {
            await world.reset(t);
            for (final step in scenario.steps) {
              final problem = registry.problemWith(step.text);
              if (problem != null) {
                throw StepFailure(scenario, step.text, problem);
              }
              final match = registry.matches(step.text).single;
              try {
                await match.def.fn(StepContext(t, world, match.args, step.rows));
              } catch (error, stack) {
                Error.throwWithStackTrace(StepFailure(scenario, step.text, error), stack);
              }
            }
            outcome = 'pass';
          } finally {
            // ignore: avoid_print
            print('BDD_RESULT $outcome ${watch.elapsedMilliseconds}ms ${scenario.featurePath} :: ${scenario.name}');
          }
        });
      }
    });
  }
}
