#!/usr/bin/env bash
# Launch ht-bar. Builds hyprtoolkit-lua once (cached in ~/.cache/ht-bar/result).
#   run.sh            build if needed, then run
#   run.sh --rebuild  force a rebuild (after changing the pins below)
# Env passes through: HT_BAR_CONFIG, HT_BAR_TRACE.
set -euo pipefail

HERE="$(cd "$(dirname "$(readlink -f "$0")")" && pwd)"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/ht-bar"
DOTS_LOCK="$HERE/../../../nix/flake.lock"

# Pin hyprtoolkit-lua at 9ecd1bc: its lock supplies hyprgraphics 8bd938d (0.8.0+),
# so no hyprgraphics override is needed (hyprtoolkit-lua#11, closed by that commit).
HYPRTOOLKIT_LUA_REV="9ecd1bcca0d14b0488800a0225a119e2d5a35a8c"
# Pin hyprtoolkit at PR #212 (9733214, fixes #210): the Lua lock at 9ecd1bc is still
# at 954ad520 (0.8.0 bump, on top of PR #208's 0afc048b), one commit behind.
# TODO: drop this override once the hyprtoolkit-lua lock includes 9733214 or newer.
HYPRTOOLKIT_REV="9733214b43c147209734bcccb631a105f6310b40"

# Use the system's nixpkgs to match the host Mesa in /run/opengl-driver.
# PR #208 handles GBM startup failures without aborting, but doesn't fix driver compatibility.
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
    "github:hyprwm/hyprtoolkit-lua/$HYPRTOOLKIT_LUA_REV"
fi

# Build tiny native C helpers (unixsock.so for D-Bus, idle_inhibit.so for Wayland/logind idle inhibit).
build_c_helper() {
  local name="$1"
  local extra_flags="${2:-}"
  local src="$HERE/lib/$name.c"
  local dst="$CACHE/$name.so"
  if [[ -f "$src" ]] && [[ "${3:-}" == "--rebuild" || ! -f "$dst" || "$src" -nt "$dst" ]]; then
    mkdir -p "$CACHE"
    local lua_lib lua_inc
    lua_lib="$(ldd "$CACHE/result/bin/hyprtoolkit-lua" | awk '/liblua\.so/{if (!found) { print $3; found=1 }}')"
    lua_inc="$(dirname "$(dirname "$lua_lib")")/include"
    if command -v cc >/dev/null 2>&1; then
      cc -O2 -shared -fPIC -I"$lua_inc" "$src" $extra_flags -o "$dst.tmp" && mv -f "$dst.tmp" "$dst"
    elif command -v nix >/dev/null 2>&1; then
      nix shell nixpkgs#gcc -c gcc -O2 -shared -fPIC -I"$lua_inc" "$src" $extra_flags -o "$dst.tmp" && mv -f "$dst.tmp" "$dst"
    fi
  fi
}

WL_LIB="$(ldd "$CACHE/result/bin/hyprtoolkit-lua" | awk '/libwayland-client\.so/{if (!found) { print $3; found=1 }}')"
WL_FLAGS="-ldl"
if [[ -n "$WL_LIB" ]]; then
  WL_DIR="$(dirname "$WL_LIB")"
  WL_FLAGS="-L$WL_DIR -Wl,-rpath,$WL_DIR -lwayland-client -ldl"
fi

build_c_helper unixsock "" "${1:-}"
build_c_helper idle_inhibit "$WL_FLAGS" "${1:-}"
build_c_helper idle_notify "$WL_FLAGS" "${1:-}"
build_c_helper ctm "$WL_FLAGS" "${1:-}"
build_c_helper auth "" "${1:-}"
build_c_helper filewatch "" "${1:-}"
build_c_helper subprocess "" "${1:-}"
build_c_helper text_layout "-ldl" "${1:-}"
build_c_helper font_description "-ldl" "${1:-}"
build_c_helper screenshot_render "-ldl -lm" "${1:-}"

# Build the clipboard protocol shim + pure-C daemon once per source revision,
# so another worktree cannot replace a module used by the current session.
build_clipboard_shim() (
  set -euo pipefail
  local src="$HERE/lib/clipboard_wayland.c"
  local xml="$HERE/lib/protocols/ext-data-control-v1.xml"
  local key out tmp daemon_out
  key="$(cat "$src" "$xml" "$HERE/lib/clipboardd.c" | sha256sum | cut -c1-16)"
  out="$CACHE/clipboard-wayland-$key.so"
  daemon_out="$CACHE/clipboardd-$key"
  if [[ ! -f "$out" || ! -x "$daemon_out" || "${1:-}" == "--rebuild" ]]; then
    mkdir -p "$CACHE"
    tmp="$(mktemp -d "$CACHE/.clipboard-build.XXXXXX")"
    trap 'rm -rf "$tmp"' EXIT
    local -a scanner=(wayland-scanner) compiler=(cc)
    if ! command -v wayland-scanner >/dev/null; then
      scanner=(nix shell nixpkgs#wayland-scanner -c wayland-scanner)
    fi
    if ! command -v cc >/dev/null || ! pkg-config --exists wayland-client; then
      compiler=(nix shell nixpkgs#gcc nixpkgs#pkg-config nixpkgs#wayland.dev -c sh -c
        'cc $(pkg-config --cflags wayland-client) "$@" $(pkg-config --libs wayland-client)' sh)
    else
      # shellcheck disable=SC2207
      compiler+=($(pkg-config --cflags wayland-client))
    fi
    "${scanner[@]}" client-header "$xml" "$tmp/ext-data-control-v1.h" >&2 || return 1
    "${scanner[@]}" private-code "$xml" "$tmp/ext-data-control-v1.c" >&2 || return 1
    local -a link=()
    if [[ "${compiler[0]}" == cc ]]; then
      # shellcheck disable=SC2207
      link=($(pkg-config --libs wayland-client))
    fi
    "${compiler[@]}" -O2 -Wall -Wextra -Werror -shared -fPIC -I"$tmp" \
      "$src" "$tmp/ext-data-control-v1.c" -o "$tmp/shim.so" "${link[@]}" >&2 || return 1
    mv -f "$tmp/shim.so" "$out" || return 1
    "${compiler[@]}" -O2 -Wall -I"$tmp" \
      "$HERE/lib/clipboardd.c" "$src" "$tmp/ext-data-control-v1.c" -o "$tmp/clipboardd" "${link[@]}" >&2 || return 1
    mv -f "$tmp/clipboardd" "$daemon_out" || return 1
  fi
  printf '%s\n' "$out"
  printf '%s\n' "$daemon_out" >&3
)

mkdir -p "$CACHE"
exec 3>"$CACHE/.clipboardd-bin.$$"
if command -v python3 >/dev/null && HT_CLIPBOARD_WAYLAND_LIB="$(build_clipboard_shim "${1:-}")"; then
  export HT_CLIPBOARD_WAYLAND_LIB
  HT_CLIPBOARDD_BIN="$(cat "$CACHE/.clipboardd-bin.$$")"
  export HT_CLIPBOARDD_BIN
else
  echo "ht-bar: clipboard daemon unavailable (requires Python 3.11+ and the Wayland client build tools)" >&2
fi

exec 3>&-
rm -f "$CACHE/.clipboardd-bin.$$"

export LUA_CPATH="$CACHE/?.so;${LUA_CPATH:-}"
exec "$CACHE/result/bin/hyprtoolkit-lua" "$HERE/main.lua"
