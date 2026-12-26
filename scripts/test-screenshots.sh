#!/bin/bash
# Tests for the simulator screenshot helpers in scripts/screenshots.sh.
# A fake xcrun stands in for simctl, so this runs anywhere bash and jq are installed.
#
#   scripts/test-screenshots.sh
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fails=0
check() {
  local what=$1 expected=$2 actual=$3
  if [ "$expected" = "$actual" ]; then
    echo "ok: $what"
  else
    echo "FAIL: $what"
    echo "  expected: $expected"
    echo "  actual:   $actual"
    fails=$((fails + 1))
  fi
}

# Fake xcrun: "simctl io <udid> screenshot [--display=<id>] <file>".
# FAKE_MODE=single: one display, a plain screenshot works.
# FAKE_MODE=duo: two displays; without --display it fails like the iPhone Duo on Xcode 27.
#   With --display it writes the file, unless the id is listed in FAKE_BAD_DISPLAYS.
# FAKE_MODE=error: the screenshot fails for another reason.
mkdir -p "$work/bin"
cat >"$work/bin/xcrun" <<'EOF'
#!/bin/bash
if [ "$1" = simctl ] && [ "$2" = list ] && [ "$3" = devices ]; then
  cat "$FAKE_DEVICES"
  exit 0
fi
if [ "$1" = simctl ] && [ "$2" = io ] && [ "$4" = screenshot ]; then
  shift 4
  display=
  if [[ "${1:-}" == --display=* ]]; then display=${1#--display=}; shift; fi
  file=$1
  echo "Detected file type from extension: PNG" >&2
  case "${FAKE_MODE:-single}" in
    error)
      echo "An error was encountered processing the command (domain=com.apple.CoreSimulator.SimError, code=405):" >&2
      echo "Unable to lookup in current state: Shutdown" >&2
      exit 149 ;;
    duo)
      if [ -z "$display" ]; then
        echo "An error was encountered processing the command (domain=NSPOSIXErrorDomain, code=22):" >&2
        echo "Cannot choose between 2 displays. Specify one with --display:" >&2
        echo "    --display=3  LCD-1 (primary-1) 2007x2853" >&2
        echo "    --display=1  LCD (primary) 1398x2034" >&2
        echo "Invalid argument" >&2
        exit 22
      fi
      case " ${FAKE_BAD_DISPLAYS:-} " in
        *" $display "*) echo "Error: Device does not have a '$display' display port" >&2; exit 22 ;;
      esac
      echo "png-of-display-$display" >"$file"
      exit 0 ;;
    *)
      echo "png-of-single-display" >"$file"
      exit 0 ;;
  esac
fi
echo "fake xcrun: unexpected arguments: $*" >&2
exit 99
EOF
chmod +x "$work/bin/xcrun"
export PATH="$work/bin:$PATH"

SCREENSHOTS_LIB_ONLY=1 source "$here/screenshots.sh"

# display_choices: the display marked (primary) comes first, even when listed second.
choices=$(display_choices <<'EOF'
An error was encountered processing the command (domain=NSPOSIXErrorDomain, code=22):
Cannot choose between 2 displays. Specify one with --display:
    --display=3  LCD-1 (primary-1) 2007x2853
    --display=1  LCD (primary) 1398x2034
Invalid argument
EOF
)
check "display_choices prefers (primary)" "$(printf '1\n3')" "$choices"

# Without a (primary) label, largest first.
choices=$(display_choices <<'EOF'
    --display=LCD-1  LCD-1 1398x2034
    --display=LCD-2  LCD-2 2007x2853
EOF
)
check "display_choices falls back to largest first" "$(printf 'LCD-2\nLCD-1')" "$choices"

# Single-display simulator: plain screenshot, no --display.
FAKE_MODE=single screenshot SIM "$work/single.png" 2>"$work/single.err"
check "single-display screenshot succeeds" "png-of-single-display" "$(cat "$work/single.png")"

