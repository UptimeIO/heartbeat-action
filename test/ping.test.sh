#!/usr/bin/env bash
# Plain-bash tests for ping.sh. A fake curl on PATH records its arguments
# and returns a configurable HTTP code and exit status.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PING="$ROOT/ping.sh"
TOKEN="s3cr3t-token-abc123"
BASE="https://heartbeat.uptimeio.com/heartbeat/$TOKEN"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/bin"

# Fake curl: logs one line of args per call, prints FAKE_HTTP_CODE, exits FAKE_CURL_EXIT.
cat > "$WORK/bin/curl" <<'FAKE'
#!/usr/bin/env bash
echo "$*" >> "$FAKE_CALLS"
printf '%s' "${FAKE_HTTP_CODE:-200}"
exit "${FAKE_CURL_EXIT:-0}"
FAKE
chmod +x "$WORK/bin/curl"

PASS=0
FAIL=0
OUT="" ERR="" RC=0

# Run ping.sh with the given VAR=value pairs; sets OUT, ERR, RC and resets the call log.
run_ping() {
  : > "$WORK/calls"
  RC=0
  env -i PATH="$WORK/bin:$PATH" FAKE_CALLS="$WORK/calls" \
    HB_URL="$BASE" HB_STATUS="success" HB_EXIT_CODE="" HB_FAIL_ON_ERROR="false" \
    "$@" bash "$PING" > "$WORK/out" 2> "$WORK/err" || RC=$?
  OUT="$(cat "$WORK/out")"
  ERR="$(cat "$WORK/err")"
}

# Report one assertion result.
check() {
  local name="$1" ok="$2"
  if [ "$ok" = "1" ]; then
    PASS=$((PASS + 1)); echo "ok   - $name"
  else
    FAIL=$((FAIL + 1)); echo "FAIL - $name"
    echo "       rc=$RC calls=$(tr '\n' '|' < "$WORK/calls")"
    echo "       stdout=$OUT"
    echo "       stderr=$ERR"
  fi
}

# Assert the last curl call ended with the given URL.
assert_url() {
  local name="$1" want="$2" got
  got="$(tail -n 1 "$WORK/calls" | awk '{print $NF}')"
  if [ "$got" = "$want" ]; then check "$name" 1; else check "$name (got $got)" 0; fi
}

# Assert no curl call was made.
assert_no_call() {
  if [ ! -s "$WORK/calls" ]; then check "$1" 1; else check "$1" 0; fi
}

# Assert the combined output contains a substring.
assert_output_has() {
  case "$OUT$ERR" in *"$2"*) check "$1" 1 ;; *) check "$1" 0 ;; esac
}

# Assert the exit status equals the expected value.
assert_rc() {
  if [ "$RC" = "$2" ]; then check "$1" 1; else check "$1 (rc=$RC)" 0; fi
}

# --- status mapping ---------------------------------------------------------
run_ping HB_STATUS=start
assert_url "start -> /start" "$BASE/start"
assert_rc "start exits 0" 0

run_ping HB_STATUS=success
assert_url "success -> base url" "$BASE"

run_ping HB_STATUS=failure
assert_url "failure -> /fail" "$BASE/fail"

run_ping HB_STATUS=cancelled
assert_no_call "cancelled sends nothing"
assert_rc "cancelled exits 0" 0
assert_output_has "cancelled logs a notice" "::notice::"

run_ping HB_STATUS=bogus
assert_rc "unknown status rejected" 1
assert_no_call "unknown status sends nothing"
assert_output_has "unknown status error is an annotation" "::error::"

run_ping HB_STATUS=""
assert_url "empty status defaults to success" "$BASE"

run_ping "HB_URL=$BASE/"
assert_url "trailing slash is not doubled" "$BASE"

# --- exit-code --------------------------------------------------------------
run_ping HB_STATUS=failure HB_EXIT_CODE=2
assert_url "exit-code appended on failure" "$BASE/fail?exit_code=2"

run_ping HB_STATUS=success HB_EXIT_CODE=0
assert_url "exit-code 0 appended on success" "$BASE?exit_code=0"

run_ping HB_STATUS=start HB_EXIT_CODE=3
assert_url "exit-code ignored for start" "$BASE/start"

run_ping HB_EXIT_CODE=abc
assert_rc "non-integer exit-code rejected" 1
assert_no_call "invalid exit-code sends nothing"

