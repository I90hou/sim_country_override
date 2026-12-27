#!/bin/sh
# Package/deploy script: build a local ZIP, optionally install it on a device via adb (root required).
# Usage:
#   ./build.sh                               Build only dist/sim_country_override-v2.0.3.zip
#   ADB_DEVICE=<serial> ./build.sh install   Build, push, install and start on the device
set -e
cd "$(dirname "$0")"
MODID=sim_country_override
VER=v2.0.3
ZIP="dist/${MODID}-${VER}.zip"
DEV="${ADB_DEVICE:-}"
ADB="${ADB:-adb}"

mkdir -p dist
rm -f "$ZIP"
zip -qr "$ZIP" module.prop config.conf service.sh action.sh uninstall.sh bin webroot README.md LICENSE -x '*.DS_Store' '*/.DS_Store'
echo "Created $ZIP"
ls -l "$ZIP"

if [ "${1:-}" = "install" ]; then
  if [ -z "$DEV" ]; then
    echo "ADB_DEVICE environment variable must be set to the target device serial" >&2
    exit 1
  fi
  echo "Pushing and installing to device ($DEV) ..."
  "$ADB" -s "$DEV" push "$ZIP" "/data/local/tmp/${MODID}-${VER}.zip"
  "$ADB" -s "$DEV" shell "su -c '
    set -e
    rm -rf /data/adb/modules/${MODID}.new
    mkdir -p /data/adb/modules/${MODID}.new
    cd /data/adb/modules/${MODID}.new
    unzip -oq /data/local/tmp/${MODID}-${VER}.zip
    chmod 755 service.sh action.sh uninstall.sh bin/sim_country.sh bin/sim_countryd.sh
    chmod 644 module.prop config.conf webroot/index.html README.md LICENSE
    # Upgrade preserves the data directory; first install creates the default config.
    mkdir -p /data/adb/${MODID}/run
    rm -rf /data/adb/modules/${MODID}
    mv /data/adb/modules/${MODID}.new /data/adb/modules/${MODID}
    if [ ! -f /data/adb/${MODID}/config.conf ]; then
      cp /data/adb/modules/${MODID}/config.conf /data/adb/${MODID}/config.conf
      chmod 600 /data/adb/${MODID}/config.conf
    fi
    rm -f /data/adb/modules/${MODID}/disable
    /system/bin/sh /data/adb/modules/${MODID}/bin/sim_country.sh restart
  '"
fi
