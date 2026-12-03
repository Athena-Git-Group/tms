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
#   UDID              模擬器（預設：第一台已開機的；都沒開就用名字是 iPhone 17 的那台）
#   BACKEND_URL       App 連的後端，也是橋接服務準備資料時呼叫的後端；預設 http://127.0.0.1:8080
#   BACKEND_DB_URL    橋接服務清空與準備資料用的資料庫；預設 jdbc:postgresql://127.0.0.1:5433/tms。
#                     改了 BACKEND_URL 就要一起給，不然 App 連一個後端、資料卻準備在另一個資料庫，腳本會直接拒絕。
#   SEED_BRIDGE_PORT  預設 9098
#   SEED_BRIDGE_TOKEN 呼叫橋接服務要帶的 token；預設每一輪隨機產生，同時交給橋接服務與 App。
#
# 橋接服務：這個埠沒有橋接服務時，這支腳本啟動一個（帶上面的後端、資料庫位址與 token），結束時只關掉它自己
# 啟動的那一個。這個埠已經有橋接服務時直接沿用，但要先用 SEED_BRIDGE_TOKEN 帶當初啟動它的那組 token，
# 對不上就停下來；沿用時它連哪個後端與資料庫，以當初啟動它時的設定為準。

set -uo pipefail

MOBILE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$MOBILE_DIR/../.." && pwd)"
DEFAULT_BACKEND_URL="http://127.0.0.1:8080"
BACKEND_URL="${BACKEND_URL:-$DEFAULT_BACKEND_URL}"
SEED_BRIDGE_PORT="${SEED_BRIDGE_PORT:-9098}"
SEED_BRIDGE_TOKEN="${SEED_BRIDGE_TOKEN:-$(od -An -tx1 -N16 /dev/urandom | tr -d ' \n')}"
FEATURES="${1:-}"
LOG_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tms-app-bdd-main.XXXXXX")"
BRIDGE_PID=""

log() { printf '[run-bdd] %s\n' "$*" >&2; }

# 橋接服務在自己的行程群組裡啟動（群組編號就是 BRIDGE_PID），關的時候整個群組一起關：
# run-bridge.sh 先跑 mvn 編譯（底下還有 java 子行程）再 exec 成 java，不論停在哪一段都收得掉，
# 也不會碰到這個埠上其他不相干的服務。
cleanup() {
  if [ -n "$BRIDGE_PID" ]; then
    log "關掉這次啟動的橋接服務"
    kill -TERM -- "-$BRIDGE_PID" 2>/dev/null
    for _ in $(seq 1 20); do
      pgrep -g "$BRIDGE_PID" >/dev/null 2>&1 || break
      sleep 0.5
    done
    if pgrep -g "$BRIDGE_PID" >/dev/null 2>&1; then
      log "橋接服務 10 秒內沒有結束，強制關掉"
      kill -KILL -- "-$BRIDGE_PID" 2>/dev/null
    fi
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [ "$BACKEND_URL" != "$DEFAULT_BACKEND_URL" ] && [ -z "${BACKEND_DB_URL:-}" ]; then
  log "BACKEND_URL 改成 ${BACKEND_URL}，但沒有給 BACKEND_DB_URL。橋接服務會照預設清空與準備 127.0.0.1:5433 的資料庫，跟 App 連的後端對不上；請一起指定 BACKEND_DB_URL。"
  exit 2
fi
BACKEND_DB_URL="${BACKEND_DB_URL:-jdbc:postgresql://127.0.0.1:5433/tms}"

log "1/5 後端就緒檢查：${BACKEND_URL}"
if [ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 "${BACKEND_URL}/api/v1/pool" || true)" = "000" ]; then
  log "後端沒有回應。啟動方式見這支腳本開頭的註解。"
  exit 2
fi

log "2/5 橋接服務（127.0.0.1:${SEED_BRIDGE_PORT}）"
if curl -s --max-time 2 "http://127.0.0.1:${SEED_BRIDGE_PORT}/health" | grep -q ok; then
  # 空的呼叫：token 對就回 400（找不到方法），不對就回 401，不會動到資料。
  PROBE="$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 -X POST \
    -H "X-Seed-Bridge-Token: ${SEED_BRIDGE_TOKEN}" -H 'Content-Type: application/json' -d '{}' \
    "http://127.0.0.1:${SEED_BRIDGE_PORT}/call" || true)"
  case "$PROBE" in
    400) log "已經有一個在跑，直接用；它連的後端與資料庫以當初啟動它時的設定為準" ;;
    401)
      log "這個埠上已經有橋接服務，但 token 對不上。用 SEED_BRIDGE_TOKEN 帶當初啟動它的那組，或先把它關掉。"
      exit 2 ;;
    *)
      log "127.0.0.1:${SEED_BRIDGE_PORT} 上的服務不像橋接服務（試呼叫得到 HTTP ${PROBE}），換一個 SEED_BRIDGE_PORT。"
      exit 2 ;;
  esac
else
  # set -m 只包住這一行：讓橋接服務自成一個行程群組，cleanup 才能連 mvn／java 子行程一起關。
  set -m
  SEED_BRIDGE_PORT="$SEED_BRIDGE_PORT" SEED_BRIDGE_TOKEN="$SEED_BRIDGE_TOKEN" \
    BACKEND_URL="$BACKEND_URL" BACKEND_DB_URL="$BACKEND_DB_URL" \
    "$REPO_DIR/app/bdd-support/run-bridge.sh" >"$LOG_DIR/bridge.log" 2>&1 &
  BRIDGE_PID=$!
  set +m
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
  --dart-define=SEED_BRIDGE_TOKEN="${SEED_BRIDGE_TOKEN}" \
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
