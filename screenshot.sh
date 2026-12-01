#!/usr/bin/env bash
# Trigger the ht-shell screenshot & annotation overlay (no args),
# or run in headless CLI mode for agents/scripts when flags are passed.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: screenshot.sh [OPTIONS]

With no options, opens the interactive ht-shell screenshot & annotation overlay.

Headless / agent options:
  --focused             Capture the currently focused monitor (default if another mode isn't set)
  -o, --output <name>   Capture a specific output/monitor (e.g. eDP-1, HDMI-A-3)
  --all                 Capture all outputs combined
  -w, --window          Capture the active Hyprland window
  -g, --region <geom>   Capture a region ("x,y,w,h" or "x,y WxH")
  -f, --out <path>      Output PNG path (default: /tmp/ht-screenshot-<ts>-<pid>.png)
  -c, --copy            Also copy the captured PNG to the clipboard (wl-copy)
  -d, --delay <sec>     Sleep <sec> seconds before capturing
  -l, --level <0-9>     PNG compression level for grim (default: 1)
  -h, --help            Show this help

Prints the saved PNG path to stdout in headless mode.
EOF
}

# Interactive mode when called with no arguments.
if [[ $# -eq 0 ]]; then
  RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp}"
  SIG="${HYPRLAND_INSTANCE_SIGNATURE:-default}"
  TRIGGER="$RUNTIME_DIR/ht-bar-$SIG.screenshot"

  if ! pgrep -f "ht-shell.*/main.lua" >/dev/null 2>&1; then
    echo "ht-shell is not running; start it with ./run.sh first." >&2
    exit 1
  fi

  : > "$TRIGGER"
  exit 0
fi

MODE=""
TARGET=""
OUT=""
COPY=0
DELAY=""
LEVEL=1

while [[ $# -gt 0 ]]; do
  case "$1" in
    --focused)
      MODE="focused"
      shift
      ;;
    -o|--output)
      MODE="output"
      TARGET="${2:-}"
      [[ -n "$TARGET" ]] || { echo "error: --output requires a monitor name" >&2; exit 2; }
      shift 2
      ;;
    --all)
      MODE="all"
      shift
      ;;
    -w|--window)
      MODE="window"
      shift
      ;;
    -g|--region)
      MODE="region"
      TARGET="${2:-}"
      [[ -n "$TARGET" ]] || { echo "error: --region requires geometry" >&2; exit 2; }
      shift 2
      ;;
    -f|--out)
      OUT="${2:-}"
      [[ -n "$OUT" ]] || { echo "error: --out requires a file path" >&2; exit 2; }
      shift 2
      ;;
    -c|--copy)
      COPY=1
      shift
      ;;
    -d|--delay)
      DELAY="${2:-}"
      [[ -n "$DELAY" ]] || { echo "error: --delay requires seconds" >&2; exit 2; }
      shift 2
      ;;
    -l|--level)
      LEVEL="${2:-}"
      [[ -n "$LEVEL" ]] || { echo "error: --level requires 0-9" >&2; exit 2; }
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

MODE="${MODE:-focused}"

if [[ -n "$DELAY" ]]; then
  sleep "$DELAY"
fi

if [[ -z "$OUT" ]]; then
  OUT="/tmp/ht-screenshot-$(date +%s)-$$.png"
fi
mkdir -p "$(dirname "$OUT")"

GRIM_ARGS=(-l "$LEVEL")

case "$MODE" in
  focused)
    MON="$(hyprctl monitors -j | python3 -c 'import sys,json; ms=json.load(sys.stdin); print(next((m["name"] for m in ms if m.get("focused")), ms[0]["name"] if ms else ""))')"
    [[ -n "$MON" ]] || { echo "error: no active monitor found" >&2; exit 1; }
    GRIM_ARGS+=(-o "$MON")
    ;;
  output)
    GRIM_ARGS+=(-o "$TARGET")
    ;;
  all)
    ;;
  window)
    GEOM="$(hyprctl activewindow -j | python3 -c 'import sys,json; w=json.load(sys.stdin); at=w.get("at"); sz=w.get("size"); print(f"{at[0]},{at[1]} {sz[0]}x{sz[1]}" if at and sz else "")')"
    [[ -n "$GEOM" ]] || { echo "error: no active window found" >&2; exit 1; }
    GRIM_ARGS+=(-g "$GEOM")
    ;;
  region)
    if [[ "$TARGET" =~ ^(-?[0-9]+),(-?[0-9]+),([0-9]+),([0-9]+)$ ]]; then
      GEOM="${BASH_REMATCH[1]},${BASH_REMATCH[2]} ${BASH_REMATCH[3]}x${BASH_REMATCH[4]}"
    else
      GEOM="$TARGET"
    fi
    GRIM_ARGS+=(-g "$GEOM")
    ;;
esac

grim "${GRIM_ARGS[@]}" "$OUT"

if [[ "$COPY" -eq 1 ]]; then
  wl-copy -t image/png < "$OUT"
fi

printf '%s\n' "$OUT"
