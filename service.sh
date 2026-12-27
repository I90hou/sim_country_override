#!/system/bin/sh
# KernelSU boot service: wait for system boot completion, then start the single daemon.

MODDIR="${MODDIR:-${0%/*}}"
[ -f "$MODDIR/disable" ] && exit 0

BB=""
for p in /data/adb/ksu/bin/busybox /data/adb/magisk/busybox; do
  [ -x "$p" ] && BB="$p" && break
done

(
  i=0
  while [ "$(getprop sys.boot_completed 2>/dev/null)" != "1" ]; do
    [ "$i" -ge 90 ] && break
    sleep 1
    i=$((i + 1))
  done
  export MODDIR
  if [ -n "$BB" ]; then
    "$BB" setsid /system/bin/sh "$MODDIR/bin/sim_country.sh" start >/dev/null 2>&1 &
  else
    nohup /system/bin/sh "$MODDIR/bin/sim_country.sh" start >/dev/null 2>&1 &
  fi
) &
exit 0
