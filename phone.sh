#!/usr/bin/env bash
# phone.sh — primitives for driving the iPhone Mirroring window from macOS.
# Pixels only: there is no accessibility tree for the phone UI, so every
# action is screenshot → map image px → screen pt → synthetic event.
#
# Usage: phone.sh <status|focus|shot|dims|px|tap|swipe|right-swipe|type|key|home|back|probe> [...]
set -euo pipefail

DIR="${PHONE_DIR:-$HOME/iphone-auto}"
BIN="$DIR/winid"
SHOTS="$DIR/shots"
META="$DIR/.lastshot"
CLICLICK="${CLICLICK:-cliclick}"

PHONE_APP="${PHONE_APP:-iPhone Mirroring}"
PHONE_OWNER="${PHONE_OWNER:-$PHONE_APP}"

mkdir -p "$SHOTS"

die() { printf 'phone.sh: %s\n' "$*" >&2; exit 1; }
note() { printf 'phone.sh: %s\n' "$*" >&2; }

usage() {
  cat >&2 <<'EOF'
phone.sh <command> [args]
  status [--frontmost]     readiness: perms, window, frontmost
  focus                    activate iPhone Mirroring + wait
  shot [name]              window-cropped PNG → prints path|w|h
  dims                     current image pixel size → prints "w h"
  px <fracX> <fracY>       fraction of screenshot → image px
  tap <x> <y>              click at image pixel (x,y)
  swipe <x1> <y1> <x2> <y2>  drag from image px to image px
  scroll-swipe <dir>     Apple's Shift+scroll swipe (left|right|up|down)
  right-swipe            preset card swipe (SWIPE_MODE=scroll|drag)
  type "text"              clipboard + Cmd+V
  key <chord|name>         return, esc, arrow-down, cmd+shift+h, ...
  home | back              iPhone Home / back gesture
  probe                    end-to-end: focus, shot, capture-not-black
EOF
  exit 2
}

PICK="$DIR/.winpick"

candidates() { "$BIN" windows "$PHONE_OWNER" 2>/dev/null || true; }

pick_line() { # last window that actually captured, else the best candidate
  local line id
  if [[ -f "$PICK" ]]; then
    IFS= read -r line <"$PICK" || line=""
    id=${line%%|*}
    if [[ -n "$id" ]] && candidates | grep -q "^$id|"; then
      printf '%s\n' "$line"
      return 0
    fi
  fi
  line=$(candidates)
  line=${line%%$'\n'*}
  [[ -n "$line" ]] || return 1
  printf '%s\n' "$line" >"$PICK"
  printf '%s\n' "$line"
}

read_win() { # sets W_ID W_X W_Y W_W W_H W_PID W_OWNER
  local line
  line=$(pick_line) ||
    die "window \"$PHONE_OWNER\" not found — is iPhone Mirroring running?"
  IFS='|' read -r W_ID W_X W_Y W_W W_H W_PID W_OWNER <<<"$line"
}

try_capture() { # <windowID> <path> → 0 = got a non-blank frame, 1 = failed/blank
  local id="$1" path="$2"
  rm -f "$path"
  screencapture -x -o -l "$id" -t png "$path" 2>/dev/null || true
  [[ -s "$path" ]] || return 1
  "$BIN" black "$path" >/dev/null 2>&1 || return 1
  return 0
}

best_capture() { # <path> → first candidate window that is not blank
  local path="$1" cand id
  while IFS= read -r cand; do
    [[ -n "$cand" ]] || continue
    id=${cand%%|*}
    if try_capture "$id" "$path"; then
      printf '%s\n' "$cand" >"$PICK"
      return 0
    fi
  done < <(candidates)
  return 1
}

capture() { # <path> — hard failure with a useful message
  local path="$1"
  if ! best_capture "$path"; then
    rm -f "$path"
    die "no capturable frame for \"$PHONE_OWNER\" — Screen Recording missing/stale (System Settings → Privacy & Security → Screen Recording), or the mirroring session shows a blank screen"
  fi
}

measure() { # <png> → "pixelWidth pixelHeight"
  sips -g pixelWidth -g pixelHeight "$1" | awk '/pixelWidth/{w=$2} /pixelHeight/{h=$2} END{print w, h}'
}

write_meta() { printf '%s\n' "$1" >"$META"; }

meta_ok() { # reads meta into M_* ; fails if missing/stale-shape
  [[ -f "$META" ]] || return 1
  IFS='|' read -r M_ID M_X M_Y M_W M_H M_IW M_IH M_PATH <"$META" || return 1
  [[ -n "${M_ID:-}" && -n "${M_IW:-}" && -n "${M_IH:-}" ]]
}

