#!/usr/bin/env bash
# Event-driven clipboard capture hook invoked by `wl-paste --watch`.
# Args: <store_dir> [max_items] [max_bytes]
set -euo pipefail

STORE_DIR="${1:?store dir required}"
MAX_ITEMS="${2:-100}"
MAX_BYTES="${3:-20971520}"

# Skip empty, cleared, or password-manager sensitive selections.
case "${CLIPBOARD_STATE:-data}" in
  nil|clear|sensitive) exit 0 ;;
esac

mkdir -p "$STORE_DIR/items" "$STORE_DIR/thumbs"

TYPES="$(wl-paste --list-types 2>/dev/null || true)"
[[ -n "$TYPES" ]] || exit 0

# Respect password manager hints (KeePassXC, Bitwarden, etc.).
if printf '%s\n' "$TYPES" | grep -qi 'passwordManagerHint'; then
  exit 0
fi

has_type() {
  printf '%s\n' "$TYPES" | grep -Fxq "$1"
}

KIND=""
MIME=""
EXT=""

for cand in "image/png:png" "image/webp:webp" "image/jpeg:jpg" "image/gif:gif" "image/bmp:bmp"; do
  m="${cand%%:*}"
  e="${cand#*:}"
  if has_type "$m"; then
    KIND="image"
    MIME="$m"
    EXT="$e"
    break
  fi
done

if [[ -z "$KIND" ]]; then
  for m in "text/plain;charset=utf-8" "text/plain" "UTF8_STRING" "STRING" "TEXT"; do
    if has_type "$m"; then
      KIND="text"
      MIME="$m"
      EXT="txt"
      break
    fi
  done
fi

[[ -n "$KIND" ]] || exit 0

TMP_FILE="$(mktemp "$STORE_DIR/.capture.XXXXXX")"
trap 'rm -f "$TMP_FILE"' EXIT

if ! wl-paste --no-newline --type "$MIME" > "$TMP_FILE" 2>/dev/null; then
  exit 0
fi

BYTES="$(wc -c < "$TMP_FILE" | tr -d '[:space:]')"
if [[ -z "$BYTES" || "$BYTES" -le 0 || "$BYTES" -gt "$MAX_BYTES" ]]; then
  exit 0
fi

# Ignore whitespace-only text copies.
if [[ "$KIND" == "text" ]]; then
  if ! grep -q '[^[:space:]]' "$TMP_FILE" 2>/dev/null; then
    exit 0
  fi
fi

HASH="$(sha256sum "$TMP_FILE" | awk '{print $1}')"
NOW="$(date +%s)"

exec 9>"$STORE_DIR/store.lock"
flock -x 9

INDEX="$STORE_DIR/index.tsv"
SEQ_FILE="$STORE_DIR/seq"
CUR_FILE="$STORE_DIR/current.hash"
SUPPRESS_FILE="$STORE_DIR/suppress.hash"

SEQ=0
if [[ -r "$SEQ_FILE" ]]; then
  SEQ="$(tr -dc '0-9' < "$SEQ_FILE" || true)"
  SEQ="${SEQ:-0}"
fi

# If ht-shell itself just copied this exact item, keep list order stable.
if [[ -r "$SUPPRESS_FILE" ]]; then
  IFS=$'\t' read -r SUP_HASH SUP_TS < "$SUPPRESS_FILE" || true
  if [[ "${SUP_HASH:-}" == "$HASH" && -n "${SUP_TS:-}" && $((NOW - SUP_TS)) -le 3 ]]; then
    printf '%s\n' "$HASH" > "$CUR_FILE.tmp" && mv -f "$CUR_FILE.tmp" "$CUR_FILE"
    rm -f "$SUPPRESS_FILE"
    printf '%d\n' $((SEQ + 1)) > "$SEQ_FILE.tmp" && mv -f "$SEQ_FILE.tmp" "$SEQ_FILE"
    exit 0
  fi
fi

# Check if this exact content already exists in history (deduplicate & bump to top).
EXISTING_LINE=""
if [[ -r "$INDEX" ]]; then
  EXISTING_LINE="$(awk -F'\t' -v h="$HASH" '$6 == h { print; exit }' "$INDEX" || true)"
fi

