#!/bin/bash
# Runs the latest merged Kip on this Mac: main of kip, planloop, exeat and musterbook, built
# here and started together. After the first run, `kip-latest` does the same from anywhere.
#
#   scripts/run-latest.sh            update, build, install over /Applications/Kip.app, open it
#   scripts/run-latest.sh --status   only print what's installed and running
#
# What it does, in order:
#   1. Fetches main of each repository into its own checkouts under ~/.kip-latest (or
#      $KIP_LATEST_DIR). Your other checkouts are never touched.
#   2. Builds release planloopd, exeat and musterbook, and the sandbox tools image
#      (exeat-tools:local) with Apple's container tool, when that's installed.
#   3. Builds Kip for Mac (Release) with those three bundled in Contents/Helpers, signed with
#      the same team as the Kip already in /Applications, so Kip keeps its Keychain items.
#   4. Quits Kip (which stops the helpers it runs), installs the new Kip over the top of
#      /Applications/Kip.app and opens it, so it starts the new helpers.
#   5. Installs the same build on each paired iPhone and iPad that's reachable over Wi-Fi,
#      over the top (never uninstalling). --mac-only skips this.
#   6. Prints which commit of each part is running.
#
# Options:
#   --mac-only        don't install on iPhone or iPad
#   --no-open         install but don't quit or reopen Kip
#   --no-tools-image  don't rebuild the sandbox tools image
#   --status          print what's installed and running, change nothing
#
# Environment:
#   KIP_LATEST_DIR    where the checkouts and caches live (default ~/.kip-latest)
#   KIP_TEAM          the Apple team to sign with, when the installed Kip doesn't show one
#   KIP_DEVICE        install only on this iPhone or iPad (its name or UDID)
#   KIP_NOTIFICATIONS 1 builds Kip with notifications for a closed iPhone, 0 without; remembered.
#                     production does it on the side of iCloud that TestFlight copies use.
#                     Needs the iCloud container in Config/Notices.xcconfig (see the README)
#
# It never signs in to anything, never reads or changes Kip's sign-ins or keys, and never
# installs developer tools: when one is missing it says what to install and stops.

