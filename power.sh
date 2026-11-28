#!/usr/bin/env bash
# Toggle the ht-shell power menu on the running ht-shell instance (bind this in Hyprland).
set -euo pipefail

RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp}"
SIG="${HYPRLAND_INSTANCE_SIGNATURE:-default}"
TRIGGER="$RUNTIME_DIR/ht-bar-$SIG.power"

if ! pgrep -f "ht-shell/main.lua" >/dev/null 2>&1; then
  echo "ht-shell is not running; start it with ./run.sh first." >&2
  exit 1
fi

: > "$TRIGGER"
