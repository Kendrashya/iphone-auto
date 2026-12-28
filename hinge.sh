#!/usr/bin/env bash
# hinge.sh — one Hinge "like with comment" through iPhone Mirroring.
#
#   ./hinge.sh like "your comment"     # one invocation per profile
#
# Sequence: status gate → focus → shot(pre) → tap like → tap field →
#           type comment → tap send → shot(post) → verify changed
set -euo pipefail

DIR="${HINGE_DIR:-$HOME/iphone-auto}"
PHONE="$DIR/phone.sh"
WINID="$DIR/winid"
DETECT="$DIR/image-detect.py"
CONF="${HINGE_CONF:-$DIR/hinge.conf}"

die() { printf 'hinge.sh: %s\n' "$*" >&2; exit 1; }
info() { printf 'hinge.sh: %s\n' "$*"; }

usage() {
  cat >&2 <<'EOF'
hinge.sh like ["comment"]    send one like-with-comment
hinge.sh calibrate           just focus + shot, so coords can be read off the PNG
EOF
  exit 2
}

[[ -f "$CONF" ]] || die "missing $CONF"
[[ -f "$DETECT" ]] || die "missing $DETECT"
# shellcheck disable=SC1090
source "$CONF"

msleep() { sleep "$(awk -v m="$1" 'BEGIN{printf "%.3f", m/1000}')"; }

frac_px() { # <fracX> <fracY> → image px
  "$PHONE" px "$1" "$2"
}

tap_frac() { # <name> <fracX> <fracY>
  local name="$1" fx="$2" fy="$3"
  [[ -n "$fx" && -n "$fy" ]] || die "$name coordinates are empty in $CONF"
  local ix iy
  read -r ix iy <<<"$(frac_px "$fx" "$fy")"
  info "tap $name at frac($fx,$fy) = px($ix,$iy)"
  "$PHONE" tap "$ix" "$iy"
}

stamp() { date +%Y%m%d-%H%M%S; }

rate_limit() {
  local min="${HINGE_MIN_INTERVAL:-30}" now last elapsed
  now=$(date +%s)
  if [[ -f "$DIR/.lastrun" ]]; then
    last=$(cat "$DIR/.lastrun" 2>/dev/null || echo 0)
    elapsed=$((now - last))
    if ((elapsed < min)); then
      die "rate limited: last run ${elapsed}s ago, minimum is ${min}s (set HINGE_MIN_INTERVAL to override)"
    fi
  fi
  printf '%s' "$now" >"$DIR/.lastrun"
}

cmd_like() {
  local comment="${1:-${COMMENT:-}}"
  [[ -n "$comment" && "$comment" != "your preset opening line here" ]] ||
    die "no comment text — pass it: ./hinge.sh like \"...\" (or set COMMENT in $CONF)"

  rate_limit

  "$PHONE" status >/dev/null || die "not ready: phone.sh status failed (run 'phone.sh status' for details)"
  info "status ok"

  local prev_front
  prev_front=$("$WINID" frontpid 2>/dev/null || echo "")

  "$PHONE" focus
  info "focused iPhone Mirroring"

  local s pre_path sheet_path typed_path post_path rest
  s=$(stamp)

  local shot_out
  shot_out=$("$PHONE" shot "run-$s-pre")
  pre_path=${shot_out%%|*}
  rest=${shot_out#*|}
  iw=${rest%%|*}
  ih=${rest##*|}
  pre_md5=$(md5 -q "$pre_path")
  info "before: $pre_path (${iw}x${ih}) md5=$pre_md5"

  if [[ -n "${LIKE_X:-}" && -n "${LIKE_Y:-}" ]]; then
    local like_x like_y
    read -r like_x like_y <<<"$(python3 "$DETECT" like "$pre_path")" ||
      die "could not locate a visible like button in $pre_path"
    info "tap detected like button at px($like_x,$like_y)"
    "$PHONE" tap "$like_x" "$like_y"
    msleep "${HINGE_WAIT_SHEET:-450}"
  else
    info "LIKE_X/LIKE_Y unset — assuming the like sheet is already open"
  fi

  shot_out=$("$PHONE" shot "run-$s-sheet")
  sheet_path=${shot_out%%|*}
  local sheet_send_x sheet_send_y field_x field_y
  read -r sheet_send_x sheet_send_y <<<"$(python3 "$DETECT" send "$sheet_path")" ||
    die "like sheet did not open (send button not found in $sheet_path)"
  # The comment box moves with the sheet. Its centre is consistently one box
  # height above the detected Send control, so derive it from the live frame.
  field_x=$(awk -v w="$iw" 'BEGIN{printf "%.0f", w * 0.5}')
  field_y=$(awk -v y="$sheet_send_y" -v h="$ih" \
    -v off="${COMMENT_FIELD_OFFSET_Y:-0.0885}" 'BEGIN{printf "%.0f", y - h * off}')
  info "tap detected comment field at px($field_x,$field_y)"
  "$PHONE" tap "$field_x" "$field_y"
  msleep "${HINGE_WAIT_FIELD:-300}"

  info "typing: $comment"
  "$PHONE" type "$comment"
  msleep "${HINGE_WAIT_TYPE:-100}"

  shot_out=$("$PHONE" shot "run-$s-typed")
  typed_path=${shot_out%%|*}
  local send_x send_y
  read -r send_x send_y <<<"$(python3 "$DETECT" send "$typed_path")" ||
    die "send button not found after typing (inspect $typed_path)"
  info "tap detected send button at px($send_x,$send_y)"
  "$PHONE" tap "$send_x" "$send_y"
  info "sent — waiting ${HINGE_WAIT_AFTER:-700}ms"
  msleep "${HINGE_WAIT_AFTER:-700}"

  shot_out=$("$PHONE" shot "run-$s-post")
  post_path=${shot_out%%|*}
  post_md5=$(md5 -q "$post_path")
  info "after:  $post_path md5=$post_md5"

  if [[ "$pre_md5" == "$post_md5" ]]; then
    cat >&2 <<EOF
hinge.sh: FAILED — screen unchanged after Send.
  pre : $pre_path
  post: $post_path
The like probably did not go through; inspect the screenshots before retrying.
EOF
    exit 1
  fi

  info "OK — screen changed, like with comment appears to have gone through"

  if [[ "${HINGE_KEEP_SHOTS:-0}" != "1" ]]; then
    rm -f "$pre_path" "$sheet_path" "$typed_path" "$post_path"
    info "shots purged (set HINGE_KEEP_SHOTS=1 to keep)"
  fi

  if [[ "${HINGE_RESTORE_FOCUS:-0}" == "1" && -n "$prev_front" ]]; then
    "$WINID" activatepid "$prev_front" 2>/dev/null && info "restored Mac focus to pid $prev_front"
  fi
}

cmd_calibrate() {
  "$PHONE" status
  "$PHONE" focus
  local s
  s=$(stamp)
  "$PHONE" shot "calibrate-$s"
  info "leave the phone on the profile deck; read the PNG above and fill $CONF"
}

cmd="${1:-}"
[[ -n "$cmd" ]] || usage
shift || true

case "$cmd" in
  like)      cmd_like "$@" ;;
  calibrate) cmd_calibrate "$@" ;;
  -h|--help|help) usage ;;
  *) die "unknown command \"$cmd\" (try: help)" ;;
esac