# iPhone Duo: plain screenshot fails with exit 22, then --display=1 (primary) is used.
set +e
FAKE_MODE=duo screenshot SIM "$work/duo.png" 2>"$work/duo.err"
rc=$?
set -e
check "multi-display screenshot succeeds" 0 "$rc"
check "multi-display screenshot uses the primary display" "png-of-display-1" "$(cat "$work/duo.png")"

# If the primary display can't be captured, the next listed display is used.
set +e
FAKE_MODE=duo FAKE_BAD_DISPLAYS=1 screenshot SIM "$work/duo2.png" 2>"$work/duo2.err"
rc=$?
set -e
check "multi-display screenshot falls back to the other display" 0 "$rc"
check "fallback screenshot content" "png-of-display-3" "$(cat "$work/duo2.png")"

# If no display can be captured, it fails and leaves no empty file.
set +e
FAKE_MODE=duo FAKE_BAD_DISPLAYS="1 3" screenshot SIM "$work/duo3.png" 2>"$work/duo3.err"
rc=$?
set -e
check "multi-display screenshot fails when no display works" 1 "$rc"
check "failed screenshot leaves no file" "missing" "$([ -e "$work/duo3.png" ] && echo present || echo missing)"

# Other simctl errors are still failures and are passed through.
set +e
FAKE_MODE=error screenshot SIM "$work/err.png" 2>"$work/err.err"
rc=$?
set -e
check "other simctl errors still fail" 1 "$rc"
check "other simctl errors are reported" "yes" "$(grep -q 'Shutdown' "$work/err.err" && echo yes || echo no)"

# Device choice: regular iPhone and iPad shots skip foldables; the foldable is found separately.
cat >"$work/devices.json" <<'EOF'
{"devices": {
  "com.apple.CoreSimulator.SimRuntime.iOS-27-2": [
    {"name": "iPhone 17", "udid": "PHONE-17", "isAvailable": true},
    {"name": "iPad Pro 13-inch (M5)", "udid": "PAD-PRO", "isAvailable": true},
    {"name": "iPhone Duo", "udid": "DUO", "isAvailable": true}
  ]
}}
EOF
export FAKE_DEVICES="$work/devices.json"
check "iPhone fallback skips the foldable" "PHONE-17" "$(device iPhone)"
check "iPad choice" "PAD-PRO" "$(device iPad)"
check "foldable lookup finds the iPhone Duo" "DUO" "$(foldable_device 'iPhone Duo')"

# Only a foldable iPhone is available: the regular iPhone choice is empty, not the Duo.
cat >"$work/devices.json" <<'EOF'
{"devices": {
  "com.apple.CoreSimulator.SimRuntime.iOS-27-2": [
    {"name": "iPhone Duo", "udid": "DUO", "isAvailable": true}
  ]
}}
EOF
check "iPhone choice is empty when only a foldable exists" "" "$(device iPhone)"
check "foldable lookup with only a foldable" "DUO" "$(foldable_device iPhone)"


# --- Simulator reboot/retry (shoot_ios) ---------------------------------------------
# These scenarios drive the whole shoot_ios flow through the fake xcrun, which logs every
# simctl call to $FAKE_LOG. A "dead" simulator fails simctl calls with the CoreSimulator
# NSMachErrorDomain -308 error (exit 204) until it is shut down and booted again.

cat >"$work/bin/xcrun" <<'EOF'
#!/bin/bash
log=${FAKE_LOG:-/dev/null}
state=${FAKE_STATE:-/dev/null}
echo "$*" >>"$log"
dead() { [ -f "$state.dead" ]; }
mach_died() {
  echo "An error was encountered processing the command (domain=NSMachErrorDomain, code=-308):" >&2
  echo "The operation couldn’t be completed. (Mach error -308 - (ipc/mig) server died)" >&2
  exit 204
}
if [ "$1" = simctl ] && [ "$2" = list ] && [ "$3" = devices ]; then
  cat "$FAKE_DEVICES"
  exit 0
