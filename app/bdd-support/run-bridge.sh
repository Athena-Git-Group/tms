#!/usr/bin/env bash
#
# 啟動後端資料準備的橋接服務：讓員工 App 主線（Dart 寫的步驟）呼叫 BackendChannel。
# 用法： app/bdd-support/run-bridge.sh        （前景執行，Ctrl-C 結束）
# 可覆寫：
#   SEED_BRIDGE_PORT   預設 9098
#   SEED_BRIDGE_TOKEN  呼叫 /call 時要帶的 token；沒給就隨機產生一組並印出來。
#                      自己另外啟動、要給 run-bdd.sh 沿用時，兩邊帶同一組。
#   BACKEND_URL        轉成 -Dbackend.base.url；沒給就用 BackendChannel 的預設 http://127.0.0.1:8080
#   BACKEND_DB_URL     轉成 -Dbackend.db.url；沒給就用 BackendChannel 的預設 jdbc:postgresql://127.0.0.1:5433/tms
#
# 只聽 127.0.0.1、能直接改資料庫：只在本機跑員工 App 驗收時啟動。/call 沒帶正確 token 一律回 401。
# 一律用 JDK 25，不沿用 shell 裡已經匯出的別版 JAVA_HOME。
# 每次啟動前都重新編譯，避免 BackendChannel 改了、橋接服務還是舊的。
# 用一般的 java -cp 啟動；mvn exec:java 啟動時 DriverManager 找不到 PostgreSQL 驅動。

set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

JAVA_HOME="$(/usr/libexec/java_home -v 25 2>/dev/null || true)"
if [ -z "$JAVA_HOME" ] || ! "$JAVA_HOME/bin/java" -version 2>&1 | grep -q 'version "25'; then
  echo "[run-bridge] 找不到 JDK 25（/usr/libexec/java_home -v 25 給的是「${JAVA_HOME:-沒有結果}」）。橋接服務要用 JDK 25 編譯與執行，不會改用別的版本。" >&2
  exit 2
fi
export JAVA_HOME

if [ -z "${SEED_BRIDGE_TOKEN:-}" ]; then
  SEED_BRIDGE_TOKEN="$(od -An -tx1 -N16 /dev/urandom | tr -d ' \n')"
  echo "[run-bridge] 這次的 SEED_BRIDGE_TOKEN=${SEED_BRIDGE_TOKEN}" >&2
fi
export SEED_BRIDGE_TOKEN

BACKEND_PROPS=()
if [ -n "${BACKEND_URL:-}" ]; then
  BACKEND_PROPS+=("-Dbackend.base.url=${BACKEND_URL}")
fi
if [ -n "${BACKEND_DB_URL:-}" ]; then
  BACKEND_PROPS+=("-Dbackend.db.url=${BACKEND_DB_URL}")
fi

mvn -q -f "$DIR/pom.xml" compile dependency:build-classpath -Dmdep.outputFile="$DIR/target/bridge-classpath.txt" >&2

exec "$JAVA_HOME/bin/java" ${BACKEND_PROPS[@]+"${BACKEND_PROPS[@]}"} \
  -cp "$DIR/target/classes:$(cat "$DIR/target/bridge-classpath.txt")" \
  com.athena.bddsupport.bridge.SeedBridge
