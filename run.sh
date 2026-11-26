#!/usr/bin/env bash
# Launch ht-bar. Builds hyprtoolkit-lua once (cached in ~/.cache/ht-bar/result).
#   run.sh            build if needed, then run
#   run.sh --rebuild  force a rebuild (after changing the pins below)
# Env passes through: HT_BAR_CONFIG, HT_BAR_TRACE.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/ht-bar"
DOTS_LOCK="$HERE/../../../nix/flake.lock"

# hyprtoolkit-lua's own flake.lock pins a hyprtoolkit that fails to link
# (UPSTREAM.md #2); 9b4e630 is the revision that builds.
HYPRTOOLKIT_REV="9b4e630443c64026e0d2f28f2e6fb934ea45c2f2"

# Use the system's nixpkgs: the flake's own nixpkgs has an older glibc than the
# host Mesa in /run/opengl-driver, and GBM init aborts (UPSTREAM.md #8).
nixpkgs_ref() {
  if [[ -r "$DOTS_LOCK" ]] && command -v jq >/dev/null; then
    local rev
    rev="$(jq -r '.nodes.nixpkgs.locked.rev // empty' "$DOTS_LOCK")"
    if [[ -n "$rev" ]]; then echo "github:NixOS/nixpkgs/$rev"; return; fi
  fi
  echo "nixpkgs"
}

if [[ "${1:-}" == "--rebuild" || ! -x "$CACHE/result/bin/hyprtoolkit-lua" ]]; then
  mkdir -p "$CACHE"
  echo "ht-bar: building hyprtoolkit-lua (one-time)..." >&2
  nix build --out-link "$CACHE/result" \
    --override-input nixpkgs "$(nixpkgs_ref)" \
    --override-input hyprtoolkit "github:hyprwm/hyprtoolkit/$HYPRTOOLKIT_REV" \
    github:hyprwm/hyprtoolkit-lua
fi

# Build the tiny unixsock.so helper for native Lua D-Bus / backend:addFd integration.
if [[ -f "$HERE/lib/unixsock.c" ]] && [[ "${1:-}" == "--rebuild" || ! -f "$CACHE/unixsock.so" || "$HERE/lib/unixsock.c" -nt "$CACHE/unixsock.so" ]]; then
  mkdir -p "$CACHE"
  LUA_LIB="$(ldd "$CACHE/result/bin/hyprtoolkit-lua" | awk '/liblua\.so/{if (!found) { print $3; found=1 }}')"
  LUA_INC="$(dirname "$(dirname "$LUA_LIB")")/include"
  if command -v cc >/dev/null 2>&1; then
    cc -O2 -shared -fPIC -I"$LUA_INC" "$HERE/lib/unixsock.c" -o "$CACHE/unixsock.so.tmp" && mv -f "$CACHE/unixsock.so.tmp" "$CACHE/unixsock.so"
  elif command -v nix >/dev/null 2>&1; then
    nix shell nixpkgs#gcc -c gcc -O2 -shared -fPIC -I"$LUA_INC" "$HERE/lib/unixsock.c" -o "$CACHE/unixsock.so.tmp" && mv -f "$CACHE/unixsock.so.tmp" "$CACHE/unixsock.so"
  fi
fi

export LUA_CPATH="$CACHE/?.so;${LUA_CPATH:-}"
exec "$CACHE/result/bin/hyprtoolkit-lua" "$HERE/main.lua"
