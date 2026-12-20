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
  [ -n "$iphone" ] && shoot_ios iphone "$iphone" list profile conversation modelPicker modelPickerSearch approvals settings pairing unpaired
  [ -n "$ipad" ] && shoot_ios ipad "$ipad" list profile conversation modelPicker modelPickerSearch approvals settings unpaired
  # A foldable iPhone, if this Xcode has one: made from its device type when no simulator exists.
  duo=$(device "iPhone Duo")
  if [ -z "$duo" ]; then
    dtype=$(xcrun simctl list devicetypes -j | jq -r '[.devicetypes[] | select(.name | test("Duo|Fold"))] | last | .identifier // empty')
    runtime=$(xcrun simctl list runtimes -j | jq -r '[.runtimes[] | select(.platform == "iOS" and .isAvailable)] | last | .identifier // empty')
    if [ -n "$dtype" ] && [ -n "$runtime" ]; then
      duo=$(xcrun simctl create "Kip foldable" "$dtype" "$runtime" || true)
    fi
  fi
  if [ -n "$duo" ]; then
    shoot_ios duo "$duo" list conversation
  else
    echo "no foldable iPhone simulator in this Xcode"
  fi
else
  echo "no iOS Simulator build at $ios_app" >&2
fi

if [ -d "$mac_app" ]; then
  # The shell can't record other apps' windows on a hosted runner (screencapture shows only the
  # desktop), so the app draws its own window and prints it as base64 (Kip/App/WindowSnapshot.swift).
  for appearance in light dark; do
    for screen in list profile settings unpaired conversation modelPicker modelPickerSearch; do
      log=$(mktemp)
      KIP_DEMO=1 KIP_DEMO_SCREEN="$screen" KIP_DEMO_APPEARANCE="$appearance" KIP_SNAPSHOT=1 \
        "$mac_app/Contents/MacOS/Kip" >"$log" 2>&1 &
      pid=$!
      for _ in $(seq 1 30); do
        kill -0 "$pid" 2>/dev/null || break
        sleep 1
      done
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      shot="$out/mac-$screen-$appearance.png"
      awk '/^KIP_SNAPSHOT_END$/ {p=0} p {print} /^KIP_SNAPSHOT_BEGIN$/ {p=1}' "$log" | base64 -D >"$shot" || true
      if [ ! -s "$shot" ]; then
        rm -f "$shot"
        echo "no Mac screenshot ($screen, $appearance); the app printed:" >&2
        grep -v '^[A-Za-z0-9+/=]*$' "$log" | tail -40 >&2 || true
      fi
      rm -f "$log"
    done
  done
fi

ls -l "$out"
