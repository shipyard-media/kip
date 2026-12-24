#!/bin/bash
# Screenshots of Kip in demo mode (KIP_DEMO=1: a pretend agent, no network), light and dark,
# on an iPhone, an iPad and the Mac. Run after building into build/DerivedData:
#
#   xcodebuild build -project Kip.xcodeproj -scheme Kip -destination 'platform=macOS' -derivedDataPath build/DerivedData
#   xcodebuild build -project Kip.xcodeproj -scheme Kip -destination 'generic/platform=iOS Simulator' -derivedDataPath build/DerivedData
#   scripts/screenshots.sh
#
# PNGs go to build/shots. Each simulator's status bar is set to 9:41 with full bars.
#
# SCREENSHOTS_LIB_ONLY=1 loads the helper functions without taking any screenshots, so
# scripts/test-screenshots.sh can test them.
set -euo pipefail

out=build/shots
products=build/DerivedData/Build/Products
ios_app="$products/Debug-iphonesimulator/Kip.app"
mac_app="$products/Debug/Kip.app"
bundle=media.shipyard.kip   # iPhone and iPad; the Mac app is opened by its path

# The last available simulator whose name starts with $1 (on the newest runtime listed),
# skipping foldables (iPhone Duo and the like), which are captured separately.
device() {
  xcrun simctl list devices available -j |
    jq -r --arg p "$1" '[.devices | to_entries[] | select(.key | test("iOS")) | .value[]
      | select(.name | startswith($p)) | select(.name | test("Duo|Fold") | not)] | last | .udid // empty'
}

# Like device, but only foldable iPhones.
foldable_device() {
  xcrun simctl list devices available -j |
    jq -r --arg p "$1" '[.devices | to_entries[] | select(.key | test("iOS")) | .value[]
      | select(.name | startswith($p)) | select(.name | test("Duo|Fold"))] | last | .udid // empty'
}

# Reads the display list simctl prints when it can't choose a display, for example:
#     --display=3  LCD-1 (primary-1) 2007x2853
#     --display=1  LCD (primary) 1398x2034
# and prints the --display values to try, one per line: the display marked "(primary)" first,
# then the others from largest to smallest.
display_choices() {
  awk '
    match($0, /--display=[^[:space:]]+/) {
      id = substr($0, RSTART + 10, RLENGTH - 10)
      area = 0
      if (match($0, /[0-9]+x[0-9]+/)) {
        split(substr($0, RSTART, RLENGTH), wh, "x")
        area = wh[1] * wh[2]
      }
      primary = ($0 ~ /\(primary\)/) ? 1 : 0
      printf "%d %d %s\n", primary, area, id
    }
  ' | sort -k1,1nr -k2,2nr | awk '{ print $3 }'
}

# screenshot <udid> <file>
# Takes a screenshot of a booted simulator. Single-display simulators are captured as before.
# A simulator with more than one display (such as the iPhone Duo) makes simctl refuse to pick
# one ("Cannot choose between 2 displays. Specify one with --display", exit 22); then the
# displays it lists are tried with --display, the "(primary)" one first, until one works.
screenshot() {
  local udid=$1 file=$2 err choices display
  err=$(mktemp)
  if xcrun simctl io "$udid" screenshot "$file" >/dev/null 2>"$err"; then
    cat "$err" >&2
    rm -f "$err"
    return 0
  fi
  if ! grep -q 'Cannot choose between' "$err"; then
    cat "$err" >&2
    rm -f "$err"
    return 1
  fi
  choices=$(display_choices <"$err")
  cat "$err" >&2
  for display in $choices; do
    rm -f "$file"
    if xcrun simctl io "$udid" screenshot --display="$display" "$file" >/dev/null 2>"$err" && [ -s "$file" ]; then
      echo "captured display $display of simulator $udid"
      rm -f "$err"
      return 0
    fi
    echo "display $display of simulator $udid didn't give a screenshot:" >&2
    cat "$err" >&2
  done
  rm -f "$err" "$file"
  echo "couldn't capture any display of simulator $udid" >&2
  return 1
}

# Simulator reboot/retry.
#
# CoreSimulator sometimes dies mid-run (NSMachErrorDomain code=-308, "(ipc/mig) server died",
# simctl exit status 204), or a capture fails, hangs, or writes a missing or tiny PNG.
# When that happens the simulator is shut down and booted again, the app is reinstalled,
# the status bar and appearance are set again, and the step is retried, up to
# SCREENSHOTS_SIM_ATTEMPTS tries in all (default 3). If it still fails, the script exits
# non-zero so the failure stays loud.
sim_attempts=${SCREENSHOTS_SIM_ATTEMPTS:-3}
sim_timeout=${SCREENSHOTS_SIM_TIMEOUT:-600}
min_png_bytes=${SCREENSHOTS_MIN_PNG_BYTES:-1024}
settle_seconds=${SCREENSHOTS_SETTLE_SECONDS:-4}