NEXT_SEQ=$((SEQ + 1))

if [[ -n "$EXISTING_LINE" ]]; then
  IFS=$'\t' read -r E_ID E_KIND E_MIME E_BYTES E_TS E_HASH E_W E_H E_PREV <<< "$EXISTING_LINE"
  NEW_LINE="$(printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s' \
    "$E_ID" "$E_KIND" "$E_MIME" "$E_BYTES" "$NOW" "$E_HASH" "${E_W:-0}" "${E_H:-0}" "${E_PREV:-}")"
  {
    printf '%s\n' "$NEW_LINE"
    awk -F'\t' -v h="$HASH" '$6 != h { print }' "$INDEX"
  } > "$INDEX.tmp"
  mv -f "$INDEX.tmp" "$INDEX"
  printf '%s\n' "$HASH" > "$CUR_FILE.tmp" && mv -f "$CUR_FILE.tmp" "$CUR_FILE"
  printf '%d\n' "$NEXT_SEQ" > "$SEQ_FILE.tmp" && mv -f "$SEQ_FILE.tmp" "$SEQ_FILE"
  exit 0
fi

ID="${NOW}_${NEXT_SEQ}"
ITEM_PATH="$STORE_DIR/items/${ID}.${EXT}"
mv -f "$TMP_FILE" "$ITEM_PATH"
trap - EXIT

WIDTH=0
HEIGHT=0
PREVIEW=""

if [[ "$KIND" == "image" ]]; then
  if command -v magick >/dev/null 2>&1; then
    DIMS="$(magick identify -format '%w %h' "${ITEM_PATH}[0]" 2>/dev/null || true)"
    if [[ "$DIMS" =~ ^([0-9]+)[[:space:]]+([0-9]+)$ ]]; then
      WIDTH="${BASH_REMATCH[1]}"
      HEIGHT="${BASH_REMATCH[2]}"
    fi
    magick "${ITEM_PATH}[0]" -auto-orient -thumbnail '180x110>' "png:$STORE_DIR/thumbs/${ID}.png" 2>/dev/null || true
  fi
  FMT="${EXT^^}"
  if [[ "$WIDTH" -gt 0 && "$HEIGHT" -gt 0 ]]; then
    PREVIEW="${FMT} ${WIDTH}x${HEIGHT}"
  else
    PREVIEW="${FMT} image"
  fi
else
  # Build a clean single-line preview (max ~180 bytes) without tabs or control chars.
  PREVIEW="$(head -c 512 "$ITEM_PATH" | tr '\r\n\t' '   ' | tr -d '\000-\037' | sed -E 's/[[:space:]]+/ /g; s/^ //; s/ $//' | head -c 180)"
fi

NEW_LINE="$(printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s' \
  "$ID" "$KIND" "$MIME" "$BYTES" "$NOW" "$HASH" "$WIDTH" "$HEIGHT" "$PREVIEW")"

{
  printf '%s\n' "$NEW_LINE"
  if [[ -r "$INDEX" ]]; then
    cat "$INDEX"
  fi
} > "$INDEX.all"

# Prune entries beyond MAX_ITEMS and delete their stored files.
TOTAL="$(wc -l < "$INDEX.all" | tr -d '[:space:]')"
if [[ "$TOTAL" -gt "$MAX_ITEMS" ]]; then
  head -n "$MAX_ITEMS" "$INDEX.all" > "$INDEX.tmp"
  tail -n +"$((MAX_ITEMS + 1))" "$INDEX.all" | while IFS=$'\t' read -r OLD_ID _; do
    [[ -n "$OLD_ID" ]] || continue
    rm -f "$STORE_DIR/items/${OLD_ID}."* "$STORE_DIR/thumbs/${OLD_ID}.png"
  done
  rm -f "$INDEX.all"
else
  mv -f "$INDEX.all" "$INDEX.tmp"
fi

mv -f "$INDEX.tmp" "$INDEX"
printf '%s\n' "$HASH" > "$CUR_FILE.tmp" && mv -f "$CUR_FILE.tmp" "$CUR_FILE"
printf '%d\n' "$NEXT_SEQ" > "$SEQ_FILE.tmp" && mv -f "$SEQ_FILE.tmp" "$SEQ_FILE"