# Everything is in main(), so the whole file is read before it runs: the update step below can
# replace this file on disk while it's running.
main() {
  set -euo pipefail

  local mac_only=0 no_open=0 no_tools_image=0 status_only=0
  local arg
  for arg in "$@"; do
    case "$arg" in
      --mac-only) mac_only=1 ;;
      --no-open) no_open=1 ;;
      --no-tools-image) no_tools_image=1 ;;
      --status) status_only=1 ;;
      -h|--help) sed -n '2,35p' "$0" | sed 's/^# \{0,1\}//'; return 0 ;;
      *) die "Unknown option $arg (try --help)" ;;
    esac
  done

  [ "$(uname -s)" = Darwin ] || die "This runs on a Mac."

  ROOT="${KIP_LATEST_DIR:-$HOME/.kip-latest}"
  APP_DEST="/Applications/Kip.app"
  BUNDLE_ID="com.toddw.Kip"
  PHONE_BUNDLE_ID="media.shipyard.kip"
  APP_SUPPORT="$HOME/Library/Application Support"
  RUN_DIR="$APP_SUPPORT/Kip/run"
  OLD_APP="/Applications/.Kip.app.old"
  # Kip opened from Finder or `open` gets launchd's environment, not this shell's, so it uses
  # its defaults: check those, whatever PLANLOOP_SOCKET or the like say here.
  PLANLOOP_SOCK="$APP_SUPPORT/Planloop/planloop.sock"
  EXEAT_STATE="$HOME/.exeat"
  LISTEN="127.0.0.1:7878"
  QUIT_KIP=0

  if [ "$status_only" = 1 ]; then
    print_status
    return 0
  fi
  # Only runs that install anything need to put Kip back if they stop partway.
  trap on_exit EXIT

  check_tools
  mkdir -p "$ROOT"

  # Step 1: the newest main of each repository. Kip comes first, and when this file isn't the
  # copy in that checkout, the copy there takes over, so a run always uses main's script.
  step "Fetching main"
  local before=""
  [ -d "$ROOT/kip/.git" ] && before=$(commit_of kip)
  update_checkout kip
  local managed="$ROOT/kip/scripts/run-latest.sh"
  if [ "${KIP_LATEST_HANDOFF:-}" != 1 ]; then
    if [ "$(resolve "$0")" != "$(resolve "$managed")" ] || [ "$before" != "$(commit_of kip)" ]; then
      if [ -x "$managed" ]; then
        KIP_LATEST_HANDOFF=1 exec "$managed" "$@"
      fi
      note "main doesn't have this script yet, so this copy runs as it is."
    fi
  fi
  update_checkout planloop
  update_checkout exeat
  update_checkout musterbook
  install_command

  # Step 2: the helpers and the tools image.
  step "Building the helpers"
  local helpers="$ROOT/helpers"
  mkdir -p "$helpers"
  cargo_build planloop planloopd --release --locked -p planloopd
  cargo_build exeat exeat --release --locked -p exeat-cli
  cargo_build musterbook musterbook --release --locked
  {
    echo "kip $(commit_of kip)"
    echo "planloop $(commit_of planloop)"
    echo "exeat $(commit_of exeat)"
    echo "musterbook $(commit_of musterbook)"
    echo "built $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  } > "$helpers/versions.txt"
  stage_workspace_image
  if [ "$no_tools_image" = 0 ]; then
    build_tools_image
  fi

  # Step 3: Kip itself.
  step "Building Kip for Mac"
  local kip="$ROOT/kip"
  "$kip/scripts/build-libtailscale.sh"
  write_signing_config
  (cd "$kip" && xcodegen generate --quiet)
  local derived="$ROOT/DerivedData"
  # With iCloud in it, the Mac app needs a provisioning profile that names this Mac.
  local register_mac=()
  [ "${WITH_NOTICES:-0}" = 1 ] && register_mac=(-allowProvisioningDeviceRegistration)
  KIP_BUNDLE_DAEMONS_DIR="$helpers" run_quiet "$ROOT/logs/xcodebuild-mac.log" \
    xcodebuild -project "$kip/Kip.xcodeproj" -scheme Kip -configuration Release \
      -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$derived" \
      -allowProvisioningUpdates ${register_mac[@]+"${register_mac[@]}"} ONLY_ACTIVE_ARCH=YES build
  local built="$derived/Build/Products/Release/Kip.app"
  local helper
  for helper in exeat musterbook planloopd; do
    [ -x "$built/Contents/Helpers/$helper" ] \
      || die "The build is missing $helper in Contents/Helpers. See $ROOT/logs/xcodebuild-mac.log."
  done

  # Step 4: install over the top and restart.
  if [ "$no_open" = 0 ]; then
    step "Restarting Kip"
    quit_kip
    stop_leftover_helpers
  elif kip_running; then
    die "Kip is open, so it wasn't replaced. Quit Kip and run this again, or leave out --no-open."
  fi
  install_app "$built"
  if [ "$no_open" = 0 ]; then
    open "$APP_DEST"
    QUIT_KIP=0
    wait_for_agent
  fi

  # Step 5: iPhone and iPad.
  if [ "$mac_only" = 0 ]; then
    install_on_devices
  fi

  # Step 6.
  print_status
}

