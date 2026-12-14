#!/bin/sh
# Remove FanControl. Run with: sudo sh uninstall.sh   (add --purge to also delete config and history)
set -e
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
launchctl bootout system/xyz.nows.fancontrol.privileged 2>/dev/null || true   # daemon restores fan auto mode on exit
/Applications/FanControl.app/Contents/MacOS/fanctl auto 2>/dev/null || true
pkill -x FanControl 2>/dev/null || true
rm -f /Library/LaunchDaemons/xyz.nows.fancontrol.privileged.plist /usr/local/bin/fanctl
rm -rf /Applications/FanControl.app
pkgutil --forget xyz.nows.fancontrol >/dev/null 2>&1 || true
[ "$1" = "--purge" ] && rm -rf "/Library/Application Support/FanControl" /Library/Logs/FanControl.log
echo "FanControl removed."
