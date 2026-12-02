#!/usr/bin/env bash
#
# 啟動後端資料準備的橋接服務：讓員工 App 主線（Dart 寫的步驟）呼叫 BackendChannel。
# 用法： app/bdd-support/run-bridge.sh        （前景執行，Ctrl-C 結束）
# 可覆寫： SEED_BRIDGE_PORT（預設 9098）；資料庫與後端位址沿用 BackendChannel 自己讀的設定。
#
# 只聽 127.0.0.1、沒有驗證、能直接改資料庫：只在本機跑員工 App 驗收時啟動。
# 每次啟動前都重新編譯，避免 BackendChannel 改了、橋接服務還是舊的。
# 用一般的 java -cp 啟動；mvn exec:java 啟動時 DriverManager 找不到 PostgreSQL 驅動。

set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export JAVA_HOME="${JAVA_HOME:-$(/usr/libexec/java_home -v 25)}"

mvn -q -f "$DIR/pom.xml" compile dependency:build-classpath -Dmdep.outputFile="$DIR/target/bridge-classpath.txt" >&2

exec "$JAVA_HOME/bin/java" -cp "$DIR/target/classes:$(cat "$DIR/target/bridge-classpath.txt")" \
  com.athena.bddsupport.bridge.SeedBridge