fi
if [ -n "${FAKE_SCENARIO:-}" ] && [ "$1" = simctl ]; then
  case "$2" in
    boot) rm -f "$state.dead"; exit 0 ;;
    bootstatus|install|status_bar|ui|terminate) exit 0 ;;
    shutdown)
      # Shutting down clears a dead simulator, and can arm the next failure.
      rm -f "$state.dead"
      exit 0 ;;
    launch)
      if dead; then mach_died; fi
      n=$(cat "$state.launches" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" >"$state.launches"
      if [ "$FAKE_SCENARIO" = launch-dies-once ] && [ "$n" -eq 2 ]; then
        : >"$state.dead"; mach_died
      fi
      echo "media.shipyard.kip: 123"
      exit 0 ;;
    io)
      file=${@: -1}
      if dead; then mach_died; fi
      n=$(cat "$state.shots" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" >"$state.shots"
      case "$FAKE_SCENARIO" in
        capture-dies-once)
          if [ "$n" -eq 2 ]; then : >"$state.dead"; mach_died; fi ;;
        always-dies)
          : >"$state.dead"; mach_died ;;
        tiny-once)
          if [ "$n" -eq 2 ]; then printf '\211PNG' >"$file"; exit 0; fi ;;
        hang-once)
          if [ "$n" -eq 2 ]; then sleep 30; fi ;;
      esac
      printf '\211PNG\r\n\032\n' >"$file"
      head -c 2048 /dev/zero | tr '\0' 'x' >>"$file"
      exit 0 ;;
  esac
fi
if [ "$1" = simctl ] && [ "$2" = io ] && [ "$4" = screenshot ]; then
  shift 4
  display=
  if [[ "${1:-}" == --display=* ]]; then display=${1#--display=}; shift; fi
  file=$1
  echo "Detected file type from extension: PNG" >&2
  case "${FAKE_MODE:-single}" in
    error)
      echo "An error was encountered processing the command (domain=com.apple.CoreSimulator.SimError, code=405):" >&2
      echo "Unable to lookup in current state: Shutdown" >&2
      exit 149 ;;
    duo)
      if [ -z "$display" ]; then
        echo "Cannot choose between 2 displays. Specify one with --display:" >&2
        echo "    --display=3  LCD-1 (primary-1) 2007x2853" >&2
        echo "    --display=1  LCD (primary) 1398x2034" >&2
        exit 22
      fi
      case " ${FAKE_BAD_DISPLAYS:-} " in
        *" $display "*) echo "Error: Device does not have a '$display' display port" >&2; exit 22 ;;
      esac
      echo "png-of-display-$display" >"$file"
      exit 0 ;;
    *)
      echo "png-of-single-display" >"$file"
      exit 0 ;;
  esac
fi
echo "fake xcrun: unexpected arguments: $*" >&2
exit 99
EOF
chmod +x "$work/bin/xcrun"

# run_shoot <scenario> [extra env...]: runs shoot_ios in a fresh directory with two screens
# (so light and dark give 4 captures) and records status, log, and output.
run_shoot() {
  local scenario=$1 dir
  shift
  dir=$(mktemp -d "$work/shoot.XXXXXX")
  mkdir -p "$dir/build/DerivedData/Build/Products/Debug-iphonesimulator/Kip.app" "$dir/build/shots"
  export FAKE_LOG="$dir/simctl.log" FAKE_STATE="$dir/state" FAKE_SCENARIO="$scenario"
  : >"$FAKE_LOG"
  rm -f "$FAKE_STATE".*
  set +e
  (cd "$dir" && env SCREENSHOTS_SETTLE_SECONDS=0 "$@" bash -c 'SCREENSHOTS_LIB_ONLY=1 source "$1"; shoot_ios iphone SIM list profile' _ "$here/screenshots.sh") >"$dir/out" 2>"$dir/err"
  shoot_rc=$?
  set -e
  shoot_dir=$dir
}
count_log() { grep -c -- "$1" "$shoot_dir/simctl.log" || true; }
shots_written() { find "$shoot_dir/build/shots" -name '*.png' -size +1023c 2>/dev/null | wc -l | tr -d ' '; }
reboots() { count_log "simctl bootstatus SIM -b"; }

