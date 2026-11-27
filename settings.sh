#!/usr/bin/env bash
# Open Settings on the running ht-shell instance (bind this in Hyprland).
set -euo pipefail
RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp}"
SIG="${HYPRLAND_INSTANCE_SIGNATURE:-default}"

if ! pgrep -f 'hyprtoolkit-lua .*ht-shell/main.lua' >/dev/null 2>&1; then
  echo "ht-shell is not running; start it with ./run.sh first." >&2
  exit 1
fi

: > "$RUNTIME_DIR/ht-bar-$SIG.settings"