# State to restore after a reboot.
sim_appearance=""

# run_logged <errfile> <cmd...>: runs cmd, copies its stderr to ours and to errfile, lets its
# stdout through, and returns cmd's status. A command that hangs is stopped after
# sim_timeout seconds (status 124), together with everything it started.
run_logged() {
  local err=$1 pid rc=0 ticks=0 limit monitor=0
  shift
  limit=$((sim_timeout * 5))
  : >"$err"
  rm -f "$err.rc"
  # The exit status goes to a file, so a finished child isn't mistaken for a running one
  # (kill -0 still succeeds on a zombie that hasn't been waited for).
  # Monitor mode puts the job in its own process group, so a timeout can stop the whole tree.
  case $- in *m*) ;; *) monitor=1; set -m ;; esac
  ( rc=0; "$@" 2>"$err" || rc=$?; echo "$rc" >"$err.rc" ) &
  pid=$!
  [ "$monitor" -eq 1 ] && set +m
  while [ ! -f "$err.rc" ]; do
    if ! kill -0 "$pid" 2>/dev/null; then
      sleep 0.2
      [ -f "$err.rc" ] || echo 1 >"$err.rc"
      break
    fi
    if [ "$ticks" -ge "$limit" ]; then
      echo "screenshots: '$*' still running after ${sim_timeout}s; stopping it" >&2
      kill -TERM -- "-$pid" 2>/dev/null || kill "$pid" 2>/dev/null || true
      sleep 1
      kill -KILL -- "-$pid" 2>/dev/null || kill -9 "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      cat "$err" >&2
      rm -f "$err.rc"
      return 124
    fi
    sleep 0.2
    ticks=$((ticks + 1))
  done
  wait "$pid" 2>/dev/null || true
  rc=$(cat "$err.rc")
  cat "$err" >&2
  rm -f "$err.rc"
  return "$rc"
}

# png_ok <file>: the file exists, is at least min_png_bytes long, and starts with the PNG signature.
png_ok() {
  local file=$1 size sig
  [ -s "$file" ] || return 1
  size=$(stat -f %z "$file" 2>/dev/null || stat -c %s "$file")
  [ "$size" -ge "$min_png_bytes" ] || return 1
  sig=$(od -An -tx1 -N8 "$file" | tr -d ' \n')
  [ "$sig" = "89504e470d0a1a0a" ]
}

# reboot_simulator <udid>: shutdown, boot, wait for boot, reinstall the app, and restore the
# status bar override and the appearance. Returns non-zero if the simulator doesn't come
# back or the app or its display settings can't be restored.
reboot_simulator() {
  local udid=$1 err rc=0
  echo "screenshots: shutting down and rebooting simulator $udid" >&2
  err=$(mktemp)
  run_logged "$err" xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1 || true
  run_logged "$err" xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
  run_logged "$err" xcrun simctl boot "$udid" >&2 || true
  run_logged "$err" xcrun simctl bootstatus "$udid" -b >&2 || { echo "screenshots: simulator $udid didn't boot again" >&2; rc=1; }
  if [ "$rc" -eq 0 ]; then
    run_logged "$err" xcrun simctl install "$udid" "$ios_app" >&2 || { echo "screenshots: couldn't reinstall the app on $udid" >&2; rc=1; }
  fi
  if [ "$rc" -eq 0 ]; then
    run_logged "$err" xcrun simctl status_bar "$udid" override --time 9:41 --dataNetwork wifi --wifiMode active \
      --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100 >&2 \
      || { echo "screenshots: couldn't restore the status bar on $udid" >&2; rc=1; }
  fi
  if [ "$rc" -eq 0 ] && [ -n "$sim_appearance" ]; then
    run_logged "$err" xcrun simctl ui "$udid" appearance "$sim_appearance" >&2 \
      || { echo "screenshots: couldn't restore the $sim_appearance appearance on $udid" >&2; rc=1; }
  fi
  rm -f "$err"
  return "$rc"
}

# with_sim_retry <udid> <what> <function> [args...]: calls the function; if it fails, reboots
# the simulator and tries again, up to sim_attempts tries. Returns non-zero when all fail.
# A reboot that fails uses up the next try.
with_sim_retry() {
  local udid=$1 what=$2 attempt=1 rc=0
  shift 2
  while :; do
    rc=0
    "$@" || rc=$?
    if [ "$rc" -eq 0 ]; then
      return 0
    fi
    if [ "$attempt" -ge "$sim_attempts" ]; then
      echo "screenshots: $what failed on simulator $udid (status $rc) after $attempt attempt(s); giving up" >&2
      return "$rc"
    fi
    echo "screenshots: $what failed on simulator $udid (status $rc), attempt $attempt of $sim_attempts; rebooting the simulator and retrying" >&2
    attempt=$((attempt + 1))
    if ! reboot_simulator "$udid"; then
      if [ "$attempt" -ge "$sim_attempts" ]; then
        echo "screenshots: rebooting simulator $udid failed, attempt $attempt of $sim_attempts; giving up" >&2
        return 1
      fi
      echo "screenshots: rebooting simulator $udid failed, attempt $attempt of $sim_attempts; trying the reboot again" >&2
      attempt=$((attempt + 1))
    fi
  done
}

