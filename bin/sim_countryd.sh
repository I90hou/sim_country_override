#!/system/bin/sh
# ============================================================
# sim_countryd.sh - app-triggered SIM country ISO configuration daemon v2.0.3
#
# Behavior rules (unified rule for multiple packages):
#   Target app state = active   when: any configured package is in the foreground
#                               (screen on, topResumedActivity, process alive and not frozen),
#                               or any target package's main process is alive and not frozen.
#   Target app state = inactive when: all target package processes have ended or are frozen,
#                               or no target packages are configured.
#   active   -> use ACTIVE_CODE
#   inactive -> use INACTIVE_CODE
#   If the code for the current state is empty: do not write an override; if the module previously
#   wrote an override, restore the original state recorded before the first write.
#     - originally unset  -> cmd phone cc clear-values -s <slot> (real override clear)
#     - originally a value -> set-value -p writes back the original value
#   If TARGET_PACKAGES is not configured: write no override and always keep the original state.
#
# Required commands (verified on an Android 17 / KernelSU 3.3.2 test device; verify on other environments):
#   cmd phone cc get-value / set-value [-p] / clear-values
#   cmd activity isfrozen / freeze / unfreeze
#   dumpsys power / dumpsys activity activities / pidof / logcat
# ============================================================

MODDIR="${MODDIR:-/data/adb/modules/sim_country_override}"
DATA_DIR="${SIM_DATA_DIR:-/data/adb/sim_country_override}"
RUN_DIR="$DATA_DIR/run"
CONFIG="$DATA_DIR/config.conf"
ORIG_FILE="$DATA_DIR/original_override.conf"
STATUS_FILE="$DATA_DIR/status"
LOG="$DATA_DIR/daemon.log"
PIDFILE="$RUN_DIR/daemon.pid"
FIFO="$RUN_DIR/events.fifo"
KEY="sim_country_iso_override_string"

mkdir -p "$DATA_DIR" "$RUN_DIR" 2>/dev/null
if [ ! -f "$CONFIG" ] && [ -f "$MODDIR/config.conf" ]; then
  cp -f "$MODDIR/config.conf" "$CONFIG" 2>/dev/null
  chmod 600 "$CONFIG" 2>/dev/null
fi
[ -f "$CONFIG" ] || : > "$CONFIG"

# Move out of the App Freezer cgroup so the daemon is not frozen
echo $$ > /sys/fs/cgroup/cgroup.procs 2>/dev/null
set -f

# ---------------- Config parsing (whitelist; never source arbitrary content) ----------------
TARGET_PACKAGES=""
SIM_SLOTS="1"
ACTIVE_CODE=""
INACTIVE_CODE=""
RECHECK_SEC=10

trim() { printf '%s' "$1" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'; }
is_uint() { case "$1" in ''|*[!0-9]*) return 1 ;; esac; return 0; }
valid_code() {
  case "$1" in
    '') return 0 ;;
    [a-z][a-z]) return 0 ;;
    *) return 1 ;;
  esac
}

