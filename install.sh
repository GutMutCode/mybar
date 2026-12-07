#!/bin/sh
# Build MyBar, wrap it in ~/Applications/MyBar.app, link the `mybar` CLI,
# install the login LaunchAgent and (re)start it.
set -e
cd "$(dirname "$0")"
swift build -c release

APP="$HOME/Applications/MyBar.app"
LABEL="com.gutmutcode.mybar"
AGENT="$HOME/Library/LaunchAgents/$LABEL.plist"

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/MyBar "$APP/Contents/MacOS/MyBar"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/bluetooth.sh "$APP/Contents/Resources/bluetooth.sh"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
chmod +x "$APP/Contents/Resources/bluetooth.sh"
# Sign with a stable identity when one exists: the Accessibility grant (app menus) is tied to the
# signature, and an ad-hoc signature changes with every build, so macOS would forget it each time.
IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development|Developer ID/ {print $2; exit}')
codesign --force --sign "${IDENTITY:--}" "$APP" >/dev/null 2>&1 || codesign --force --sign - "$APP" >/dev/null 2>&1
ln -sf "$APP/Contents/MacOS/MyBar" /opt/homebrew/bin/mybar

# Login item (LaunchAgent): starts at login, restarts only after a crash.
sed "s|__APP__|$APP|" Resources/$LABEL.plist > "$AGENT"
if launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1; then
  launchctl kickstart -k "gui/$(id -u)/$LABEL"
else
  # stop a copy started by hand, so the agent's copy isn't rejected as a duplicate
  pkill -f "MyBar.app/Contents/MacOS/MyBar" 2>/dev/null && sleep 1 || true
  launchctl bootstrap "gui/$(id -u)" "$AGENT"
fi
echo "MyBar installed and started (login item: $AGENT)."