ensure_meta() { # window geometry + image pixel size, refreshed when stale
  read_win
  if meta_ok && [[ "$M_ID" == "$W_ID" && "$M_X" == "$W_X" && "$M_Y" == "$W_Y" &&
    "$M_W" == "$W_W" && "$M_H" == "$W_H" ]]; then
    return 0
  fi
  local tmp iw ih
  # NB: screencapture refuses to write dot-prefixed filenames.
  tmp="$SHOTS/measure-$$"
  capture "$tmp.png"
  read_win
  read -r iw ih <<<"$(measure "$tmp.png")"
  rm -f "$tmp.png"
  [[ -n "$iw" && -n "$ih" ]] || die "could not read pixel size of $tmp.png"
  write_meta "${W_ID}|${W_X}|${W_Y}|${W_W}|${W_H}|${iw}|${ih}|measure"
}

map_xy() { # image px → screen pt, sets SX SY
  ensure_meta
  SX=$(awk -v i="$1" -v iw="$M_IW" -v x="$M_X" -v w="$M_W" \
    'BEGIN{printf "%.0f", x + i*w/iw}')
  SY=$(awk -v i="$2" -v ih="$M_IH" -v y="$M_Y" -v h="$M_H" \
    'BEGIN{printf "%.0f", y + i*h/ih}')
}

cxy() { # screen pt → cliclick coord ( "=" prefix for negative displays )
  local x="$1" y="$2"
  [[ "$x" -lt 0 ]] && x="=$x"
  [[ "$y" -lt 0 ]] && y="=$y"
  printf '%s,%s' "$x" "$y"
}

require_frontmost() {
  [[ -n "${PHONE_FORCE:-}" ]] && return 0
  read_win
  local front
  front=$("$BIN" frontpid 2>/dev/null || echo "")
  [[ "$front" == "$W_PID" ]] && return 0
  cmd_focus
  front=$("$BIN" frontpid 2>/dev/null || echo "")
  if [[ "$front" != "$W_PID" ]]; then
    die "iPhone Mirroring is not frontmost (window pid=$W_PID, front pid=${front:-?}) — focus it manually or set PHONE_FORCE=1"
  fi
}

click_at() { # screen pt
  "$CLICLICK" -w 30 "m:$1" "c:$1" >/dev/null ||
    die "cliclick click failed (Accessibility permission?)"
}

