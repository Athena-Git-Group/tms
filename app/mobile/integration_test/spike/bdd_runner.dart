// 薄 runner：官方 cucumber_gherkin 解析出 pickle（背景、Rule、場景大綱都已展開），
// 每個 pickle 註冊成一個 testWidgets，步驟文字用正規表示式對到 Dart 函式。
import 'package:cucumber_gherkin/cucumber_gherkin.dart';
import 'package:cucumber_messages/cucumber_messages.dart' as m;
import 'package:flutter_test/flutter_test.dart';

typedef Table = List<Map<String, String>>;
typedef StepFn = Future<void> Function(WidgetTester t, List<String> args, Table? table);

class Steps {
  final _defs = <(RegExp, StepFn)>[];
  void def(String pattern, StepFn fn) => _defs.add((RegExp('^$pattern\$'), fn));

  Future<void> run(WidgetTester t, m.PickleStep step) async {
    final hits = [
      for (final (re, fn) in _defs)
        if (re.firstMatch(step.text) case final match?) (match, fn),
    ];
    if (hits.isEmpty) fail('未定義的步驟：${step.text}');
    if (hits.length > 1) fail('步驟對到多個定義：${step.text}');
    final (match, fn) = hits.single;
    final rows = step.argument?.dataTable?.rows.map((r) => [for (final c in r.cells) c.value]).toList();
    final table = rows == null
        ? null
        : [for (final r in rows.skip(1)) {for (var i = 0; i < r.length; i++) rows.first[i]: r[i]}];
    await fn(t, [for (var i = 1; i <= match.groupCount; i++) match.group(i)!], table);
  }
}

List<m.Pickle> parsePickles(String source, String uri) {
  final envelopes = generateMessages(
    source,
    uri,
    GherkinOptions(includeSource: false, includeGherkinDocument: false, includePickles: true),
  );
  final errors = [for (final e in envelopes) if (e.parseError != null) e.parseError!.message];
  if (errors.isNotEmpty) throw FormatException('$uri 解析失敗：\n${errors.join('\n')}');
  return [for (final e in envelopes) if (e.pickle != null) e.pickle!];
}

void runFeature(
  String source,
  String uri,
  Steps steps, {
  Future<void> Function(WidgetTester t)? before,
  Future<void> Function(WidgetTester t)? after,
  bool Function(String name)? only,
}) {
  final pickles = parsePickles(source, uri).where((p) => only == null || only(p.name)).toList();
  group(uri, () {
    for (final (i, p) in pickles.indexed) {
      testWidgets('${p.name} #${i + 1}', (t) async {
        final watch = Stopwatch()..start();
        await before?.call(t);
        try {
          for (final s in p.steps) {
            await steps.run(t, s);
          }
        } finally {
          await after?.call(t);
          // ignore: avoid_print
          print('SCENARIO_MS ${watch.elapsedMilliseconds} ${p.name}');
        }
      });
    }
  });
}
