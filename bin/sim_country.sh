#!/system/bin/sh
# ============================================================
# sim_country.sh - app-triggered SIM country ISO configuration control script v2.0.3
# Usage: sh /data/adb/modules/sim_country_override/bin/sim_country.sh <command>
#   start | stop | restart | enable | disable
#   status | status-json | config-json | log [N] | get-config
#   set-config KEY=VALUE ...   (save and automatically restart the daemon)
#   baseline | restore         (show/restore the original state recorded before the first write)
#   uninstall | version
# ============================================================

MODDIR="${MODDIR:-/data/adb/modules/sim_country_override}"
DATA_DIR="${SIM_DATA_DIR:-/data/adb/sim_country_override}"
CONFIG="$DATA_DIR/config.conf"
ORIG_FILE="$DATA_DIR/original_override.conf"
STATUS_FILE="$DATA_DIR/status"
LOG_FILE="$DATA_DIR/daemon.log"
RUN_DIR="$DATA_DIR/run"
PIDFILE="$RUN_DIR/daemon.pid"
DEFAULT_CFG="$MODDIR/config.conf"
DEFAULT_MODDIR="/data/adb/modules/sim_country_override"
KEY="sim_country_iso_override_string"
VERSION="v2.0.3"

trim() { printf '%s' "$1" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'; }
is_uint() { case "$1" in ''|*[!0-9]*) return 1 ;; esac; return 0; }
valid_code() {
  case "$1" in
    '') return 0 ;;
    [a-z][a-z]) return 0 ;;
    *) return 1 ;;
  esac
}

ensure_dirs() {
  mkdir -p "$RUN_DIR" 2>/dev/null
  if [ ! -f "$CONFIG" ]; then
    if [ -f "$DEFAULT_CFG" ]; then
      cp -f "$DEFAULT_CFG" "$CONFIG" 2>/dev/null
    fi
    if [ ! -f "$CONFIG" ]; then
      printf '%s\n' 'TARGET_PACKAGES=""' 'SIM_SLOTS="1"' 'ACTIVE_CODE=""' 'INACTIVE_CODE=""' 'RECHECK_SEC=10' > "$CONFIG"
    fi
    chmod 600 "$CONFIG" 2>/dev/null
  fi
}

config_val() {
  _key=$1; _def=$2; _found=0; _out=""
  [ -f "$CONFIG" ] || { printf '%s' "$_def"; return; }
  while IFS='=' read -r k v; do
    k=$(trim "$k")
    [ "$k" = "$_key" ] || continue
    v=$(trim "$v")
    case "$v" in
      \"*\") v=${v#\"}; v=${v%\"} ;;
      \'*\') v=${v#\'}; v=${v%\'} ;;
    esac
    _out=$v; _found=1
  done < "$CONFIG"
  if [ "$_found" = 1 ]; then printf '%s' "$_out"; else printf '%s' "$_def"; fi
}

# Read a config value with fallback cleanup (used for status display; matches daemon parsing)
get_targets() { config_val TARGET_PACKAGES "" | tr ',' ' ' | awk '{ $1=$1; print }'; }
get_slots() {
  raw=$(config_val SIM_SLOTS "1" | tr ',' ' ')
  out=""
  for s in $raw; do
    case "$s" in 0|1|2|3) case " $out " in *" $s "*) ;; *) out="${out:+$out }$s" ;; esac ;; esac
  done
  printf '%s' "${out:-1}"
}
get_active_code() {
  c=$(config_val ACTIVE_CODE "" | tr '[:upper:]' '[:lower:]')
  valid_code "$c" && printf '%s' "$c" || printf '%s' ""
}
get_inactive_code() {
  c=$(config_val INACTIVE_CODE "" | tr '[:upper:]' '[:lower:]')
  valid_code "$c" && printf '%s' "$c" || printf '%s' ""
}
get_recheck() {
  r=$(config_val RECHECK_SEC "10")
  if is_uint "$r" && [ "$r" -ge 1 ] && [ "$r" -le 300 ]; then printf '%s' "$r"; else printf '10'; fi
}

# ---------------- Country code reading and original state ----------------
read_code() {
  _out=$(cmd phone cc get-value -s "$1" "$KEY" 2>/dev/null) || return 1
  _v=$(printf '%s\n' "$_out" | awk 'NR==1{print $NF}')
  case "$_v" in
    '""'|'null'|'') ;;
    '"'*'"') _v=${_v#\"}; _v=${_v%\"}; printf '%s' "$_v" ;;
    *) printf '%s' "$_v" ;;
  esac
  return 0
}