# MARK: - Output

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
note() { printf '    %s\n' "$*"; }
warn() { printf '\033[33mwarning:\033[0m %s\n' "$*" >&2; }
die() { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# Runs a command with its output in a log, and shows the end of the log if it fails.
run_quiet() {
  local log="$1"; shift
  mkdir -p "$(dirname "$log")"
  if ! "$@" > "$log" 2>&1; then
    tail -n 40 "$log" >&2
    die "That step failed. The whole log is $log"
  fi
}

# If the run stops partway, puts back the Kip that was installed and reopens it when this run
# had quit it, so a failure never leaves Kip missing or closed.
on_exit() {
  local status=$?
  if [ ! -d "$APP_DEST" ] && [ -d "$OLD_APP" ]; then
    mv "$OLD_APP" "$APP_DEST" && warn "Put the Kip that was installed before back in /Applications."
  fi
  if [ "$status" != 0 ] && [ "$QUIT_KIP" = 1 ] && [ -d "$APP_DEST" ] && ! kip_running; then
    open "$APP_DEST" && warn "Reopened Kip."
  fi
}

resolve() {
  local dir
  dir=$(cd "$(dirname "$1")" 2>/dev/null && pwd -P) || { echo "$1"; return; }
  echo "$dir/$(basename "$1")"
}

# MARK: - Checks

check_tools() {
  local missing=()
  command -v git >/dev/null || missing+=("git (xcode-select --install)")
  command -v xcodebuild >/dev/null || missing+=("Xcode 26 or later")
  command -v xcodegen >/dev/null || missing+=("XcodeGen (brew install xcodegen)")
  command -v cargo >/dev/null || missing+=("Rust (brew install rustup && rustup-init)")
  command -v go >/dev/null || missing+=("Go (brew install go)")
  if [ "${#missing[@]}" -gt 0 ]; then
    printf 'These are needed first:\n' >&2
    printf '  - %s\n' "${missing[@]}" >&2
    exit 1
  fi
}

# MARK: - Checkouts

update_checkout() {
  local name="$1" dir="$ROOT/$1"
  if [ ! -d "$dir/.git" ]; then
    git clone --quiet "https://github.com/shipyard-media/$name.git" "$dir" \
      || die "Couldn't clone $name. Check that git can reach github.com/shipyard-media/$name."
  fi
  # Xcode rewrites KipKit/Package.resolved during a build; that's this script's own doing.
  if [ "$name" = kip ] && [ "$(git -C "$dir" status --porcelain --untracked-files=no | sed 's/^...//')" = "KipKit/Package.resolved" ]; then
    git -C "$dir" checkout --quiet -- KipKit/Package.resolved
  fi
  if [ -n "$(git -C "$dir" status --porcelain --untracked-files=no)" ]; then
    die "$dir has changes that aren't committed. This folder is only for kip-latest; move the changes elsewhere first."
  fi
  git -C "$dir" fetch --quiet origin main || die "Couldn't fetch $name."
  git -C "$dir" checkout --quiet --detach FETCH_HEAD
  note "$name $(commit_of "$name")  $(git -C "$dir" log -1 --format='%s' | cut -c1-70)"
}

commit_of() { git -C "$ROOT/$1" rev-parse --short HEAD; }

# Puts `kip-latest` in ~/.local/bin, pointing at this checkout's copy of this script.
install_command() {
  local bin="$HOME/.local/bin" shim
  shim="$bin/kip-latest"
  mkdir -p "$bin"
  local want="#!/bin/sh
# Made by Kip's scripts/run-latest.sh: runs the latest merged Kip on this Mac.
exec \"$ROOT/kip/scripts/run-latest.sh\" \"\$@\""
  if [ ! -f "$shim" ] || [ "$(cat "$shim")" != "$want" ]; then
    printf '%s\n' "$want" > "$shim"
    chmod 755 "$shim"
    case ":$PATH:" in
      *":$bin:"*) note "Next time, just run: kip-latest" ;;
      *) note "Next time, run: ~/.local/bin/kip-latest (or add ~/.local/bin to your PATH)" ;;
    esac
  fi
}

# MARK: - Builds

cargo_build() {
  local repo="$1" bin="$2"; shift 2
  note "$bin"
  (cd "$ROOT/$repo" && run_quiet "$ROOT/logs/cargo-$repo.log" cargo build "$@")
  install -m 755 "$ROOT/$repo/target/release/$bin" "$ROOT/helpers/$bin"
}

# What the tools image is built from, and nothing else: its Dockerfile and every file that
# copies in. Kip carries the same files (scripts/bundle-daemons.sh), so its Doctor can build
# the image too.
stage_workspace_image() {
  local stage="$ROOT/helpers/WorkspaceImage" file
  rm -rf "$ROOT/helpers/WorkspaceImage"
  for file in images/Dockerfile.tools \
    $(sed -n 's/^COPY \([^- ][^ ]*\) .*/\1/p' "$ROOT/exeat/images/Dockerfile.tools"); do
    mkdir -p "$stage/$(dirname "$file")"
    cp "$ROOT/exeat/$file" "$stage/$file"
  done
}

# Apple's container tool: where its installer and Homebrew put it, or on the PATH.
container_bin() {
  local bin
  for bin in /usr/local/bin/container /opt/homebrew/bin/container; do
    if [ -x "$bin" ]; then echo "$bin"; return 0; fi
  done
  command -v container
}

