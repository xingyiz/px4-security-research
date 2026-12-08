#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
MAVLINK_ROOT="$ROOT/PX4-Autopilot-current-main/src/modules/mavlink/mavlink"
SOURCE="$ROOT/reproducers/mavlink-signing-restart.c"
if [[ -n "${CC:-}" ]]; then
  COMPILER=$CC
elif [[ -x /opt/homebrew/bin/gcc-15 ]]; then
  COMPILER=/opt/homebrew/bin/gcc-15
elif [[ -x /opt/homebrew/opt/llvm/bin/clang ]]; then
  COMPILER=/opt/homebrew/opt/llvm/bin/clang
else
  COMPILER=cc
fi
PYTHON=${PYTHON:-python3}
WORK=$(mktemp -d "${TMPDIR:-/tmp}/px4-mavlink-replay.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

if [[ ! -f "$MAVLINK_ROOT/message_definitions/v1.0/development.xml" ]]; then
  printf 'missing pinned PX4 source; run ./scripts/bootstrap.sh first\n' >&2
  exit 1
fi

(
  cd "$MAVLINK_ROOT"
  PYTHONPATH=pymavlink "$PYTHON" -m pymavlink.tools.mavgen \
    --lang=C \
    --wire-protocol=2.0 \
    --output "$WORK/include" \
    message_definitions/v1.0/development.xml >/dev/null
)

"$COMPILER" -std=c11 -Wall -Wextra -Wno-address-of-packed-member \
  -I "$WORK/include" "$SOURCE" -o "$WORK/replay"
"$WORK/replay"