orig_field() {
  [ -f "$ORIG_FILE" ] || return 0
  awk -v k="SLOT_${1}_${2}=" 'index($0,k)==1 {print substr($0,length(k)+1); exit}' "$ORIG_FILE" 2>/dev/null
}

baseline_recorded_slots() {
  out=""
  for s in 0 1 2 3; do
    [ -n "$(orig_field "$s" STATE)" ] && out="${out:+$out }$s"
  done
  printf '%s' "$out"
}

restore_baseline_all() {
  [ -f "$ORIG_FILE" ] || return 0
  for s in 0 1 2 3; do
    st=$(orig_field "$s" STATE)
    [ -n "$st" ] || continue
    cur=$(read_code "$s") || continue
    if [ "$st" = "unset" ]; then
      [ -z "$cur" ] && continue
      cmd phone cc clear-values -s "$s" >/dev/null 2>&1
      sleep 0.3
    elif [ "$st" = "value" ]; then
      val=$(orig_field "$s" VALUE)
      [ -n "$val" ] || continue
      [ "$cur" = "$val" ] && continue
      cmd phone cc set-value -s "$s" -p "$KEY" "$val" >/dev/null 2>&1
      sleep 0.3
    fi
  done
}

status_val() {
  [ -f "$STATUS_FILE" ] || return 0
  awk -v k="$1=" 'index($0,k)==1 {print substr($0,length(k)+1); exit}' "$STATUS_FILE" 2>/dev/null
}

# ---------------- Process management ----------------
daemon_pid() {
  [ -f "$PIDFILE" ] || return 0
  pid=$(cat "$PIDFILE" 2>/dev/null)
  case "$pid" in ''|*[!0-9]*) return 0 ;; esac
  [ -r "/proc/$pid/cmdline" ] || return 0
  cmd=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null)
  case "$cmd" in
    *sim_countryd*) printf '%s' "$pid" ;;
  esac
}

stop_daemon_quiet() {
  pid=$(daemon_pid)
  if [ -n "$pid" ]; then
    kill "$pid" 2>/dev/null
    i=0
    while [ "$i" -lt 50 ] && kill -0 "$pid" 2>/dev/null; do
      sleep 0.2
      i=$((i + 1))
    done
    if kill -0 "$pid" 2>/dev/null; then
      kill -9 "$pid" 2>/dev/null
    fi
  fi
  rm -f "$PIDFILE" "$RUN_DIR/events.fifo" 2>/dev/null
  if [ "$(status_val MODIFIED)" = "1" ]; then
    restore_baseline_all
  fi
}

start_daemon_quiet() {
  ensure_dirs
  if [ -f "$MODDIR/disable" ]; then return 1; fi
  pid=$(daemon_pid)
  [ -n "$pid" ] && return 0
  rm -f "$PIDFILE" "$RUN_DIR/events.fifo" 2>/dev/null
  export MODDIR
  export SIM_DATA_DIR="$DATA_DIR"
  BB=""
  for p in /data/adb/ksu/bin/busybox /data/adb/magisk/busybox; do
    [ -x "$p" ] && BB="$p" && break
  done
  if [ -n "$BB" ]; then
    "$BB" setsid /system/bin/sh "$MODDIR/bin/sim_countryd.sh" >/dev/null 2>&1 &
  else
    nohup /system/bin/sh "$MODDIR/bin/sim_countryd.sh" >/dev/null 2>&1 &
  fi
  i=0
  while [ "$i" -lt 20 ]; do
    pid=$(daemon_pid)
    [ -n "$pid" ] && return 0
    sleep 0.25
    i=$((i + 1))
  done
  return 1
}

# ---------------- Live status ----------------
screen_is_on() {
  w=$(dumpsys power 2>/dev/null | sed -n 's/.*mWakefulness=\([A-Za-z]*\).*/\1/p' | head -n 1)
  if [ "$w" = "Awake" ]; then echo 1; else echo 0; fi
}

get_top_packages() {
  dumpsys activity activities 2>/dev/null | grep 'topResumedActivity=' \
    | sed -n 's/.*topResumedActivity=ActivityRecord{[^ ]* [^ ]* \([^\/ ]*\)\/.*/\1/p'
}

