#!/bin/sh
# Manual cleanup if the app is already gone. Normally use the menu: 卸载后台服务…
#   sudo sh uninstall.sh [--purge]    --purge also deletes config, history and log.
set -e
[ "$(id -u)" = 0 ] || { echo "run with sudo" >&2; exit 1; }
launchctl bootout system/xyz.nows.fancontrol.privileged 2>/dev/null || true   # daemon restores fan auto mode on exit
[ -L /usr/local/bin/fanctl ] && rm -f /usr/local/bin/fanctl
if [ "$1" = "--purge" ]; then
  rm -rf "/Library/Application Support/FanControl" /Library/Logs/FanControl.log
fi
echo "FanControl service stopped. Remove FanControl.app from Applications to finish."
