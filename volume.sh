#!/usr/bin/env bash
# Toggle the ht-shell audio & volume panel on the running ht-shell instance.
set -euo pipefail

RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp}"
SIG="${HYPRLAND_INSTANCE_SIGNATURE:-default}"
TRIGGER="$RUNTIME_DIR/ht-bar-$SIG.audio"

if ! pgrep -f "ht-shell/main.lua" >/dev/null 2>&1; then
  echo "ht-shell is not running; start it with ./run.sh first." >&2
  exit 1
fi

: > "$TRIGGER"