S_SCREEN=0
S_TOP=""
refresh_live() {
  S_SCREEN=$(screen_is_on)
  S_TOP=$(get_top_packages | head -n 1)
}

pkg_state() {
  _p=$1
  if pidof "$_p" >/dev/null 2>&1; then
    _f=$(cmd activity isfrozen "$_p" 2>/dev/null | tr -d ' \r\n\t')
    if [ "$_f" = "true" ]; then echo frozen; return 0; fi
    if [ "$S_SCREEN" = "1" ] && [ "$S_TOP" = "$_p" ]; then echo foreground; else echo alive; fi
  else
    echo dead
  fi
}

pkg_in_list() {
  [ -n "$2" ] || return 1
  case " $2 " in *" $1 "*) return 0 ;; esac
  return 1
}

json_escape() {
  printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr '\n\r\t' '   '
}

# ---------------- Subcommands ----------------
cmd_start() {
  ensure_dirs
  if [ -f "$MODDIR/disable" ]; then
    echo "Module is disabled ($MODDIR/disable exists); run enable first"
    return 1
  fi
  pid=$(daemon_pid)
  if [ -n "$pid" ]; then
    echo "Daemon is already running (pid=$pid)"
    return 0
  fi
  if start_daemon_quiet; then
    pid=$(daemon_pid)
    echo "Daemon started (pid=$pid)"
    return 0
  fi
  echo "Failed to start daemon; check log: $LOG_FILE"
  return 1
}

cmd_stop() {
  stop_daemon_quiet
  echo "Daemon stopped (if a country code override was written, the original state was restored)"
}

cmd_restart() {
  stop_daemon_quiet
  if start_daemon_quiet; then
    pid=$(daemon_pid)
    echo "Daemon restarted (pid=$pid)"
    return 0
  fi
  echo "Failed to restart daemon; check log: $LOG_FILE"
  return 1
}

cmd_enable() {
  rm -f "$MODDIR/disable" 2>/dev/null
  if [ -f "$MODDIR/disable" ]; then
    echo "Failed to remove disable marker: $MODDIR/disable"
    return 1
  fi
  pid=$(daemon_pid)
  if [ -z "$pid" ]; then
    start_daemon_quiet || { echo "Enabled, but failed to start daemon"; return 1; }
  fi
  echo "Module enabled (daemon running)"
}

cmd_disable() {
  stop_daemon_quiet
  : > "$MODDIR/disable" 2>/dev/null
  echo "Module disabled (daemon stopped and original country code state restored)"
}

log_tail() {
  n=${1:-60}
  if [ ! -f "$LOG_FILE" ]; then
    echo "No log entries yet"
    return 0
  fi
  tail -n "$n" "$LOG_FILE" 2>/dev/null
}

