#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
MAIN_SHA=903f2339a7268d72a83e2f2c02ed326d13d7b4b0
RELEASE_SHA=7ce5d79cc96c507d88815bfb5b2711f6a35fe29e

check_head() {
  local path=$1
  local expected=$2
  local actual

  actual=$(git -C "$path" rev-parse HEAD)
  if [[ "$actual" != "$expected" ]]; then
    printf '%s: expected %s, got %s\n' "$path" "$expected" "$actual" >&2
    return 1
  fi

  if git -C "$path" submodule status --recursive | grep -Eq '^[+-U]'; then
    printf '%s: submodule state does not match its pinned gitlinks\n' "$path" >&2
    return 1
  fi
}

check_head "$ROOT/PX4-Autopilot-current-main" "$MAIN_SHA"
check_head "$ROOT/PX4-Autopilot-current-release-1.18" "$RELEASE_SHA"
check_head "$ROOT/PX4-Autopilot-current-main-test" "$MAIN_SHA"
check_head "$ROOT/PX4-Autopilot-current-release-test" "$RELEASE_SHA"

git -C "$ROOT/PX4-Autopilot-current-main" diff --quiet
git -C "$ROOT/PX4-Autopilot-current-release-1.18" diff --quiet

grep -q 'mavlink_signing_security_tests.cpp' \
  "$ROOT/PX4-Autopilot-current-main-test/platforms/posix/CMakeLists.txt"
grep -q 'crossProtocolSharedUnionOobTest' \
  "$ROOT/PX4-Autopilot-current-release-test/src/lib/rc/rc_tests/RCTest.cpp"

printf 'source pins, submodules, clean baselines, and test instrumentation: OK\n'