# `system status` can say no from tmux while the service runs, so `list` has the last word.
container_ready() {
  local bin
  bin=$(container_bin) || return 1
  "$bin" system status >/dev/null 2>&1 || "$bin" list --all --quiet >/dev/null 2>&1
}

build_tools_image() {
  step "Building the sandbox tools image"
  local bin
  if ! bin=$(container_bin); then
    warn "Apple's container tool isn't installed, so the sandbox has no tools image yet. Kip helps you install it when it opens."
    return 0
  fi
  if ! container_ready; then
    note "Starting Apple's container tool"
    "$bin" system start --enable-kernel-install >/dev/null 2>&1 || true
  fi
  if ! container_ready; then
    warn "Apple's container tool didn't start, so the tools image wasn't rebuilt. The sandbox keeps the one it has. Kip > Settings > Open Doctor can start it."
    return 0
  fi
  # The builder is a small virtual machine of its own. If this run started it, it stops again
  # after: the sandbox's firewall names the network interface the sandbox gets when it's the
  # first one up.
  local builder_was_up=0
  "$bin" list --quiet 2>/dev/null | grep -qx buildkit && builder_was_up=1
  local stage="$ROOT/helpers/WorkspaceImage"
  run_quiet "$ROOT/logs/tools-image.log" \
    "$bin" build -f "$stage/images/Dockerfile.tools" -t exeat-tools:local \
      --label "dev.exeat.commit=$(commit_of exeat)" "$stage"
  if [ "$builder_was_up" = 0 ]; then "$bin" builder stop >/dev/null 2>&1 || true; fi
  note "exeat-tools:local from exeat $(commit_of exeat)"
}

# The commit in the image's label, wherever `image inspect` puts labels in its JSON.
tools_image_commit() {
  local json commit
  if ! json=$("$(container_bin)" image inspect exeat-tools:local 2>/dev/null); then
    echo "not built"
    return 0
  fi
  commit=$(printf '%s' "$json" | sed -n 's/.*"dev\.exeat\.commit" *: *"\([^"]*\)".*/\1/p' | head -n 1 || true)
  echo "${commit:-built outside kip-latest}"
}

# Signs like the Kip already installed: Kip's Keychain items (its device tokens) can only be
# read by an app signed by the same team.
write_signing_config() {
  local config="$ROOT/kip/Config/Signing.local.xcconfig" team="${KIP_TEAM:-}"
  if [ -z "$team" ] && [ -d "$APP_DEST" ]; then
    team=$( { codesign -dv "$APP_DEST" 2>&1 || true; } | sed -n 's/^TeamIdentifier=//p')
    [ "$team" = "not set" ] && team=""
  fi
  if [ -z "$team" ] && [ -f "$config" ]; then
    team=$(sed -n 's/^DEVELOPMENT_TEAM *= *//p' "$config")
  fi
  if [ -z "$team" ]; then
    rm -f "$config"
    warn "No Apple team found (the installed Kip isn't signed with one, and KIP_TEAM isn't set), so Kip is signed ad hoc and won't install on iPhone or iPad."
    SIGNED_WITH_TEAM=0
    return 0
  fi
  cat > "$config" <<EOF
// Written by scripts/run-latest.sh: the team that signed the installed Kip.
CODE_SIGN_STYLE = Automatic
CODE_SIGN_IDENTITY = Apple Development
DEVELOPMENT_TEAM = $team
ENABLE_HARDENED_RUNTIME = YES
EOF
  SIGNED_WITH_TEAM=1
  note "Signing with team $team"
  case "${KIP_NOTIFICATIONS:-}" in
    1) : > "$ROOT/notifications-on" ;;
    production) echo production > "$ROOT/notifications-on" ;;
    0) rm -f "$ROOT/notifications-on" ;;
  esac
  WITH_NOTICES=0
  if [ -f "$ROOT/notifications-on" ]; then
    echo '#include "Notices.xcconfig"' >> "$config"
    if grep -qx production "$ROOT/notifications-on"; then
      echo 'KIP_ICLOUD_ENVIRONMENT = Production' >> "$config"
    fi
    WITH_NOTICES=1
    note "With notifications for a closed iPhone or iPad (KIP_NOTIFICATIONS=0 turns them off)"
  fi
}