cmd_status() {
  ensure_dirs
  refresh_live
  TARGETS=$(get_targets)
  SLOTS=$(get_slots)
  AC=$(get_active_code)
  IC=$(get_inactive_code)
  RC=$(get_recheck)
  pid=$(daemon_pid)
  MODIFIED=$(status_val MODIFIED)
  LAST_RESULT=$(status_val LAST_RESULT)
  LAST_CODE=$(status_val LAST_RESULT_CODE)
  LAST_TIME=$(status_val LAST_RESULT_TIME)
  LAST_DETAIL=$(status_val LAST_RESULT_DETAIL)

  echo "Module: sim_country_override $VERSION"
  if [ -f "$MODDIR/disable" ]; then echo "Module state: disabled ($MODDIR/disable)"; else echo "Module state: enabled"; fi
  if [ -n "$pid" ]; then echo "Daemon: running (pid=$pid)"; else echo "Daemon: not running"; fi
  if [ "$S_SCREEN" = "1" ]; then echo "Screen: on"; else echo "Screen: off"; fi
  echo "Top package: ${S_TOP:-none}"
  echo "Target packages: ${TARGETS:-(empty; no app bound)}"
  echo "ACTIVE_CODE: ${AC:-(empty; use SIM original system default)}"
  echo "INACTIVE_CODE: ${IC:-(empty; use SIM original system default)}"
  echo "SIM slots: $SLOTS  reconcile interval: ${RC}s"

  # Target app state (same unified rule as the daemon)
  is_active=0
  if [ -n "$TARGETS" ]; then
    for p in $TARGETS; do
      st=$(pkg_state "$p")
      echo "  Target package $p: $st"
      case "$st" in foreground|alive) is_active=1 ;; esac
    done
  fi
  if [ "$is_active" = "1" ]; then echo "Target app state: active"; else echo "Target app state: inactive"; fi

  # Actual slot values and original state
  for s in 0 1 2 3; do
    if pkg_in_list "$s" "$SLOTS" || [ -n "$(orig_field "$s" STATE)" ]; then
      cur=$(read_code "$s") || cur="<read failed / invalid slot>"
      if [ -z "$cur" ]; then cur_disp="(unset; using SIM original default)"; else cur_disp="$cur"; fi
      ost=$(orig_field "$s" STATE)
      if [ "$ost" = "unset" ]; then
        ost_disp="originally unset (restore uses clear-values)"
      elif [ "$ost" = "value" ]; then
        ost_disp="originally set to $(orig_field "$s" VALUE)"
      else
        ost_disp="not recorded yet (recorded before the first write)"
      fi
      echo "Slot $s: current country ISO override = $cur_disp"
      echo "        original state = $ost_disp"
    fi
  done

  if [ -z "$LAST_RESULT" ] || [ "$LAST_RESULT" = "none" ]; then
    echo "Last apply result: none"
  elif [ "$LAST_RESULT" = "ok" ]; then
    if [ "$LAST_CODE" = "__baseline__" ]; then
      echo "Last apply result: ok - restored SIM original state @ $LAST_TIME"
    else
      echo "Last apply result: ok - $LAST_CODE @ $LAST_TIME"
    fi
  else
    echo "Last apply result: failed - ${LAST_CODE:-unknown} ${LAST_DETAIL:-} @ $LAST_TIME"
  fi

  echo "--- Recent log ---"
  log_tail 8
}

cmd_status_json() {
  ensure_dirs
  refresh_live
  TARGETS=$(get_targets)
  SLOTS=$(get_slots)
  AC=$(get_active_code)
  IC=$(get_inactive_code)
  RC=$(get_recheck)
  pid=$(daemon_pid)
  disabled=false
  [ -f "$MODDIR/disable" ] && disabled=true
  running=false
  [ -n "$pid" ] && running=true

  # Target package states + overall state under the unified rule
  targets_json=""
  is_active=0
  for p in $TARGETS; do
    st=$(pkg_state "$p")
    case "$st" in foreground|alive) is_active=1 ;; esac
    [ -n "$targets_json" ] && targets_json="$targets_json,"
    targets_json="$targets_json{\"package\":\"$(json_escape "$p")\",\"state\":\"$st\"}"
  done
  if [ "$is_active" = "1" ]; then tstate="active"; else tstate="inactive"; fi

  # Slots: current actual value + original state (union of SIM_SLOTS and slots with recorded original state)
  slots_json=""
  for s in 0 1 2 3; do
    if pkg_in_list "$s" "$SLOTS" || [ -n "$(orig_field "$s" STATE)" ]; then
      cur=$(read_code "$s") || cur=""
      conf=false; pkg_in_list "$s" "$SLOTS" && conf=true
      cur_j=$(json_escape "$cur")
      o_st=$(orig_field "$s" STATE); o_st_j=$(json_escape "$o_st")
      o_val=$(orig_field "$s" VALUE); o_val_j=$(json_escape "$o_val")
      item="\"$s\":{\"value\":\"$cur_j\",\"configured\":$conf,\"original_state\":\"$o_st_j\",\"original_value\":\"$o_val_j\"}"
      [ -n "$slots_json" ] && slots_json="$slots_json,"
      slots_json="$slots_json$item"
    fi
  done

  LAST_RESULT=$(status_val LAST_RESULT); [ -n "$LAST_RESULT" ] || LAST_RESULT="none"
  LAST_CODE=$(status_val LAST_RESULT_CODE)
  LAST_TIME=$(status_val LAST_RESULT_TIME)
  LAST_DETAIL=$(status_val LAST_RESULT_DETAIL)
  APPLIED=$(status_val APPLIED_KEY)
  MODIFIED=$(status_val MODIFIED); [ -n "$MODIFIED" ] || MODIFIED=0
  SCREEN_JSON=0; [ "$S_SCREEN" = "1" ] && SCREEN_JSON=1

  printf '{\n'
  printf '  "version":"%s",\n' "$VERSION"
  printf '  "module_disabled":%s,\n' "$disabled"
  printf '  "daemon_running":%s,\n' "$running"
  printf '  "pid":"%s",\n' "$pid"
  printf '  "screen_awake":%s,\n' "$SCREEN_JSON"
  printf '  "top_package":"%s",\n' "$(json_escape "$S_TOP")"
  printf '  "target_state":"%s",\n' "$tstate"
  printf '  "targets":[%s],\n' "$targets_json"
  printf '  "slots":{%s},\n' "$slots_json"
  printf '  "applied_key":"%s",\n' "$(json_escape "$APPLIED")"
  printf '  "modified":%s,\n' "$MODIFIED"
  printf '  "last_result":{"result":"%s","code":"%s","time":"%s","detail":"%s"},\n' \
    "$(json_escape "$LAST_RESULT")" "$(json_escape "$LAST_CODE")" "$(json_escape "$LAST_TIME")" "$(json_escape "$LAST_DETAIL")"
  printf '  "config":{"TARGET_PACKAGES":"%s","SIM_SLOTS":"%s","ACTIVE_CODE":"%s","INACTIVE_CODE":"%s","RECHECK_SEC":"%s"}\n' \
    "$(json_escape "$TARGETS")" "$SLOTS" "$AC" "$IC" "$RC"
  printf '}\n'
}

