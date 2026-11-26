#!/usr/bin/env bash
# Drive the pointer repros on eDP-1 (bar = bottom 32px, y 1048..1080).
# usage: drive.sh <hyprtoolkit-lua runner> <case: 05|07|12|13>
set -u
R=$1; CASE=$2; N=${3:-1}
HERE=$(cd "$(dirname "$0")" && pwd)
W=~/.cache/ht-bar/wlrctl/bin/wlrctl; G=~/.cache/ht-bar/grim/bin/grim
export REPRO_OUTPUT=eDP-1
Y=1064
mv() { hyprctl dispatch "hl.dsp.cursor.move({x=$1, y=$2})" >/dev/null; }
wait_layer() {
  for _ in $(seq 1 50); do
    hyprctl layers -j | jq -e '[.. | objects | select(.namespace? == "ht-repro")] | length > 0' >/dev/null && return
    sleep 0.1
  done
  echo "layer never mapped"; exit 1
}
LOG=$(mktemp)
start() { mv 900 500; sleep 0.2; ( REPRO_MS=${1:-8000} timeout 30 "$R" "$HERE/$2" > "$LOG" 2>&1; echo "exit=$?" >> "$LOG" ) & wait_layer; sleep 0.4; }
finish() { mv 900 500; wait; grep -v '^\[\|DEBUG\|dmabuf\|^$' "$LOG"; rm -f "$LOG"; }

case $CASE in
05) start 4000 r05-buttons.lua
    mv 200 $Y; sleep 0.2
    for b in left right middle side extra forward back; do echo "-- wlrctl click $b: $($W pointer click $b 2>&1)"; sleep 0.2; done
    finish ;;
07) start 5000 r07-no-bubble.lua
    mv 20 $Y; sleep 0.2; mv 100 $Y; sleep 0.2; $W pointer click left; sleep 0.2   # A: parent edge, then child
    mv 220 $Y; sleep 0.2; mv 300 $Y; sleep 0.2; $W pointer click left; sleep 0.2  # B: parent edge, then tooltip child
    mv 900 500; sleep 0.3
    finish ;;
12) start 8000 r12-tooltip-crash.lua
    mv 150 $Y; sleep 0.1; sleep 1.6   # tooltip opens
    $G -g "0,1000 400x80" ${TMPDIR:-/tmp}/ht-repro-tooltip.png
    for _ in $(seq 1 40); do $W pointer move -1 0; sleep 0.03; done; sleep 0.4   # walk off the tooltip
    pgrep -f "$HERE/r12-tooltip-crash.lua" >/dev/null && echo "alive (not reproduced)" || echo "crashed after leaving the tooltip"
    finish ;;
13) start 3000 r13-enter-leave.lua
    mv 50 $Y; sleep 0.3; mv 150 $Y; sleep 0.3; mv 50 $Y; sleep 0.3
    finish ;;
esac
