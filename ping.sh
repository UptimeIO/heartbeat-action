#!/usr/bin/env bash
# Sends one heartbeat ping to UptimeIO. Configured through environment variables:
#   HB_URL            heartbeat URL (required)
#   HB_STATUS         start | success | failure | cancelled (default: success)
#   HB_EXIT_CODE      optional integer, sent as exit_code on success and failure
#   HB_FAIL_ON_ERROR  true | false (default: false)
set -euo pipefail

# Print a GitHub Actions error annotation.
error() { echo "::error::$*"; }

# Print a GitHub Actions warning annotation.
warn() { echo "::warning::$*"; }

# Print a GitHub Actions notice annotation.
notice() { echo "::notice::$*"; }

# Stop with a configuration error. These always fail the step.
die() {
  error "$*"
  exit 1
}

# Check that the URL is https (or plain http on 127.0.0.1/localhost, for tests).
validate_url() {
  local url="$1"
  [ -n "$url" ] || die "The 'url' input is empty. Pass your heartbeat URL, for example from a secret. Secrets are not available to workflows triggered by pull requests from forks."
  case "$url" in
    *[[:space:]]*) die "The heartbeat URL contains whitespace. Check the secret for a trailing space or newline." ;;
    *\?* | *\#*) die "The heartbeat URL must not contain a query string or fragment. Use the 'exit-code' input instead." ;;
  esac
  if [[ ! "$url" =~ ^https:// ]] && [[ ! "$url" =~ ^http://(127\.0\.0\.1|localhost)([:/]|$) ]]; then
    die "The heartbeat URL must start with https://. Copy the full URL from the heartbeat monitor in UptimeIO."
  fi
}

# Check that the status is one of the supported values.
validate_status() {
  case "$1" in
    start | success | failure | cancelled) ;;
    *) die "Unknown status '$1'. Use start, success, failure or cancelled." ;;
  esac
}

# Check that the exit code is empty or an integer.
validate_exit_code() {
  [[ -z "$1" || "$1" =~ ^-?[0-9]+$ ]] || die "The 'exit-code' input must be an integer, got '$1'."
}

# Check that fail-on-error is true or false.
validate_fail_on_error() {
  case "$1" in
    true | false) ;;
    *) die "The 'fail-on-error' input must be true or false, got '$1'." ;;
  esac
}

# Build the request URL for a status and optional exit code.
build_url() {
  local base="${1%/}" status="$2" exit_code="$3" path=""
  case "$status" in
    start) echo "$base/start"; return ;;
    failure) path="/fail" ;;
  esac
  if [ -n "$exit_code" ]; then
    echo "$base$path?exit_code=$exit_code"
  else
    echo "$base$path"
  fi
}

# Print a fix-oriented message for a failed ping.
describe_failure() {
  local http_code="$1" curl_status="$2"
  case "$http_code" in
    404) echo "Heartbeat ping returned HTTP 404. The heartbeat URL is wrong or the monitor was deleted. Copy the URL from the heartbeat monitor in UptimeIO again." ;;
    429) echo "Heartbeat ping returned HTTP 429. The rate limit was hit: at most 3 pings per 30 seconds per URL, and the Free plan also allows 1 per 120 seconds. Check your plan limits and avoid pinging the same URL from several jobs." ;;
    400) echo "Heartbeat ping returned HTTP 400. The request was rejected as invalid. Check that 'exit-code' is an integer." ;;
    000) echo "Heartbeat ping could not reach UptimeIO (curl exit $curl_status). Check the runner's network access; the ping was retried before giving up." ;;
    *) echo "Heartbeat ping failed with HTTP $http_code (curl exit $curl_status). If this persists, check the heartbeat monitor in UptimeIO." ;;
  esac
}

# Send the request, print the HTTP status code on stdout and return curl's exit status.
send_ping() {
  local url="$1" code status=0
  code="$(curl -fsS --max-time 10 --retry 3 -o /dev/null -w '%{http_code}' "$url")" || status=$?
  echo "$code"
  return "$status"
}

# Run the whole ping: validate, mask, map status, send, report.
main() {
  local url="${HB_URL:-}" status="${HB_STATUS:-success}" exit_code="${HB_EXIT_CODE:-}" fail_on_error="${HB_FAIL_ON_ERROR:-false}"
  [ -n "$status" ] || status="success"
  [ -n "$fail_on_error" ] || fail_on_error="false"

  validate_url "$url"
  echo "::add-mask::$url"
  validate_status "$status"
  validate_exit_code "$exit_code"
  validate_fail_on_error "$fail_on_error"

  if [ "$status" = "cancelled" ]; then
    notice "Workflow was cancelled. No heartbeat sent; a cancelled run is not reported as a failure."
    return 0
  fi

  local target http_code="000" curl_status=0
  target="$(build_url "$url" "$status" "$exit_code")"
  http_code="$(send_ping "$target" 2> /dev/null)" || curl_status=$?
  if [ "$curl_status" -eq 0 ]; then
    echo "Heartbeat '$status' sent (HTTP $http_code)."
    return 0
  fi

  local message
  message="$(describe_failure "$http_code" "$curl_status")"
  if [ "$fail_on_error" = "true" ]; then
    error "$message"
    return 1
  fi
  warn "$message The workflow was not failed because 'fail-on-error' is false."
  return 0
}

main "$@"