prepare_sim() {
  local udid=$1 err rc=0
  err=$(mktemp)
  run_logged "$err" xcrun simctl boot "$udid" >/dev/null 2>&1 || true
  run_logged "$err" xcrun simctl bootstatus "$udid" -b || rc=$?
  if [ "$rc" -eq 0 ]; then run_logged "$err" xcrun simctl install "$udid" "$ios_app" || rc=$?; fi
  if [ "$rc" -eq 0 ]; then
    run_logged "$err" xcrun simctl status_bar "$udid" override --time 9:41 --dataNetwork wifi --wifiMode active \
      --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100 || rc=$?
  fi
  rm -f "$err"
  return "$rc"
}

set_appearance() {
  local udid=$1 appearance=$2 err rc=0
  err=$(mktemp)
  run_logged "$err" xcrun simctl ui "$udid" appearance "$appearance" || rc=$?
  rm -f "$err"
  return "$rc"
}

# capture_screen <udid> <screen> <file>: relaunch the app on that demo screen and capture it.
# Fails if launching fails or the PNG is missing, empty, tiny, or not a PNG.
capture_screen() {
  local udid=$1 screen=$2 file=$3 err rc=0
  err=$(mktemp)
  rm -f "$file"
  run_logged "$err" xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1 || true
  run_logged "$err" env SIMCTL_CHILD_KIP_DEMO=1 SIMCTL_CHILD_KIP_DEMO_SCREEN="$screen" \
    xcrun simctl launch "$udid" "$bundle" || rc=$?
  if [ "$rc" -eq 0 ]; then
    sleep "$settle_seconds"
    run_logged "$err" screenshot "$udid" "$file" || rc=$?
  fi
  if [ "$rc" -eq 0 ] && ! png_ok "$file"; then
    echo "screenshots: $file is missing, empty, or not a usable PNG after capture" >&2
    rc=1
  fi
  if [ "$rc" -ne 0 ]; then
    rm -f "$file"
  fi
  rm -f "$err"
  return "$rc"
}

shoot_ios() {
  local name=$1 udid=$2
  shift 2
  echo "== $name ($udid)"
  sim_appearance=""
  local rc=0 err
  with_sim_retry "$udid" "preparing the simulator" prepare_sim "$udid" || return $?
  for appearance in light dark; do
    sim_appearance=$appearance
    with_sim_retry "$udid" "setting the $appearance appearance" set_appearance "$udid" "$appearance" || return $?
    for screen in "$@"; do
      with_sim_retry "$udid" "capturing $name-$screen-$appearance" capture_screen "$udid" "$screen" "$out/$name-$screen-$appearance.png" || return $?
    done
  done
  err=$(mktemp)
  run_logged "$err" xcrun simctl terminate "$udid" "$bundle" >/dev/null 2>&1 || true
  run_logged "$err" xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true
  rm -f "$err"
  return "$rc"
}

main() {
mkdir -p "$out"

if [ -d "$ios_app" ]; then
  iphone=$(device "iPhone 17")
  [ -n "$iphone" ] || iphone=$(device "iPhone")
  ipad=$(device "iPad Pro")
  [ -n "$ipad" ] || ipad=$(device "iPad")
  [ -n "$iphone" ] && shoot_ios iphone "$iphone" list profile conversation steer inspector inspectorLinks modelPicker modelPickerSearch reauthPrompt settingsCard approvals settings skillsList connectors pairing unpaired
  [ -n "$ipad" ] && shoot_ios ipad "$ipad" list profile conversation steer inspector inspectorLinks modelPicker modelPickerSearch reauthPrompt settingsCard approvals settings skillsList connectors unpaired
  # A foldable iPhone, if this Xcode has one: made from its device type when no simulator exists.
  duo=$(foldable_device "iPhone Duo")
  [ -n "$duo" ] || duo=$(foldable_device "iPhone")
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
    for screen in list profile settings subscriptionSignIn skillsList connectors addConnector unpaired unpairedProblem pairing pairingProblem conversation steer inspector inspectorLinks modelPicker modelPickerSearch reauthPrompt settingsCard; do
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
}

if [ "${SCREENSHOTS_LIB_ONLY:-}" != 1 ]; then
  main
fi
