#!/system/bin/sh
# KernelSU module card "action" button: show current status and recent log lines.
MODDIR="${MODDIR:-${0%/*}}"
exec /system/bin/sh "$MODDIR/bin/sim_country.sh" status
