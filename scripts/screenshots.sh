#!/bin/bash
# Screenshots of Kip in demo mode (KIP_DEMO=1: a pretend agent, no network), light and dark,
# on an iPhone, an iPad and the Mac. Run after building into build/DerivedData:
#
#   xcodebuild build -project Kip.xcodeproj -scheme Kip -destination 'platform=macOS' -derivedDataPath build/DerivedData
#   xcodebuild build -project Kip.xcodeproj -scheme Kip -destination 'generic/platform=iOS Simulator' -derivedDataPath build/DerivedData
#   scripts/screenshots.sh
#
# PNGs go to build/shots. Each simulator's status bar is set to 9:41 with full bars.
set -euo pipefail

out=build/shots
products=build/DerivedData/Build/Products
ios_app="$products/Debug-iphonesimulator/Kip.app"
mac_app="$products/Debug/Kip.app"
bundle=com.toddw.Kip
mkdir -p "$out"

# The first available simulator whose name starts with $1 (on the newest runtime listed).
device() {
  xcrun simctl list devices available -j |
    jq -r --arg p "$1" '[.devices | to_entries[] | select(.key | test("iOS")) | .value[]
      | select(.name | startswith($p))] | last | .udid // empty'
}

shoot_ios() {
  local name=$1 udid=$2
  shift 2
  echo "== $name ($udid)"
  xcrun simctl boot "$udid" 2>/dev/null || true
  xcrun simctl bootstatus "$udid" -b
  xcrun simctl install "$udid" "$ios_app"
  xcrun simctl status_bar "$udid" override --time 9:41 --dataNetwork wifi --wifiMode active \
    --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
  for appearance in light dark; do
    xcrun simctl ui "$udid" appearance "$appearance"
    for screen in "$@"; do
      xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
      SIMCTL_CHILD_KIP_DEMO=1 SIMCTL_CHILD_KIP_DEMO_SCREEN="$screen" \
        xcrun simctl launch "$udid" "$bundle" >/dev/null
      sleep 4
      xcrun simctl io "$udid" screenshot "$out/$name-$screen-$appearance.png" >/dev/null
    done
  done
  xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
  xcrun simctl shutdown "$udid" || true
}

if [ -d "$ios_app" ]; then
  iphone=$(device "iPhone 17")
  [ -n "$iphone" ] || iphone=$(device "iPhone")
  ipad=$(device "iPad Pro")
  [ -n "$ipad" ] || ipad=$(device "iPad")
  [ -n "$iphone" ] && shoot_ios iphone "$iphone" list conversation approvals settings
  [ -n "$ipad" ] && shoot_ios ipad "$ipad" conversation approvals
else
  echo "no iOS Simulator build at $ios_app" >&2
fi

if [ -d "$mac_app" ]; then
  # The whole screen: a hosted runner shows nothing else. AppleInterfaceStyle as an argument
  # sets the app's appearance without changing the runner's.
  for appearance in light dark; do
    args=()
    [ "$appearance" = dark ] && args=(-AppleInterfaceStyle Dark)
    KIP_DEMO=1 KIP_DEMO_SCREEN=conversation "$mac_app/Contents/MacOS/Kip" "${args[@]}" &
    pid=$!
    sleep 5
    screencapture -x "$out/mac-conversation-$appearance.png" || echo "screencapture failed" >&2
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
  done
fi

ls -l "$out"