# Happy path: 4 captures, boot once at the start, no reboot.
run_shoot ok
check "happy path succeeds" 0 "$shoot_rc"
check "happy path writes all 4 screenshots" 4 "$(shots_written)"
check "happy path boots the simulator once" 1 "$(reboots)"
check "happy path never shuts down before the end" 1 "$(count_log 'simctl shutdown SIM')"
check "happy path logs no retry" "no" "$(grep -q 'retrying' "$shoot_dir/err" && echo yes || echo no)"

# Transient NSMachErrorDomain -308 / exit 204 on the second capture: reboot and retry, then succeed.
run_shoot capture-dies-once
check "transient -308 on capture succeeds after retry" 0 "$shoot_rc"
check "transient -308 still writes all 4 screenshots" 4 "$(shots_written)"
check "transient -308 reboots once (initial boot + one reboot)" 2 "$(reboots)"
check "transient -308 shuts the simulator down before rebooting" 2 "$(count_log 'simctl shutdown SIM')"
check "transient -308 reinstalls the app after reboot" 2 "$(count_log 'simctl install SIM')"
check "transient -308 restores the status bar after reboot" 2 "$(count_log 'simctl status_bar SIM override')"
check "transient -308 restores the appearance after reboot" "yes" "$([ "$(count_log 'simctl ui SIM appearance light')" -ge 2 ] && echo yes || echo no)"
check "transient -308 error is shown in the log" "yes" "$(grep -q 'server died' "$shoot_dir/err" && echo yes || echo no)"
check "transient -308 retry is logged" "yes" "$(grep -q 'rebooting the simulator and retrying' "$shoot_dir/err" && echo yes || echo no)"
order=$(grep -n -E 'simctl (shutdown|boot|bootstatus) SIM' "$shoot_dir/simctl.log" | sed -n '3,5p' | awk '{print $2, $3}' | tr '\n' ';')
check "reboot order is shutdown, boot, bootstatus" "shutdown SIM;boot SIM;bootstatus SIM;" "$order"

# The simulator dies on a launch instead of a capture.
run_shoot launch-dies-once
check "transient -308 on launch succeeds after retry" 0 "$shoot_rc"
check "transient -308 on launch writes all 4 screenshots" 4 "$(shots_written)"
check "transient -308 on launch reboots once" 2 "$(reboots)"

# A capture that exits 0 but writes a tiny PNG is retried too.
run_shoot tiny-once
check "tiny PNG succeeds after retry" 0 "$shoot_rc"
check "tiny PNG is replaced by a full screenshot" 4 "$(shots_written)"
check "tiny PNG reboots once" 2 "$(reboots)"

# A capture that hangs is stopped and retried.
run_shoot hang-once SCREENSHOTS_SIM_TIMEOUT=2
check "hung capture succeeds after retry" 0 "$shoot_rc"
check "hung capture writes all 4 screenshots" 4 "$(shots_written)"
check "hung capture is logged as stopped" "yes" "$(grep -q 'still running after 2s' "$shoot_dir/err" && echo yes || echo no)"

# Retries exhausted: fails loudly, non-zero, bounded.
run_shoot always-dies
check "exhausted retries exit non-zero" "nonzero" "$([ "$shoot_rc" -ne 0 ] && echo nonzero || echo zero)"
check "exhausted retries stop after 3 attempts (initial boot + 2 reboots)" 3 "$(reboots)"
check "exhausted retries say giving up" "yes" "$(grep -q 'giving up' "$shoot_dir/err" && echo yes || echo no)"
check "exhausted retries leave no bad screenshot" 0 "$(shots_written)"

# A custom attempt limit is honored.
run_shoot always-dies SCREENSHOTS_SIM_ATTEMPTS=2
check "SCREENSHOTS_SIM_ATTEMPTS=2 exits non-zero" "nonzero" "$([ "$shoot_rc" -ne 0 ] && echo nonzero || echo zero)"
check "SCREENSHOTS_SIM_ATTEMPTS=2 allows one reboot" 2 "$(reboots)"

if [ "$fails" -ne 0 ]; then
  echo "$fails check(s) failed"
  exit 1
fi
echo "all screenshot helper checks passed"
