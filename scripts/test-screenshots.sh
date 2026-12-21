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

if [ "$fails" -ne 0 ]; then
  echo "$fails check(s) failed"
  exit 1
fi
echo "all screenshot helper checks passed"
