// 步驟註冊與比對。這支檔不啟動 App，test/bdd_dry_run_test.dart 也載入它。
import 'package:flutter_test/flutter_test.dart';

import 'world.dart';

/// 有表頭的資料表：每一列是「欄名 → 值」。
typedef Table = List<Map<String, String>>;

/// 一句步驟執行時拿到的東西。
class StepContext {
  StepContext(this.t, this.world, this.args, this.rows);

  final WidgetTester t;
  final World world;

  /// 步驟文字裡擷取到的參數，依出現順序。
  final List<String> args;

  /// 資料表的原始列（含第一列）；這句沒有資料表時是 null。
  final List<List<String>>? rows;

  String arg(int index) => args[index];

  /// 把第一列當表頭的資料表；這句沒有資料表就報錯。
  Table get table {
    final all = rows ?? (throw StateError('這句步驟沒有資料表'));
    final header = all.first;
    return [
      for (final row in all.skip(1)) {for (var i = 0; i < header.length; i++) header[i]: row[i]},
    ];
  }
}

/// 資料表某一格的值；沒有這一欄或留白回 null。
String? cell(Map<String, String> row, String column) {
  final value = row[column]?.trim();
  return (value == null || value.isEmpty) ? null : value;
}

/// 資料表的必填欄；留白就報錯。
String requireCell(Map<String, String> row, String column) =>
    cell(row, column) ?? (throw ArgumentError('資料表缺少必填欄位「$column」：$row'));

/// 後端回的 JSON 物件、資料庫查回來的一列。
typedef Json = Map<String, dynamic>;

/// 劇本裡的中文用語照 [table] 換成程式用的值；查不到就報錯並列出合法值。[what] 是這張對照表的名稱。
String lookup(Map<String, String> table, String chinese, String what) =>
    table[chinese.trim()] ?? (throw ArgumentError('認不得的$what「$chinese」（合法值：${table.keys.toList()}）'));

/// 以 `、` 分隔的清單。
List<String> splitList(String text) => [
      for (final part in text.split('、'))
        if (part.trim().isNotEmpty) part.trim(),
    ];

/// 資料表的整數欄；留白回 null。
int? intCell(Map<String, String> row, String column) {
  final value = cell(row, column);
  return value == null ? null : int.parse(value);
}

typedef StepFn = Future<void> Function(StepContext c);

class StepDef {
  StepDef(this.pattern, this.regex, this.fn);

  /// 註冊時寫的句型，報錯時用。
  final String pattern;
  final RegExp regex;
  final StepFn fn;
}

class StepMatch {
  StepMatch(this.def, this.args);

  final StepDef def;
  final List<String> args;
}

class StepRegistry {
  final List<StepDef> defs = [];

  /// 註冊一句步驟。[pattern] 以 `^` 開頭時當正規表示式；否則當 Cucumber expression 的子集：
  /// `{string}` 是雙引號括住的字串、`{int}` 是整數、`{word}` 是不含空白的一段字，其餘照字面比對。
  void def(String pattern, StepFn fn) {
    defs.add(StepDef(pattern, compile(pattern), fn));
  }

  static RegExp compile(String pattern) {
    if (pattern.startsWith('^')) {
      return RegExp(pattern.endsWith(r'$') ? pattern : '$pattern\$');
    }
    final out = StringBuffer('^');
    final token = RegExp(r'\{(string|int|word)\}');
    var last = 0;
    for (final m in token.allMatches(pattern)) {
      out.write(RegExp.escape(pattern.substring(last, m.start)));
      out.write(switch (m.group(1)) {
        'string' => '"([^"]*)"',
        'int' => r'(-?\d+)',
        _ => r'(\S+)',
      });
      last = m.end;
    }
    out
      ..write(RegExp.escape(pattern.substring(last)))
      ..write(r'$');
    return RegExp(out.toString());
  }

  /// 這句步驟文字對到的所有定義；剛好一個才算對。
  List<StepMatch> matches(String text) {
    return [
      for (final def in defs)
        if (def.regex.firstMatch(text) case final m?)
          StepMatch(def, [for (var i = 1; i <= m.groupCount; i++) m.group(i) ?? '']),
    ];
  }

  /// 沒有對應或對到不只一個時的說明；剛好一個時回 null。
  String? problemWith(String text) {
    final hits = matches(text);
    if (hits.isEmpty) return '沒有對應的步驟：$text';
    if (hits.length > 1) {
      return '對到 ${hits.length} 個步驟：$text\n${hits.map((h) => '  - ${h.def.pattern}').join('\n')}';
    }
    return null;
  }
}
