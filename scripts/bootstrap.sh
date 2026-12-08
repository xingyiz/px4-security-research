#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
UPSTREAM=${PX4_UPSTREAM:-https://github.com/PX4/PX4-Autopilot.git}
JOBS=${JOBS:-4}
BASE="$ROOT/PX4-Autopilot"
MAIN_SHA=903f2339a7268d72a83e2f2c02ed326d13d7b4b0
RELEASE_SHA=7ce5d79cc96c507d88815bfb5b2711f6a35fe29e

paths=(
  "$BASE"
  "$ROOT/PX4-Autopilot-current-main"
  "$ROOT/PX4-Autopilot-current-release-1.18"
  "$ROOT/PX4-Autopilot-current-main-test"
  "$ROOT/PX4-Autopilot-current-release-test"
)

for path in "${paths[@]}"; do
  if [[ -e "$path" ]]; then
    printf 'refusing to overwrite existing path: %s\n' "$path" >&2
    exit 1
  fi
done

git clone --filter=blob:none "$UPSTREAM" "$BASE"
git -C "$BASE" worktree add --detach "$ROOT/PX4-Autopilot-current-main" "$MAIN_SHA"
git -C "$BASE" worktree add --detach "$ROOT/PX4-Autopilot-current-release-1.18" "$RELEASE_SHA"
git -C "$BASE" worktree add --detach "$ROOT/PX4-Autopilot-current-main-test" "$MAIN_SHA"
git -C "$BASE" worktree add --detach "$ROOT/PX4-Autopilot-current-release-test" "$RELEASE_SHA"

for path in \
  "$ROOT/PX4-Autopilot-current-main" \
  "$ROOT/PX4-Autopilot-current-release-1.18" \
  "$ROOT/PX4-Autopilot-current-main-test" \
  "$ROOT/PX4-Autopilot-current-release-test"; do
  git -C "$path" submodule update --init --recursive --jobs "$JOBS"
done

git -C "$ROOT/PX4-Autopilot-current-main-test" apply "$ROOT/patches/main-security-tests.patch"
git -C "$ROOT/PX4-Autopilot-current-release-test" apply "$ROOT/patches/release-security-tests.patch"

"$ROOT/scripts/verify-pins.sh"