install_app() {
  local built="$1"
  step "Installing Kip in /Applications"
  local staged="/Applications/.Kip.app.new"
  # A run that stopped between the two moves left the old Kip aside: put it back first.
  if [ ! -d "$APP_DEST" ] && [ -d "$OLD_APP" ]; then
    mv "$OLD_APP" "$APP_DEST"
  fi
  rm -rf "$staged" "$OLD_APP"
  ditto "$built" "$staged"
  if [ -d "$APP_DEST" ]; then
    mv "$APP_DEST" "$OLD_APP"
  fi
  mv "$staged" "$APP_DEST"
  rm -rf "$OLD_APP"
  note "$APP_DEST is build $(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP_DEST/Contents/Info.plist"), kip $(commit_of kip)"
}

# MARK: - Restarting

# Only the Kip in /Applications: a copy run from Xcode or the Simulator is left alone.
kip_pids() { pgrep -f '^/Applications/Kip\.app/Contents/MacOS/Kip( |$)' 2>/dev/null || true; }
kip_running() { [ -n "$(kip_pids)" ]; }

quit_kip() {
  local pids
  pids=$(kip_pids)
  [ -n "$pids" ] || return 0
  note "Quitting Kip"
  QUIT_KIP=1
  # Quitting normally lets Kip stop the helpers it started. The quit request goes by bundle
  # id, so it's only sent when no other copy of Kip is open; otherwise this copy gets SIGTERM,
  # and stop_leftover_helpers stops what it leaves behind.
  local all
  all=$(pgrep -x Kip 2>/dev/null || true)
  if [ "$all" = "$pids" ]; then
    osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || stop_kip_pids TERM
  else
    stop_kip_pids TERM
  fi
  for _ in $(seq 1 30); do
    kip_running || return 0
    sleep 1
  done
  warn "Kip didn't quit in 30 seconds, so it was stopped."
  stop_kip_pids KILL
  sleep 1
}

stop_kip_pids() {
  local pid
  for pid in $(kip_pids); do kill "-$1" "$pid" 2>/dev/null || true; done
}

# The helpers this Mac is running as servers (not one-off commands such as `exeat mcp`), one
# "pid<TAB>command" per line.
helper_processes() {
  ps -axo pid=,command= | awk '
    {
      pid=$1; $1=""; cmd=substr($0, 2)
      n=split($2, parts, "/"); exe=parts[n]
      if ((exe == "planloopd" && $3 == "") || (exe == "exeat" && $3 == "daemon") \
          || (exe == "musterbook" && cmd ~ / watch( |$)/)) print pid "\t" cmd
    }'
}

# Would Kip find this helper running and use it instead of starting its own? Then it has to
# stop, or Kip keeps running the old one. Helpers with their own address and folders (a test
# copy on another port, say) are left alone.
adopted_by_kip() {
  local pid="$1" cmd="$2" exe
  exe=$(printf '%s' "$cmd" | awk '{ n=split($1, p, "/"); print p[n] }')
  case "$exe" in
    planloopd)
      lsof -nP -a -p "$pid" -iTCP:"${LISTEN##*:}" -sTCP:LISTEN >/dev/null 2>&1 && return 0
      lsof -nP -a -p "$pid" -U 2>/dev/null | grep -F "$PLANLOOP_SOCK" >/dev/null && return 0
      return 1 ;;
    exeat)
      case "$cmd" in *" daemon"*) ;; *) return 1 ;; esac
      lsof -nP -a -p "$pid" -iTCP:17331 -sTCP:LISTEN >/dev/null 2>&1 && return 0
      lsof -nP -a -p "$pid" -U 2>/dev/null | grep -F "$EXEAT_STATE/exeat.sock" >/dev/null && return 0
      return 1 ;;
    musterbook)
      # Kip counts any `musterbook watch` as its own.
      case "$cmd" in *" watch"*) return 0 ;; esac
      return 1 ;;
  esac
  return 1
}

command_of() { ps -o command= -p "$1" 2>/dev/null || true; }