load_config() {
  [ -f "$CONFIG" ] || return 0
  while IFS='=' read -r k v; do
    k=$(trim "$k")
    v=$(trim "$v")
    case "$v" in
      \"*\") v=${v#\"}; v=${v%\"} ;;
      \'*\') v=${v#\'}; v=${v%\'} ;;
    esac
    case "$k" in
      TARGET_PACKAGES) TARGET_PACKAGES="$v" ;;
      SIM_SLOTS) SIM_SLOTS="$v" ;;
      ACTIVE_CODE) ACTIVE_CODE="$v" ;;
      INACTIVE_CODE) INACTIVE_CODE="$v" ;;
      RECHECK_SEC) RECHECK_SEC="$v" ;;
    esac
  done < "$CONFIG"

  # Package list: comma/whitespace separated, normalized to space separated; empty is valid (no app bound)
  TARGET_PACKAGES=$(printf '%s' "$TARGET_PACKAGES" | tr ',' ' ' | awk '{ $1=$1; print }')
  cleaned=""
  for p in $TARGET_PACKAGES; do
    case "$p" in
      *[!A-Za-z0-9._:-]*) continue ;;
    esac
    cleaned="${cleaned:+$cleaned }$p"
  done
  TARGET_PACKAGES="$cleaned"

  slots=""
  for s in $(printf '%s' "$SIM_SLOTS" | tr ',' ' '); do
    case "$s" in
      0|1|2|3)
        case " $slots " in *" $s "*) ;; *) slots="${slots:+$slots }$s" ;; esac
        ;;
    esac
  done
  SIM_SLOTS=${slots:-1}

  ACTIVE_CODE=$(printf '%s' "$ACTIVE_CODE" | tr '[:upper:]' '[:lower:]')
  INACTIVE_CODE=$(printf '%s' "$INACTIVE_CODE" | tr '[:upper:]' '[:lower:]')
  valid_code "$ACTIVE_CODE" || ACTIVE_CODE=""
  valid_code "$INACTIVE_CODE" || INACTIVE_CODE=""

  if ! is_uint "$RECHECK_SEC" || [ "$RECHECK_SEC" -lt 1 ] || [ "$RECHECK_SEC" -gt 300 ]; then
    RECHECK_SEC=10
  fi
}
load_config

# ---------------- Logging (rotate to .1 when >1MB) ----------------
if [ -f "$LOG" ]; then
  sz=$(wc -c < "$LOG" 2>/dev/null || echo 0)
  [ "${sz:-0}" -gt 1048576 ] 2>/dev/null && mv -f "$LOG" "$LOG.1"
fi

log() {
  if [ -f "$LOG" ]; then
    sz=$(wc -c < "$LOG" 2>/dev/null || echo 0)
    [ "${sz:-0}" -gt 1048576 ] 2>/dev/null && mv -f "$LOG" "$LOG.1"
  fi
  printf '%s %s\n' "$(date '+%m-%d %H:%M:%S')" "$*" >> "$LOG" 2>/dev/null
}

ts() { date +%s; }
uptime_sec() {
  read up _rest < /proc/uptime 2>/dev/null
  printf '%s' "${up%%.*}"
}

# ---------------- Original state recording ----------------
ORIG_STATE_0=""; ORIG_VALUE_0=""
ORIG_STATE_1=""; ORIG_VALUE_1=""
ORIG_STATE_2=""; ORIG_VALUE_2=""
ORIG_STATE_3=""; ORIG_VALUE_3=""

load_orig() {
  [ -f "$ORIG_FILE" ] || return 0
  for s in 0 1 2 3; do
    st=$(awk -v k="SLOT_${s}_STATE=" 'index($0,k)==1 {print substr($0,length(k)+1); exit}' "$ORIG_FILE" 2>/dev/null)
    val=$(awk -v k="SLOT_${s}_VALUE=" 'index($0,k)==1 {print substr($0,length(k)+1); exit}' "$ORIG_FILE" 2>/dev/null)
    eval "ORIG_STATE_$s=\$st"
    eval "ORIG_VALUE_$s=\$val"
  done
}
load_orig

get_orig_state() { eval "printf '%s' \"\$ORIG_STATE_$1\""; }
get_orig_value() { eval "printf '%s' \"\$ORIG_VALUE_$1\""; }

read_status_field() {
  [ -f "$STATUS_FILE" ] || return 0
  awk -v k="$1=" 'index($0,k)==1 {print substr($0,length(k)+1); exit}' "$STATUS_FILE" 2>/dev/null
}

save_orig() {
  _s=$1; _st=$2; _val=$3
  eval "ORIG_STATE_$_s=\$_st"
  eval "ORIG_VALUE_$_s=\$_val"
  _tmp="$ORIG_FILE.tmp.$$"
  {
    echo "# SIM Country ISO Override original CarrierConfig override state record"
    echo "# STATE=unset means originally unset (restore uses cmd phone cc clear-values -s <slot>)"
    echo "# STATE=value means originally set to a value (restore uses set-value -p with VALUE)"
    echo "# Generated automatically by the daemon before its first write to a slot; do not edit manually"
    for _i in 0 1 2 3; do
      _sst=$(get_orig_state "$_i")
      if [ -n "$_sst" ]; then
        echo "SLOT_${_i}_STATE=$_sst"
        if [ "$_sst" = "value" ]; then
          echo "SLOT_${_i}_VALUE=$(get_orig_value "$_i")"
        fi
      fi
    done
    echo "RECORDED_AT=$(date '+%Y-%m-%d %H:%M:%S')"
  } > "$_tmp" 2>/dev/null && mv -f "$_tmp" "$ORIG_FILE" 2>/dev/null
  chmod 600 "$ORIG_FILE" 2>/dev/null
}

