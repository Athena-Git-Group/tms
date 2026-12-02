#!/usr/bin/env bash
#
# 跑員工 App 驗收測試的主線（Flutter integration_test）。帶 @appium 的劇本不在這裡跑，見 app/bdd/run-all.sh。
#
# 用法：
#   app/mobile/run-bdd.sh                                  全部
#   app/mobile/run-bdd.sh 待認領                           一個模組
#   app/mobile/run-bdd.sh 待認領/待認領空狀態.feature      一支 feature
#   app/mobile/run-bdd.sh 待認領,推播                      多個，逗號分隔
#   BDD_SCENARIO='阿美打開空的待認領' app/mobile/run-bdd.sh 待認領   只跑名稱含這段文字的劇本
#
# 要先有後端（會清空 tms 這個驗收測試專用的資料庫）：
#   docker compose up -d
#   TMS_DB_URL=jdbc:postgresql://localhost:5433/tms SPRING_PROFILES_ACTIVE=test-support \
#     JAVA_HOME="$(/usr/libexec/java_home -v 25)" ./tms/mvnw -q -f tms/pom.xml spring-boot:run
#
# 可覆寫的環境變數：
#   UDID            模擬器（預設：第一台已開機的；都沒開就用名字是 iPhone 17 的那台）
#   BACKEND_URL     預設 http://127.0.0.1:8080
#   SEED_BRIDGE_PORT 預設 9098；這個埠已經有橋接服務就直接用，沒有才啟動一個並在結束時關掉

set -uo pipefail

MOBILE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$MOBILE_DIR/../.." && pwd)"
BACKEND_URL="${BACKEND_URL:-http://127.0.0.1:8080}"
SEED_BRIDGE_PORT="${SEED_BRIDGE_PORT:-9098}"
FEATURES="${1:-}"
LOG_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tms-app-bdd-main.XXXXXX")"
BRIDGE_PID=""

log() { printf '[run-bdd] %s\n' "$*" >&2; }

cleanup() {
  if [ -n "$BRIDGE_PID" ]; then
    log "關掉這次啟動的橋接服務"
    pkill -P "$BRIDGE_PID" 2>/dev/null
    kill "$BRIDGE_PID" 2>/dev/null
    lsof -ti "tcp:${SEED_BRIDGE_PORT}" 2>/dev/null | xargs kill 2>/dev/null
  fi
}
trap cleanup EXIT

log "1/5 後端就緒檢查：${BACKEND_URL}"
if [ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 "${BACKEND_URL}/api/v1/pool" || true)" = "000" ]; then
  log "後端沒有回應。啟動方式見這支腳本開頭的註解。"
  exit 2
fi

log "2/5 橋接服務（127.0.0.1:${SEED_BRIDGE_PORT}）"
if curl -s --max-time 2 "http://127.0.0.1:${SEED_BRIDGE_PORT}/health" | grep -q ok; then
  log "已經有一個在跑，直接用"
else
  SEED_BRIDGE_PORT="$SEED_BRIDGE_PORT" "$REPO_DIR/app/bdd-support/run-bridge.sh" >"$LOG_DIR/bridge.log" 2>&1 &
  BRIDGE_PID=$!
  for _ in $(seq 1 90); do
    curl -s --max-time 2 "http://127.0.0.1:${SEED_BRIDGE_PORT}/health" | grep -q ok && break
    if ! kill -0 "$BRIDGE_PID" 2>/dev/null; then
      log "橋接服務啟動失敗，log ${LOG_DIR}/bridge.log"
      exit 2
    fi
    sleep 1
  done
  if ! curl -s --max-time 2 "http://127.0.0.1:${SEED_BRIDGE_PORT}/health" | grep -q ok; then
    log "橋接服務 90 秒內沒有就緒，log ${LOG_DIR}/bridge.log"
    exit 2
  fi
fi

log "3/5 模擬器"
if [ -z "${UDID:-}" ]; then
  UDID="$(xcrun simctl list devices booted | sed -nE 's/.*\(([0-9A-F-]{36})\) \(Booted\).*/\1/p' | head -1)"
fi
if [ -z "${UDID:-}" ]; then
  UDID="$(xcrun simctl list devices available | sed -nE 's/^ +iPhone 17 \(([0-9A-F-]{36})\).*/\1/p' | head -1)"
fi
if [ -z "${UDID:-}" ]; then
  log "找不到模擬器，用 UDID=<模擬器> 指定"
  exit 2
fi
xcrun simctl boot "$UDID" 2>/dev/null
xcrun simctl bootstatus "$UDID" >/dev/null 2>&1
log "用模擬器 ${UDID}"

log "4/5 產生 integration_test/features.g.dart"
cd "$MOBILE_DIR" || exit 2
dart run tool/embed_features.dart >&2 || exit 2

# ${} 不能省，也不要把全形標點接在變數後面：macOS 內建的 bash 3.2 會把全形字的位元組併進變數名。
log "5/5 跑劇本 [${FEATURES:-all}]"
STARTED=$(date +%s)
flutter test integration_test/bdd_test.dart -d "$UDID" \
  --dart-define=TEST_BACKDOOR=true \
  --dart-define=API_BASE_URL="${BACKEND_URL}/api/v1" \
  --dart-define=SEED_BRIDGE_URL="http://127.0.0.1:${SEED_BRIDGE_PORT}" \
  --dart-define=BDD_FEATURES="$FEATURES" \
  --dart-define=BDD_SCENARIO="${BDD_SCENARIO:-}" \
  --dart-define=BDD_INCLUDE_APPIUM="${BDD_INCLUDE_APPIUM:-false}" \
  2>&1 | tee "$LOG_DIR/test.log"
TEST_EXIT=${PIPESTATUS[0]}
ELAPSED=$(( $(date +%s) - STARTED ))

# 以 flutter test 自己的判定為準：劇本的步驟都走完之後，框架還會把版面溢出、元件釋放後又被使用這類
# 錯誤算在那個劇本頭上，這些不會出現在 BDD_RESULT。
STEPS_PASSED=$(grep -a -c '^BDD_RESULT pass ' "$LOG_DIR/test.log")
STEPS_FAILED=$(grep -a -c '^BDD_RESULT fail ' "$LOG_DIR/test.log")
PLAN="$(grep -a -m1 '^BDD_PLAN ' "$LOG_DIR/test.log" || echo 'BDD_PLAN missing')"
RAN=$(( STEPS_PASSED + STEPS_FAILED ))
grep -a ' \[E\]$' "$LOG_DIR/test.log" | sed -E 's/^[0-9:]+ \+[0-9]+( ~[0-9]+)? -[0-9]+: //; s/ \[E\]$//' | sort -u > "$LOG_DIR/failed.txt"
FAILED=$(grep -c . "$LOG_DIR/failed.txt")
PASSED=$(( RAN - FAILED ))
log "結果：通過 ${PASSED}、失敗 ${FAILED}，其中步驟都走完才被框架判失敗的有 $(( FAILED - STEPS_FAILED )) 個；${PLAN}；花了 ${ELAPSED} 秒，含建置；exit=${TEST_EXIT}"
if [ "$FAILED" -gt 0 ]; then
  log "失敗的劇本："
  sed 's/^/  /' "$LOG_DIR/failed.txt" >&2
fi
if [ "$TEST_EXIT" -ne 0 ] && [ "$FAILED" -eq 0 ]; then
  log "flutter test 回傳失敗但沒有列出失敗的劇本，請看完整 log"
fi
log "完整 log ${LOG_DIR}/test.log"
exit "$TEST_EXIT"