stop_pids() {
  local pid cmds=()
  for pid in "$@"; do
    cmds+=("$(command_of "$pid")")
    kill -TERM "$pid" 2>/dev/null || true
  done
  local alive
  for _ in $(seq 1 10); do
    alive=0
    for pid in "$@"; do kill -0 "$pid" 2>/dev/null && alive=1; done
    [ "$alive" = 0 ] && return 0
    sleep 1
  done
  # Only the same processes: a PID that ended and was reused by something else is left alone.
  local i=0
  for pid in "$@"; do
    if [ -n "${cmds[$i]}" ] && [ "$(command_of "$pid")" = "${cmds[$i]}" ]; then
      kill -KILL "$pid" 2>/dev/null || true
    fi
    i=$((i + 1))
  done
}

stop_leftover_helpers() {
  local mine=() others=() lines=() line pid cmd
  while IFS= read -r line; do lines+=("$line"); done < <(helper_processes)
  for line in ${lines[@]+"${lines[@]}"}; do
    pid="${line%%$'\t'*}"; cmd="${line#*$'\t'}"
    if [[ "$cmd" == "$APP_DEST/Contents/Helpers/"* ]] || [[ "$cmd" == "/Applications/.Kip.app."* ]]; then
      mine+=("$pid")
    elif adopted_by_kip "$pid" "$cmd"; then
      others+=("$line")
    fi
  done
  if [ "${#mine[@]}" -gt 0 ]; then
    note "Stopping helpers the old Kip left running"
    stop_pids "${mine[@]}"
  fi
  [ "${#others[@]}" -gt 0 ] || return 0

  printf '\nThese were started outside Kip, and Kip would use them instead of starting the new ones:\n'
  local launchd=0 ppid
  for line in "${others[@]}"; do
    pid="${line%%$'\t'*}"
    ppid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')
    if [ "$ppid" = 1 ]; then
      launchd=1
      printf "  %s  %s  (kept running by launchd)\n" "$pid" "${line#*$'\t'}"
    else
      printf "  %s  %s\n" "$pid" "${line#*$'\t'}"
    fi
  done
  if [ "$launchd" = 1 ]; then
    note "A helper kept running by launchd starts again from its old binary if it's stopped. To move it to the new one, stop its launchd job (launchctl bootout gui/$(id -u)/<label>) and start it again from the new build."
  fi
  local answer=""
  if [ -t 0 ]; then
    read -r -p "Stop them so Kip runs the new helpers? [y/N] " answer || answer=""
  fi
  case "$answer" in
    y|Y|yes|YES)
      local pids=()
      for line in "${others[@]}"; do
        pid="${line%%$'\t'*}"
        # Stopping a launchd job only makes launchd start it again from the old binary.
        if [ "$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ')" = 1 ]; then
          warn "$pid is kept running by launchd, so it was left alone."
        else
          pids+=("$pid")
        fi
      done
      if [ "${#pids[@]}" -gt 0 ]; then stop_pids "${pids[@]}"; fi ;;
    *) warn "Left them running, so Kip will connect to them, not to the new helpers." ;;
  esac
}

wait_for_agent() {
  note "Waiting for Kip to start its helpers"

  local up=0
  for _ in $(seq 1 60); do
    if curl -sf -o /dev/null --max-time 2 --unix-socket "$PLANLOOP_SOCK" http://localhost/v1/health; then
      up=1
      break
    fi
    sleep 1
  done
  if [ "$up" = 0 ]; then
    warn "The agent didn't answer within a minute. Kip > Settings shows what's wrong; the helpers' logs are in $RUN_DIR."
    return 0
  fi
  # All three should be running from the new Kip, not just the agent.
  local helper running
  running=$(helper_processes | cut -f2-)
  for helper in exeat musterbook planloopd; do
    printf '%s\n' "$running" | grep -F "$APP_DEST/Contents/Helpers/$helper" >/dev/null \
      || warn "$helper isn't running from the new Kip. Kip > Settings > Background Services shows why; its log is $RUN_DIR/$helper.log."
  done
}

# MARK: - iPhone and iPad