# ---------------- Country code read/write ----------------
# Output: override value without quotes; "" or explicit null outputs an empty string; command failure returns non-zero
get_code() {
  out=$(cmd phone cc get-value -s "$1" "$KEY" 2>/dev/null) || return 1
  v=$(printf '%s\n' "$out" | awk 'NR==1{print $NF}')
  case "$v" in
    '""'|'null'|'') printf '%s' "" ;;
    '"'*'"') v=${v#\"}; v=${v%\"}; printf '%s' "$v" ;;
    *) printf '%s' "$v" ;;
  esac
  return 0
}

baseline_differs_from_current() {
  [ -f "$ORIG_FILE" ] || return 1
  for _s in 0 1 2 3; do
    _st=$(get_orig_state "$_s")
    [ -n "$_st" ] || continue
    _cur=$(get_code "$_s") || continue
    if [ "$_st" = "unset" ]; then
      [ -n "$_cur" ] && return 0
    elif [ "$_st" = "value" ]; then
      [ "$_cur" != "$(get_orig_value "$_s")" ] && return 0
    fi
  done
  return 1
}

ensure_baseline() {
  _s=$1
  _st=$(get_orig_state "$_s")
  [ -n "$_st" ] && return 0
  _cur=$(get_code "$_s") || return 1
  if [ -z "$_cur" ]; then
    save_orig "$_s" unset ""
    log "event=BASELINE_RECORD slot=$_s state=unset (no country ISO override was set)"
  else
    case "$_cur" in
      *[!A-Za-z0-9_-]*)
        log "event=BASELINE_ERROR slot=$_s value_has_unsafe_chars -> refusing to write"
        return 1
        ;;
    esac
    save_orig "$_s" value "$_cur"
    log "event=BASELINE_RECORD slot=$_s state=value value=$_cur (an override value was already set)"
  fi
  return 0
}

WE_MODIFIED=0
# Preserve ownership across daemon restarts/reboots: a persistent override may already
# equal the desired code at startup, so detect prior modifications from status/baseline.
load_modified_state() {
  WE_MODIFIED=0
  if [ "$(read_status_field MODIFIED)" = "1" ] || baseline_differs_from_current; then
    WE_MODIFIED=1
  fi
}
restore_baseline_slot() {
  _s=$1
  _st=$(get_orig_state "$_s")
  if [ "$_st" = "unset" ]; then
    _cur=$(get_code "$_s") || return 1
    [ -z "$_cur" ] && return 0
    WE_MODIFIED=1
    cmd phone cc clear-values -s "$_s" >/dev/null 2>&1 || return 1
    sleep 0.3
    _cur=$(get_code "$_s") || return 1
    [ -z "$_cur" ] && return 0
    sleep 1
    _cur=$(get_code "$_s") || return 1
    [ -z "$_cur" ]
    return $?
  elif [ "$_st" = "value" ]; then
    _val=$(get_orig_value "$_s")
    [ -n "$_val" ] || return 1
    _cur=$(get_code "$_s") || return 1
    [ "$_cur" = "$_val" ] && return 0
    WE_MODIFIED=1
    cmd phone cc set-value -s "$_s" -p "$KEY" "$_val" >/dev/null 2>&1 || return 1
    sleep 0.3
    _cur=$(get_code "$_s") || return 1
    [ "$_cur" = "$_val" ]
    return $?
  fi
  return 1
}