run_ping "HB_EXIT_CODE=1;rm"
assert_rc "exit-code with shell chars rejected" 1

# --- url validation ---------------------------------------------------------
run_ping "HB_URL=http://heartbeat.uptimeio.com/heartbeat/$TOKEN"
assert_rc "http url rejected" 1
assert_no_call "http url sends nothing"

run_ping "HB_URL=ftp://example.com/x"
assert_rc "non-http scheme rejected" 1

run_ping HB_URL=
assert_rc "empty url rejected" 1

run_ping "HB_URL=$BASE "
assert_rc "trailing space rejected" 1

run_ping "HB_URL=$BASE?x=1"
assert_rc "query string in url rejected" 1

run_ping HB_URL=http://127.0.0.1:8080/heartbeat/tok
assert_url "http://127.0.0.1 allowed" "http://127.0.0.1:8080/heartbeat/tok"

run_ping HB_URL=http://localhost:8080/heartbeat/tok
assert_url "http://localhost allowed" "http://localhost:8080/heartbeat/tok"

run_ping HB_URL=http://localhost.evil.com/heartbeat/tok
assert_rc "localhost lookalike rejected" 1

# --- secrecy ----------------------------------------------------------------
for scenario in "HB_STATUS=success" "HB_STATUS=failure" "HB_STATUS=cancelled" "HB_STATUS=bogus" \
                "HB_STATUS=success FAKE_HTTP_CODE=500" "HB_STATUS=success FAKE_HTTP_CODE=404" \
                "HB_STATUS=success FAKE_HTTP_CODE=429" "HB_STATUS=success FAKE_CURL_EXIT=28 FAKE_HTTP_CODE=000"; do
  # shellcheck disable=SC2086
  run_ping $scenario
  visible="$(printf '%s\n%s\n' "$OUT" "$ERR" | grep -v '^::add-mask::' || true)"
  case "$visible" in
    *"$TOKEN"*) check "token not printed ($scenario)" 0 ;;
    *) check "token not printed ($scenario)" 1 ;;
  esac
done

run_ping HB_STATUS=success
assert_output_has "url is masked" "::add-mask::$BASE"

# --- fail-on-error ----------------------------------------------------------
run_ping FAKE_HTTP_CODE=500 FAKE_CURL_EXIT=22
assert_rc "HTTP 500 with fail-on-error=false exits 0" 0
assert_output_has "HTTP 500 emits a warning" "::warning::"

run_ping FAKE_HTTP_CODE=500 FAKE_CURL_EXIT=22 HB_FAIL_ON_ERROR=true
assert_rc "HTTP 500 with fail-on-error=true exits 1" 1
assert_output_has "HTTP 500 emits an error" "::error::"

run_ping FAKE_HTTP_CODE=000 FAKE_CURL_EXIT=6
assert_rc "network failure with fail-on-error=false exits 0" 0
assert_output_has "network failure warns" "::warning::"

run_ping FAKE_HTTP_CODE=000 FAKE_CURL_EXIT=6 HB_FAIL_ON_ERROR=true
assert_rc "network failure with fail-on-error=true exits 1" 1

run_ping HB_FAIL_ON_ERROR=maybe
assert_rc "invalid fail-on-error rejected" 1

# --- messages ---------------------------------------------------------------
run_ping FAKE_HTTP_CODE=429 FAKE_CURL_EXIT=22
assert_output_has "429 mentions rate limit" "rate limit"
assert_output_has "429 suggests plan limits" "plan"

run_ping FAKE_HTTP_CODE=404 FAKE_CURL_EXIT=22
assert_output_has "404 says the url is wrong" "URL"
assert_output_has "404 suggests checking the heartbeat URL" "heartbeat"

run_ping FAKE_HTTP_CODE=400 FAKE_CURL_EXIT=22
assert_output_has "400 reports the status code" "HTTP 400"

# --- curl flags -------------------------------------------------------------
run_ping
flags="$(cat "$WORK/calls")"
case "$flags" in
  *"--max-time 10"*"--retry 3"*) check "curl uses timeout and retry" 1 ;;
  *) check "curl uses timeout and retry" 0 ;;
esac
case "$flags" in
  *"--retry-all-errors"*) check "curl does not retry 4xx" 0 ;;
  *) check "curl does not retry 4xx" 1 ;;
esac

echo
echo "Passed: $PASS, Failed: $FAIL"
[ "$FAIL" -eq 0 ]