cmd_status() {
  local enforce_front=0
  [[ "${1:-}" == "--frontmost" ]] && enforce_front=1

  local perms rc=0
  perms=$("$BIN" perms) || rc=$?
  local ax sc
  ax=${perms#ax=}; ax=${ax%% *}
  sc=${perms##*screencapture=}

  local win_rc=0
  read_win || win_rc=$?

  local front fm=0 front_s="?"
  front=$("$BIN" frontpid 2>/dev/null || echo "")
  [[ -n "$front" ]] && front_s="$front"
  [[ "$front" == "$W_PID" ]] && fm=1

  printf 'perms: ax=%s screencapture=%s | window: id=%s x=%s y=%s w=%s h=%s pid=%s owner=%s | frontmost: %s (pid=%s)\n' \
    "$ax" "$sc" "${W_ID:-?}" "${W_X:-?}" "${W_Y:-?}" "${W_W:-?}" "${W_H:-?}" \
    "${W_PID:-?}" "${W_OWNER:-?}" "$fm" "$front_s"

  if [[ "$win_rc" -ne 0 || -z "${W_ID:-}" ]]; then return 3; fi
  if [[ "$ax" != "1" || "$sc" != "1" ]]; then return 4; fi
  if [[ "$enforce_front" -eq 1 && "$fm" -ne 1 ]]; then return 5; fi
  return 0
}

cmd_focus() {
  open -a "$PHONE_APP" >/dev/null 2>&1 || die "could not activate \"$PHONE_APP\""
  sleep "${PHONE_FOCUS_WAIT:-0.35}"
}

cmd_shot() {
  local name="${1:-$(date +%Y%m%d-%H%M%S)}"
  read_win
  local path="$SHOTS/$name.png" iw ih
  capture "$path"     # may switch to a different candidate window
  read_win            # pick up whichever window actually captured
  read -r iw ih <<<"$(measure "$path")"
  write_meta "${W_ID}|${W_X}|${W_Y}|${W_W}|${W_H}|${iw}|${ih}|${path}"
  printf '%s|%s|%s\n' "$path" "$iw" "$ih"
}

cmd_dims() {
  ensure_meta
  printf '%s %s\n' "$M_IW" "$M_IH"
}

cmd_px() {
  [[ $# -eq 2 ]] || die "usage: phone.sh px <fracX> <fracY>"
  ensure_meta
  awk -v fx="$1" -v fy="$2" -v iw="$M_IW" -v ih="$M_IH" \
    'BEGIN{printf "%.0f %.0f\n", fx*iw, fy*ih}'
}

cmd_tap() {
  [[ $# -eq 2 ]] || die "usage: phone.sh tap <x> <y>   (image pixels)"
  ensure_meta
  require_frontmost
  map_xy "$1" "$2"
  click_at "$(cxy "$SX" "$SY")"
}

cmd_swipe() {
  [[ $# -eq 4 ]] || die "usage: phone.sh swipe <x1> <y1> <x2> <y2>   (image pixels)"
  ensure_meta
  require_frontmost
  map_xy "$1" "$2"; local x1="$SX" y1="$SY"
  map_xy "$3" "$4"; local x2="$SX" y2="$SY"
  local mx my
  mx=$(( (x1 + x2) / 2 )); my=$(( (y1 + y2) / 2 ))
  "$CLICLICK" -w 25 \
    "dd:$(cxy "$x1" "$y1")" "w:60" \
    "dm:$(cxy "$mx" "$my")" "w:60" \
    "dm:$(cxy "$x2" "$y2")" "w:60" \
    "du:$(cxy "$x2" "$y2")" >/dev/null ||
    die "cliclick swipe failed (Accessibility permission?)"
}

cmd_right_swipe() {
  ensure_meta
  local mode="${SWIPE_MODE:-scroll}"   # scroll (Apple's Shift+scroll) | drag
  if [[ "$mode" == "scroll" ]]; then
    cmd_scroll_swipe "${1:-right}"
    return
  fi
  local frac="${SWIPE_FRAC:-0.88,0.50,0.12,0.50}"   # right → left across the card
  local fx1 fy1 fx2 fy2
  IFS=, read -r fx1 fy1 fx2 fy2 <<<"$frac"
  local ix1 iy1 ix2 iy2
  read -r ix1 iy1 <<<"$(cmd_px "$fx1" "$fy1")"
  read -r ix2 iy2 <<<"$(cmd_px "$fx2" "$fy2")"
  cmd_swipe "$ix1" "$iy1" "$ix2" "$iy2"
}

cmd_scroll_swipe() { # <left|right|up|down> — Apple: hold Shift while scrolling
  require_frontmost
  local dir="${1:-right}" n="${SWIPE_SCROLL_N:-6}" step="${SWIPE_SCROLL_STEP:-40}"
  local dx=0 dy=0
  case "$dir" in
    right) dx=$step ;;
    left)  dx=$(( -step ));;
    down)  dy=$step ;;
    up)    dy=$(( -step ));;
    *) die "scroll-swipe: unknown dir \"$dir\"" ;;
  esac
  local i
  for ((i = 0; i < n; i++)); do
    "$BIN" scroll "$dx" "$dy" shift || die "scroll swipe failed"
    sleep 0.05
  done
}

cmd_type() {
  [[ $# -ge 1 ]] || die "usage: phone.sh type \"text\""
  require_frontmost
  if [[ "${PHONE_TYPE_MODE:-key}" == "clipboard" ]]; then
    # plan's original path: clipboard + Cmd+V (goes through Universal Clipboard,
    # which can paste stale content — kept as an opt-in fallback)
    printf '%s' "$1" | pbcopy || die "pbcopy failed"
    "$BIN" press cmd+v || die "Cmd+V failed"
  else
    # direct unicode key events — no clipboard, no sync delay
    "$BIN" type "$1" || die "typing failed"
  fi
}

cmd_key() {
  [[ $# -ge 1 ]] || die "usage: phone.sh key <chord|name>"
  require_frontmost
  "$BIN" press "$1" || die "key press failed for \"$1\""
}

cmd_home() {
  require_frontmost
  "$BIN" press cmd+1 || die "Home shortcut (Cmd+1) failed"
}

cmd_back() {
  require_frontmost
  # iOS back = swipe in from the left edge
  ensure_meta
  local ix1 iy1 ix2 iy2
  read -r ix1 iy1 <<<"$(cmd_px 0.03 0.50)"
  read -r ix2 iy2 <<<"$(cmd_px 0.60 0.50)"
  cmd_swipe "$ix1" "$iy1" "$ix2" "$iy2"
}

cmd_probe() {
  cmd_focus
  local out iw ih
  out=$(cmd_shot "probe-$(date +%H%M%S)")
  IFS='|' read -r _ iw ih <<<"$out"
  printf 'probe ok: %s (%sx%s px)\n' "$out" "$iw" "$ih"
}

cmd="${1:-}"
[[ -n "$cmd" ]] || usage
shift || true

case "$cmd" in
  status)       cmd_status "$@" ;;
  focus)        cmd_focus "$@" ;;
  shot)         cmd_shot "$@" ;;
  dims)         cmd_dims "$@" ;;
  px)           cmd_px "$@" ;;
  tap)          cmd_tap "$@" ;;
  swipe)        cmd_swipe "$@" ;;
  scroll-swipe) cmd_scroll_swipe "$@" ;;
  right-swipe)  cmd_right_swipe "$@" ;;
  type)         cmd_type "$@" ;;
  key)          cmd_key "$@" ;;
  home)         cmd_home "$@" ;;
  back)         cmd_back "$@" ;;
  probe)        cmd_probe "$@" ;;
  -h|--help|help) usage ;;
  *) die "unknown command \"$cmd\" (try: help)" ;;
esac
