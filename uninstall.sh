#!/system/bin/sh
# Safe uninstall script v2.0.3
# Note: this script never sources or dots the user-editable configuration file;
# every value is read with a whitelist/line-based parser.
# Restore logic uses the original CarrierConfig override state recorded before the module's first write:
#   - originally unset  -> cmd phone cc clear-values -s <slot> (real clear; never writes "", null or cn)
#   - originally a value -> cmd phone cc set-value -s <slot> -p sim_country_iso_override_string <original value>
MODDIR="${MODDIR:-${0%/*}}"
DATA_DIR=/data/adb/sim_country_override
CLI="$MODDIR/bin/sim_country.sh"

# 1) Stop the daemon (stop restores the original state; also covers a previously killed daemon).
if [ -x "$CLI" ]; then
  /system/bin/sh "$CLI" stop >/dev/null 2>&1
  /system/bin/sh "$CLI" restore >/dev/null 2>&1
fi

# 2) Fallback cleanup of a leftover daemon process (only a PID from the pidfile whose cmdline matches).
PIDFILE="$DATA_DIR/run/daemon.pid"
if [ -f "$PIDFILE" ]; then
  pid=$(cat "$PIDFILE" 2>/dev/null)
  case "$pid" in
    ''|*[!0-9]*) pid="" ;;
  esac
  if [ -n "$pid" ] && [ -r "/proc/$pid/cmdline" ]; then
    cmd=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null)
    case "$cmd" in
      *sim_countryd*)
        kill "$pid" 2>/dev/null
        sleep 0.5
        kill -9 "$pid" 2>/dev/null
        ;;
    esac
  fi
fi

# 3) If the CLI is unavailable (e.g. module directory partially removed), restore safely directly from the original state file.
ORIG="$DATA_DIR/original_override.conf"
if [ ! -x "$CLI" ] && [ -f "$ORIG" ]; then
  orig_field() {
    awk -v k="SLOT_${1}_${2}=" 'index($0,k)==1 {print substr($0,length(k)+1); exit}' "$ORIG" 2>/dev/null
  }
  read_code() {
    out=$(cmd phone cc get-value -s "$1" sim_country_iso_override_string 2>/dev/null) || return 1
    v=$(printf '%s\n' "$out" | awk 'NR==1{print $NF}')
    case "$v" in
      '""'|'null'|'') ;;
      '"'*'"') v=${v#\"}; v=${v%\"}; printf '%s' "$v" ;;
      *) printf '%s' "$v" ;;
    esac
  }
  for s in 0 1 2 3; do
    st=$(orig_field "$s" STATE)
    [ -n "$st" ] || continue
    cur=$(read_code "$s") || continue
    if [ "$st" = "unset" ]; then
      [ -z "$cur" ] && continue
      cmd phone cc clear-values -s "$s" >/dev/null 2>&1
    elif [ "$st" = "value" ]; then
      val=$(orig_field "$s" VALUE)
      [ -n "$val" ] || continue
      [ "$cur" = "$val" ] && continue
      cmd phone cc set-value -s "$s" -p sim_country_iso_override_string "$val" >/dev/null 2>&1
    fi
  done
fi

# 4) Remove module data directory (config, original state, logs, runtime files).
rm -rf "$DATA_DIR"
exit 0