cmd_config_json() {
  ensure_dirs
  TARGETS=$(get_targets)
  SLOTS=$(get_slots)
  AC=$(get_active_code)
  IC=$(get_inactive_code)
  RC=$(get_recheck)
  printf '{"TARGET_PACKAGES":"%s","SIM_SLOTS":"%s","ACTIVE_CODE":"%s","INACTIVE_CODE":"%s","RECHECK_SEC":"%s"}\n' \
    "$(json_escape "$TARGETS")" "$SLOTS" "$AC" "$IC" "$RC"
}

cmd_get_config() {
  ensure_dirs
  echo "TARGET_PACKAGES=\"$(get_targets)\""
  echo "SIM_SLOTS=\"$(get_slots)\""
  echo "ACTIVE_CODE=\"$(get_active_code)\""
  echo "INACTIVE_CODE=\"$(get_inactive_code)\""
  echo "RECHECK_SEC=$(get_recheck)"
}

set_one_config() {
  _k=$1; _v=$2
  _tmp="$CONFIG.tmp.$$"
  awk -v k="$_k" -v v="$_v" '
    BEGIN { done=0 }
    index($0, k "=") == 1 { print k "=\"" v "\""; done=1; next }
    { print }
    END { if (!done) print k "=\"" v "\"" }
  ' "$CONFIG" > "$_tmp" 2>/dev/null && mv -f "$_tmp" "$CONFIG" && chmod 600 "$CONFIG" 2>/dev/null
}

