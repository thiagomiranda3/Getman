#!/usr/bin/env bash
# The watchdog owns the loopback fixture, Flutter and any power assertion.
set -euo pipefail
cd "$(dirname "$0")/.."
target="${1:-integration_test/scripts_flows_test.dart}"
if [[ $# -gt 0 ]]; then shift; fi
test_runner=(fvm)
if command -v caffeinate >/dev/null 2>&1; then
  test_runner=(caffeinate -di fvm)
fi
export GETMAN_TEST_WINDOW=1
export GETMAN_TEST_APP="$PWD/build/macos/Build/Products/Debug/getman.app"
export PATH="$PWD/integration_test/support/macos_test_bin:$PATH"
exec python3 -B integration_test/support/run_with_watchdog.py "${test_runner[@]}" \
  flutter test "$target" -d macos --no-pub \
  --dart-define=E2E_SLOW_MS="${E2E_SLOW_MS:-0}" "$@"