install_on_devices() {
  step "iPhone and iPad"
  if [ "${SIGNED_WITH_TEAM:-0}" != 1 ]; then
    note "Skipped: there's no Apple team to sign with."
    return 0
  fi
  local list="$ROOT/logs/devices.json"
  mkdir -p "$ROOT/logs"
  if ! xcrun devicectl list devices --quiet --json-output "$list" >/dev/null 2>&1; then
    note "Skipped: couldn't list devices."
    return 0
  fi
  # Real (not simulated) paired iPhones and iPads that aren't marked unavailable:
  # "udid<TAB>name" per line.
  local devices
  devices=$(/usr/bin/python3 - "$list" "${KIP_DEVICE:-}" <<'PY'
import json, sys
wanted = sys.argv[2]
for d in json.load(open(sys.argv[1])).get("result", {}).get("devices", []):
    hw, props, conn = d.get("hardwareProperties", {}), d.get("deviceProperties", {}), d.get("connectionProperties", {})
    if hw.get("platform") != "iOS" or conn.get("pairingState") != "paired":
        continue
    # Booted simulators are listed as paired iOS devices too; only real ones get Kip.
    if hw.get("reality") != "physical":
        continue
    if conn.get("tunnelState") == "unavailable":
        continue
    udid, name = hw.get("udid", ""), props.get("name", "")
    if wanted and wanted not in (udid, name):
        continue
    print(f"{udid}\t{name}")
PY
  ) || devices=""
  if [ -z "$devices" ]; then
    note "No paired iPhone or iPad is reachable right now."
    return 0
  fi

  note "Building Kip for iPhone and iPad"
  local derived="$ROOT/DerivedData"
  # A failed iPhone build doesn't undo the Mac install, so it only warns.
  if ! xcodebuild -project "$ROOT/kip/Kip.xcodeproj" -scheme Kip -configuration Release \
      -destination 'generic/platform=iOS' -derivedDataPath "$derived" \
      -allowProvisioningUpdates build > "$ROOT/logs/xcodebuild-ios.log" 2>&1; then
    tail -n 20 "$ROOT/logs/xcodebuild-ios.log" >&2
    warn "The iPhone and iPad build failed, so nothing was installed there. The whole log is $ROOT/logs/xcodebuild-ios.log"
    return 0
  fi
  local app="$derived/Build/Products/Release-iphoneos/Kip.app"

  local udid name
  while IFS=$'\t' read -r udid name; do
    [ -n "$udid" ] || continue
    # Installing over the top keeps Kip's data on the device; it's never uninstalled.
    if xcrun devicectl --timeout 120 device install app --device "$udid" "$app" > "$ROOT/logs/install-$udid.log" 2>&1; then
      xcrun devicectl --timeout 30 device process launch --device "$udid" "$PHONE_BUNDLE_ID" >/dev/null 2>&1 || true
      note "Installed on $name"
    else
      note "Couldn't reach $name (is it on the same Wi-Fi and unlocked?). Details: $ROOT/logs/install-$udid.log"
    fi
  done <<< "$devices"
}

# MARK: - Status

print_status() {
  step "What's running"
  if [ ! -d "$APP_DEST" ]; then
    note "Kip isn't installed in /Applications."
    return 0
  fi
  local plist="$APP_DEST/Contents/Info.plist"
  local build commit date
  build=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist" 2>/dev/null || echo "?")
  commit=$(/usr/libexec/PlistBuddy -c 'Print :KipCommit' "$plist" 2>/dev/null || echo "?")
  date=$(/usr/libexec/PlistBuddy -c 'Print :KipBuildDate' "$plist" 2>/dev/null || echo "?")
  note "Kip.app      build $build, kip $commit, built $date"
  local versions="$APP_DEST/Contents/Resources/HelperVersions.txt"
  if [ -f "$versions" ]; then
    local repo hash
    while read -r repo hash; do
      case "$repo" in planloop|exeat|musterbook) note "$(printf '%-12s %s' "$repo" "$hash")" ;; esac
    done < "$versions"
  fi

  if kip_running; then note "Kip is open."; else note "Kip isn't open."; fi
  local line pid cmd source
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    pid="${line%%$'\t'*}"; cmd="${line#*$'\t'}"
    if [[ "$cmd" == "$APP_DEST/Contents/Helpers/"* ]]; then
      source="from this Kip"
    else
      source="started outside Kip"
    fi
    note "$(printf '%-12s pid %-6s %s' "$(printf '%s' "$cmd" | awk '{ n=split($1, p, "/"); print p[n] }')" "$pid" "$source")"
  done < <(helper_processes)
  if container_ready; then
    note "tools image  $(tools_image_commit)"
  fi
}

main "$@"