verify_applied() {
  _key=$1
  for _s in $SIM_SLOTS; do
    _cur=$(get_code "$_s") || return 1
    if [ "$_key" = "__baseline__" ]; then
      _st=$(get_orig_state "$_s")
      if [ "$_st" = "unset" ]; then
        [ -z "$_cur" ] || return 1
      elif [ "$_st" = "value" ]; then
        [ "$_cur" = "$(get_orig_value "$_s")" ] || return 1
      else
        return 1
      fi
    else
      [ "$_cur" = "$_key" ] || return 1
    fi
  done
  return 0
}

# ---------------- State variables and status file ----------------
ACTIVE_STATE=-1
TARGET_STATE="inactive"
DESIRED_CODE=""
APPLIED_KEY=""
LAST_RESULT="none"
LAST_RESULT_CODE=""
LAST_RESULT_TIME=""
LAST_RESULT_DETAIL=""
LAST_FAIL_LOG=0
SCREEN_ON=1
FG_PKG=""

write_status() {
  _tmp="$STATUS_FILE.tmp.$$"
  {
    echo "ACTIVE_STATE=$ACTIVE_STATE"
    echo "TARGET_STATE=$TARGET_STATE"
    echo "DESIRED_CODE=$DESIRED_CODE"
    echo "APPLIED_KEY=$APPLIED_KEY"
    echo "MODIFIED=$WE_MODIFIED"
    echo "LAST_RESULT=$LAST_RESULT"
    echo "LAST_RESULT_CODE=$LAST_RESULT_CODE"
    echo "LAST_RESULT_TIME=$LAST_RESULT_TIME"
    echo "LAST_RESULT_DETAIL=$LAST_RESULT_DETAIL"
    echo "TOP_PKG=$FG_PKG"
    echo "SCREEN_ON=$SCREEN_ON"
    echo "TARGET_PACKAGES=$TARGET_PACKAGES"
    echo "UPDATED=$(date '+%Y-%m-%d %H:%M:%S')"
  } > "$_tmp" 2>/dev/null && mv -f "$_tmp" "$STATUS_FILE" 2>/dev/null
  chmod 600 "$STATUS_FILE" 2>/dev/null
}

mark_result() {
  LAST_RESULT=$1
  LAST_RESULT_CODE=$2
  LAST_RESULT_DETAIL=$3
  LAST_RESULT_TIME="$(date '+%Y-%m-%d %H:%M:%S')"
}

# Apply the desired country code; empty desired = restore the original state
# With verify=1, re-read the system value even if the in-memory cache matches (used by reconciliation)
apply_desired() {
  _desired=$1
  _verify=${2:-0}
  if [ -z "$TARGET_PACKAGES" ]; then _desired=""; fi
  DESIRED_CODE=$_desired
  _key=${_desired:-__baseline__}

  if [ "$APPLIED_KEY" = "$_key" ]; then
    if [ "$_verify" != "1" ]; then
      return 0
    fi
    if verify_applied "$_key"; then
      return 0
    fi
    log "event=DRIFT expected=$_key actual_mismatch -> reapply"
  fi

  if [ -z "$SIM_SLOTS" ]; then
    mark_result fail "__no_slots__" "no valid SIM slot configured"
    nowt=$(ts)
    if [ $((nowt - LAST_FAIL_LOG)) -ge 30 ]; then
      LAST_FAIL_LOG=$nowt
      log "event=APPLY_FAILED reason=no_valid_slots result=fail"
    fi
    write_status
    return 1
  fi

  _ok=1
  _failed=""
  _changed=0
  for _s in $SIM_SLOTS; do
    if ! ensure_baseline "$_s"; then
      _ok=0
      _failed="${_failed}${_failed:+ }$_s"
      continue
    fi
    if [ -n "$_desired" ]; then
      _cur=$(get_code "$_s") || { _ok=0; _failed="${_failed}${_failed:+ }$_s"; continue; }
      if [ "$_cur" != "$_desired" ]; then
        WE_MODIFIED=1
        _changed=1
        cmd phone cc set-value -s "$_s" -p "$KEY" "$_desired" >/dev/null 2>&1
        sleep 0.3
        _cur=$(get_code "$_s") || { _ok=0; _failed="${_failed}${_failed:+ }$_s"; continue; }
      fi
      if [ "$_cur" != "$_desired" ]; then
        _ok=0
        _failed="${_failed}${_failed:+ }$_s"
      fi
    else
      if ! restore_baseline_slot "$_s"; then
        _ok=0
        _failed="${_failed}${_failed:+ }$_s"
      fi
    fi
  done

  if [ "$_ok" = "1" ]; then
    if [ "$_desired" = "" ]; then WE_MODIFIED=0; fi
    _old=$APPLIED_KEY
    APPLIED_KEY=$_key
    mark_result ok "$_key" ""
    if [ "$_old" != "$_key" ] || [ "$_changed" = "1" ]; then
      if [ -n "$_desired" ]; then
        log "event=APPLY state=$TARGET_STATE code=$_desired slots=$SIM_SLOTS result=ok"
      else
        log "event=APPLY state=$TARGET_STATE code=__baseline__ (restored SIM original state) slots=$SIM_SLOTS result=ok"
      fi
    fi
  else
    mark_result fail "$_key" "failed slots: $_failed"
    nowt=$(ts)
    if [ $((nowt - LAST_FAIL_LOG)) -ge 30 ]; then
      LAST_FAIL_LOG=$nowt
      log "event=APPLY_FAILED state=$TARGET_STATE code=$_key failed_slots=$_failed result=fail"
    fi
  fi
  write_status
  [ "$_ok" = "1" ]
}