cmd_set_config() {
  ensure_dirs
  [ "$#" -gt 0 ] || { echo "Usage: set-config KEY=VALUE ..."; return 1; }

  # Two phases: validate and stage everything first, then write atomically
  _tmpv="$RUN_DIR/setcfg.$$"
  : > "$_tmpv"
  for arg in "$@"; do
    case "$arg" in
      *=*) ;;
      *) echo "Invalid argument format: $arg (expected KEY=VALUE)"; return 1 ;;
    esac
    k=${arg%%=*}
    v=${arg#*=}
    case "$k" in
      TARGET_PACKAGES|SIM_SLOTS|ACTIVE_CODE|INACTIVE_CODE|RECHECK_SEC) ;;
      *) echo "Unknown configuration key: $k"; return 1 ;;
    esac

    if [ "$k" = "TARGET_PACKAGES" ]; then
      v=$(printf '%s' "$v" | tr ',' ' ' | awk '{ $1=$1; print }')
      newv=""
      for tok in $v; do
        if ! printf '%s' "$tok" | grep -Eq '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$'; then
          echo "Invalid package name: $tok (example: com.android.settings; separate multiple names with spaces)"
          return 1
        fi
        case " $newv " in *" $tok "*) ;; *) newv="${newv:+$newv }$tok" ;; esac
      done
      v="$newv"
    elif [ "$k" = "SIM_SLOTS" ]; then
      v=$(printf '%s' "$v" | tr ',' ' ')
      newslots=""
      for tok in $v; do
        case "$tok" in
          0|1|2|3) case " $newslots " in *" $tok "*) ;; *) newslots="${newslots:+$newslots }$tok" ;; esac ;;
          *) echo "Invalid SIM slot: $tok (only 0-3 are supported)"; return 1 ;;
        esac
      done
      [ -n "$newslots" ] || { echo "SIM slots cannot be empty (select at least one of 0-3)"; return 1; }
      # Sort in 0..3 order
      sorted=""
      for s in 0 1 2 3; do
        case " $newslots " in *" $s "*) sorted="${sorted:+$sorted }$s" ;; esac
      done
      v="$sorted"
    elif [ "$k" = "ACTIVE_CODE" ] || [ "$k" = "INACTIVE_CODE" ]; then
      v=$(trim "$v" | tr '[:upper:]' '[:lower:]')
      if [ -n "$v" ] && ! valid_code "$v"; then
        echo "Invalid country code: $v (must be two-letter ISO 3166-1 alpha-2, e.g. us or jp; empty means use SIM original system default)"
        return 1
      fi
    elif [ "$k" = "RECHECK_SEC" ]; then
      v=$(trim "$v")
      if ! is_uint "$v" || [ "$v" -lt 1 ] || [ "$v" -gt 300 ]; then
        echo "RECHECK_SEC must be an integer from 1 to 300"
        return 1
      fi
    fi

    printf '%s|%s\n' "$k" "$v" >> "$_tmpv"
  done

  cp -f "$CONFIG" "$CONFIG.bak" 2>/dev/null
  while IFS='|' read -r k v; do
    [ -n "$k" ] || continue
    if ! set_one_config "$k" "$v"; then
      echo "Failed to write configuration: $k"
      cp -f "$CONFIG.bak" "$CONFIG" 2>/dev/null
      rm -f "$_tmpv"
      return 1
    fi
  done < "$_tmpv"
  rm -f "$_tmpv"

  if [ -f "$MODDIR/disable" ]; then
    echo "OK configuration saved (module is currently disabled; daemon not started)"
    return 0
  fi
  if cmd_restart >/dev/null 2>&1; then
    pid=$(daemon_pid)
    echo "OK configuration saved and daemon restarted (pid=${pid:-?})"
    return 0
  fi
  echo "Configuration saved, but daemon restart failed; check log: $LOG_FILE"
  return 1
}

cmd_baseline() {
  ensure_dirs
  if [ ! -f "$ORIG_FILE" ]; then
    echo "No original state recorded yet (the daemon records it automatically before its first write to a slot)"
    return 0
  fi
  echo "Recorded original CarrierConfig override state ($ORIG_FILE):"
  grep -E '^SLOT_[0-3]_(STATE|VALUE)=' "$ORIG_FILE" 2>/dev/null
}

cmd_restore() {
  ensure_dirs
  restore_baseline_all
  echo "Restored from the recorded original state (unset -> clear-values; value -> write back the original value)"
}

cmd_uninstall() {
  stop_daemon_quiet
  restore_baseline_all
  rm -rf "$DATA_DIR" 2>/dev/null
  if [ "$MODDIR" = "$DEFAULT_MODDIR" ]; then
    cd / 2>/dev/null
    rm -rf "$MODDIR" 2>/dev/null
  fi
  echo "Uninstalled: original state restored; data and module directory removed"
}

cmd_log() {
  log_tail "${1:-60}"
}

cmd_version() { echo "sim_country_override $VERSION"; }

case "${1:-status}" in
  start) cmd_start ;;
  stop) cmd_stop ;;
  restart) cmd_restart ;;
  enable) cmd_enable ;;
  disable) cmd_disable ;;
  status) cmd_status ;;
  status-json) cmd_status_json ;;
  config-json) cmd_config_json ;;
  log) cmd_log "${2:-60}" ;;
  get-config) cmd_get_config ;;
  set-config) shift; cmd_set_config "$@" ;;
  baseline) cmd_baseline ;;
  restore) cmd_restore ;;
  uninstall) cmd_uninstall ;;
  version) cmd_version ;;
  *) echo "Unknown command: $1"; echo "Available commands: start|stop|restart|enable|disable|status|status-json|config-json|log [N]|get-config|set-config K=V...|baseline|restore|uninstall|version"; exit 1 ;;
esac