# ---------------- Process/foreground state detection ----------------
is_target_pkg() {
  [ -n "$1" ] || return 1
  case " $TARGET_PACKAGES " in
    *" $1 "*) return 0 ;;
  esac
  return 1
}

pkg_pid_alive() { pidof "$1" >/dev/null 2>&1; }

pkg_frozen() {
  _v=$(cmd activity isfrozen "$1" 2>/dev/null)
  _v=$(printf '%s' "$_v" | tr -d ' \r\n\t')
  [ "$_v" = "true" ]
}

any_alive_unfrozen() {
  for _tp in $TARGET_PACKAGES; do
    pkg_pid_alive "$_tp" || continue
    if ! pkg_frozen "$_tp"; then return 0; fi
  done
  return 1
}

is_foreground_target() {
  [ "$SCREEN_ON" = "1" ] || return 1
  [ -n "$FG_PKG" ] || return 1
  is_target_pkg "$FG_PKG" || return 1
  pkg_pid_alive "$FG_PKG" || return 1
  if pkg_frozen "$FG_PKG"; then return 1; fi
  return 0
}

screen_is_on() {
  w=$(dumpsys power 2>/dev/null | sed -n 's/.*mWakefulness=\([A-Za-z]*\).*/\1/p' | head -n 1)
  if [ "$w" = "Awake" ]; then echo 1; else echo 0; fi
}

get_top_packages() {
  dumpsys activity activities 2>/dev/null | grep 'topResumedActivity=' \
    | sed -n 's/.*topResumedActivity=ActivityRecord{[^ ]* [^ ]* \([^\/ ]*\)\/.*/\1/p'
}

# ---------------- State machine ----------------
evaluate_state() {
  _src=$1
  _verify=${2:-0}
  if [ -z "$TARGET_PACKAGES" ]; then
    _act=0
  elif is_foreground_target; then
    _act=1
  elif any_alive_unfrozen; then
    _act=1
  else
    _act=0
  fi
  if [ "$_act" = "1" ]; then _new="active"; else _new="inactive"; fi
  if [ "$_act" != "$ACTIVE_STATE" ]; then
    if [ "$ACTIVE_STATE" = "-1" ]; then
      log "event=INITIAL_STATE state=$_new source=$_src top=${FG_PKG:-none} targets=${TARGET_PACKAGES:-none}"
    else
      log "event=STATE_CHANGE from=$ACTIVE_STATE to=$_act source=$_src top=${FG_PKG:-none}"
    fi
    ACTIVE_STATE=$_act
  fi
  TARGET_STATE=$_new
  if [ "$ACTIVE_STATE" = "1" ]; then
    _code="$ACTIVE_CODE"
  else
    _code="$INACTIVE_CODE"
  fi
  apply_desired "$_code" "$_verify"
}

force_active() {
  _src=$1
  if [ -z "$TARGET_PACKAGES" ]; then
    evaluate_state "$_src" 0
    return 0
  fi
  if [ "$ACTIVE_STATE" != "1" ]; then
    log "event=STATE_CHANGE from=$ACTIVE_STATE to=1 source=$_src top=${FG_PKG:-none}"
    ACTIVE_STATE=1
  fi
  TARGET_STATE="active"
  apply_desired "$ACTIVE_CODE" 0
}

reconcile() {
  if [ "$SCREEN_ON" = "1" ]; then
    FG_PKG=$(get_top_packages | head -n 1)
  fi
  evaluate_state "reconcile" 1
}

refresh_screen_state() {
  SCREEN_ON=$(screen_is_on)
  if [ "$SCREEN_ON" = "1" ]; then
    FG_PKG=$(get_top_packages | head -n 1)
  fi
}

# ---------------- Event parsing ----------------
PF1=""; PF2=""; PF3=""; PF4=""
split_fields() {
  oldifs=$IFS
  IFS=,
  set -- $1
  IFS=$oldifs
  PF1=${1:-}; PF2=${2:-}; PF3=${3:-}; PF4=${4:-}
}

event_payload() {
  _p=${1#*): }
  _p=${_p#*\[}
  _p=${_p%\]*}
  split_fields "$_p"
}

handle_wm() {
  _comp=$1
  _src=$2
  [ -n "$_comp" ] || return 0
  _pkg=${_comp%%/*}
  FG_PKG=$_pkg
  if is_target_pkg "$_pkg"; then
    if [ "$ACTIVE_STATE" != "1" ]; then
      log "event=FOREGROUND_TARGET pkg=$_pkg source=$_src"
    fi
    evaluate_state "$_src" 0
  else
    if [ "$ACTIVE_STATE" = "1" ]; then
      log "event=LEAVE_FOREGROUND top=$_pkg source=$_src"
      evaluate_state "$_src" 0
    fi
  fi
}

handle_line() {
  line=$1
  case "$line" in
    *wm_set_resumed_activity*)
      event_payload "$line"
      handle_wm "$PF2" "wm_set_resumed_activity"
      ;;
    *wm_resume_activity*)
      event_payload "$line"
      handle_wm "$PF4" "wm_resume_activity"
      ;;
    *am_proc_start*)
      event_payload "$line"
      if is_target_pkg "$PF4"; then
        log "event=PROC_START pkg=$PF4 -> active"
        force_active "proc_start"
      fi
      ;;
    *am_freeze*)
      event_payload "$line"
      if is_target_pkg "$PF2"; then
        log "event=FREEZE pkg=$PF2"
        evaluate_state "freeze" 0
      fi
      ;;
    *am_unfreeze*)
      event_payload "$line"
      if is_target_pkg "$PF2"; then
        log "event=UNFREEZE pkg=$PF2 -> active"
        force_active "unfreeze"
      fi
      ;;
    *am_proc_died*|*am_kill*)
      event_payload "$line"
      if is_target_pkg "$PF3"; then
        log "event=PROC_END pkg=$PF3"
        evaluate_state "proc_died" 0
      fi
      ;;
    *screen_toggled*)
      event_payload "$line"
      case "$PF1" in
        0|1)
          SCREEN_ON=$PF1
          ;;
        *) return 0 ;;
      esac
      if [ "$SCREEN_ON" = "1" ]; then
        log "event=SCREEN_ON"
        FG_PKG=$(get_top_packages | head -n 1)
        LAST_RECONCILE=$(uptime_sec)
        evaluate_state "screen_on" 0
      else
        log "event=SCREEN_OFF"
        # Do not switch immediately on screen off: keep active while the target process is alive and
        # not frozen; switch after App Freezer freezes it (am_freeze) or the process ends (am_proc_died/am_kill).
        evaluate_state "screen_off" 0
      fi
      ;;
  esac
}

# ---------------- Event stream ----------------
TAGS="wm_set_resumed_activity wm_resume_activity am_proc_start am_proc_died am_kill am_freeze am_unfreeze screen_toggled"

LOGCAT_PID=""
SKIP_FIRST=0
LAST_RECONCILE=0

cleanup() {
  trap - INT TERM EXIT 2>/dev/null
  if [ "${WE_MODIFIED:-0}" = "1" ]; then
    for _s in 0 1 2 3; do
      [ -n "$(get_orig_state "$_s")" ] || continue
      restore_baseline_slot "$_s" >/dev/null 2>&1
    done
    WE_MODIFIED=0
    APPLIED_KEY="__baseline__"
    write_status
    log "event=RESTORE_ON_EXIT (daemon exiting; restored SIM original state)"
  fi
  [ -n "$LOGCAT_PID" ] && kill "$LOGCAT_PID" 2>/dev/null
  exec 3<&- 2>/dev/null
  rm -f "$FIFO" 2>/dev/null
  if [ -f "$PIDFILE" ] && [ "$(cat "$PIDFILE" 2>/dev/null)" = "$$" ]; then
    rm -f "$PIDFILE" 2>/dev/null
  fi
}
trap 'cleanup; exit 0' INT TERM EXIT

# Single instance: if an old daemon is still alive, terminate it first
if [ -f "$PIDFILE" ]; then
  old=$(cat "$PIDFILE" 2>/dev/null)
  if [ -n "$old" ] && [ "$old" != "$$" ] && kill -0 "$old" 2>/dev/null; then
    old_cmd=$(tr '\0' ' ' < "/proc/$old/cmdline" 2>/dev/null)
    case "$old_cmd" in
      *sim_countryd*)
        kill "$old" 2>/dev/null
        sleep 1
        ;;
    esac
  fi
fi
echo $$ > "$PIDFILE"

# Wait for the system and telephony service to become ready
first_slot=$(echo $SIM_SLOTS | awk '{print $1}')
i=0
while [ "$(getprop sys.boot_completed 2>/dev/null)" != "1" ] || \
      ! cmd phone cc get-value -s "$first_slot" "$KEY" >/dev/null 2>&1; do
  sleep 2
  i=$((i + 1))
  [ "$i" -ge 60 ] && break
done

start_logcat() {
  rm -f "$FIFO" 2>/dev/null
  mkfifo "$FIFO" 2>/dev/null
  logcat -b events -v brief -T 1 -s $TAGS > "$FIFO" 2>/dev/null &
  LOGCAT_PID=$!
  exec 3< "$FIFO"
  SKIP_FIRST=1
}

# Startup: read screen state once, start listeners, reconcile once (the first reconcile records the original state)
load_modified_state
refresh_screen_state
start_logcat
LAST_RECONCILE=$(uptime_sec)
reconcile
log "daemon started (pid=$$) targets=${TARGET_PACKAGES:-none} slots=$SIM_SLOTS active=${ACTIVE_CODE:-<default>} inactive=${INACTIVE_CODE:-<default>}"

while true; do
  if IFS= read -r -t "$RECHECK_SEC" line <&3; then
    if [ "$SKIP_FIRST" = "1" ]; then
      SKIP_FIRST=0
    else
      case "$line" in
        *wm_set_resumed_activity*|*wm_resume_activity*|*am_proc_start*|*am_proc_died*|*am_kill*|*am_freeze*|*am_unfreeze*|*screen_toggled*)
          handle_line "$line"
          ;;
      esac
    fi
    now_up=$(uptime_sec)
    if [ $((now_up - LAST_RECONCILE)) -ge "$RECHECK_SEC" ]; then
      LAST_RECONCILE=$now_up
      reconcile
    fi
  else
    if ! kill -0 "$LOGCAT_PID" 2>/dev/null; then
      exec 3<&- 2>/dev/null
      sleep 1
      log "logcat listener exited; restarting"
      refresh_screen_state
      start_logcat
      LAST_RECONCILE=$(uptime_sec)
      reconcile
      continue
    fi
    LAST_RECONCILE=$(uptime_sec)
    reconcile
  fi
done