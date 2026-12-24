#!/bin/bash
# Makes the iPhone and iPad build that Apple takes for TestFlight, in three steps you run one at
# a time, so nothing leaves this Mac before you say so:
#
#   scripts/testflight.sh archive    build the archive and check it here; Xcode may ask Apple for a
#                                    signing profile, but no build is sent
#   scripts/testflight.sh validate   have Apple check that archive; it doesn't become a build
#   scripts/testflight.sh upload     send that archive to App Store Connect
#
# Needs: Xcode 26 or later, signed in to the Apple Developer Program team that
# Config/Signing.local.xcconfig names; XcodeGen and Go; and, for the last two steps, an app
# for media.shipyard.kip in App Store Connect. It never signs in to anything, and it doesn't
# answer Apple's encryption question: that's done in App Store Connect.
set -euo pipefail

app_id=media.shipyard.kip
root=$(cd "$(dirname "$0")/.." && pwd)
out="$root/build/testflight"
archive="$out/Kip.xcarchive"
app="$archive/Products/Applications/Kip.app"

die() { printf 'error: %s\n' "$*" >&2; exit 1; }
value() { plutil -extract "$1" raw -o - "$2" 2>/dev/null || true; }

team() {
  sed -n 's/^DEVELOPMENT_TEAM *= *\([A-Z0-9]*\).*/\1/p' "$root/Config/Signing.local.xcconfig" 2>/dev/null | tail -n 1
}

check_checkout() {
  [ -n "$(team)" ] || die "Put your team in Config/Signing.local.xcconfig first (see Signing.local.xcconfig.example)."
  local xcode
  xcode=$(xcodebuild -version | sed -n 's/^Xcode \([0-9]*\).*/\1/p')
  [ "${xcode:-0}" -ge 26 ] || die "Apple takes only builds made with Xcode 26 or later. This Mac has ${xcode:-none}."
  # The build number is the commit count, which a shallow clone doesn't know.
  [ "$(git -C "$root" rev-parse --is-shallow-repository)" = false ] || die "This is a shallow clone. Run: git fetch --unshallow"
  # Xcode rewrites KipKit/Package.resolved while it builds, so that one doesn't count.
  [ -z "$(git -C "$root" status --porcelain --untracked-files=no -- . ':(exclude)KipKit/Package.resolved')" ] \
    || die "Commit your changes first, so the build can be traced to a commit."
}

# What Apple would refuse, or what would go out by mistake, caught before anything is sent.
check_archive() {
  [ -d "$app" ] || die "There's no archive yet. Run: scripts/testflight.sh archive"
  local info="$app/Info.plist" found sdk
  # Without this, Xcode has made a generic archive (something besides the app is in it), and
  # that can't be uploaded.
  [ -n "$(value ApplicationProperties.CFBundleIdentifier "$archive/Info.plist")" ] \
    || die "Xcode didn't make an app archive. Look for extra files in $archive/Products."
  found=$(value CFBundleIdentifier "$info")
  [ "$found" = "$app_id" ] || die "The app ID is ${found:-missing}, not $app_id. It can't change after the first upload."
  sdk=$(value DTPlatformVersion "$info")
  [ "${sdk%%.*}" -ge 26 ] 2>/dev/null || die "Built with the iOS ${sdk:-unknown} SDK. Apple takes 26 or later."
  [ -f "$app/PrivacyInfo.xcprivacy" ] || die "The privacy manifest isn't in the app."
  [ -n "$(value CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconName "$info")" ] || die "The app has no icon."
  [ ! -e "$app/Helpers" ] && [ ! -e "$app/Contents" ] || die "The Mac's helpers are in the iPhone app."
  [ "$(value KipCommit "$info")" = "$(git -C "$root" rev-parse --short HEAD)" ] \
    || die "The archive is from another commit. Run: scripts/testflight.sh archive"
  echo "Kip $(value CFBundleShortVersionString "$info") ($(value CFBundleVersion "$info")), $found, commit $(value KipCommit "$info"), iOS $sdk SDK"
}

# Signs the archive for distribution and has Xcode validate or upload it. The build number stays
# the one Kip shows in Settings; left alone, Xcode may change it.
export_archive() {
  local options="$out/options-$1.plist" method="$2" destination="$3"
  cat > "$options" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key><string>$method</string>
	<key>destination</key><string>$destination</string>
	<key>teamID</key><string>$(team)</string>
	<key>signingStyle</key><string>automatic</string>
	<key>manageAppVersionAndBuildNumber</key><false/>
	<key>uploadSymbols</key><true/>
</dict>
</plist>
EOF
  xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$options" \
    -exportPath "$out/$1" -allowProvisioningUpdates
}

case "${1:-}" in
  archive)
    check_checkout
    "$root/scripts/build-libtailscale.sh"
    (cd "$root" && xcodegen generate --quiet)
    mkdir -p "$out"
    rm -rf "$archive"
    echo "Building the archive. The log is $out/archive.log"
    xcodebuild archive -project "$root/Kip.xcodeproj" -scheme Kip -configuration Release \
      -destination 'generic/platform=iOS' -derivedDataPath "$root/build/DerivedData" \
      -archivePath "$archive" -allowProvisioningUpdates > "$out/archive.log" 2>&1 \
      || { tail -n 30 "$out/archive.log" >&2; die "The build failed."; }
    check_archive
    ;;
  validate)
    check_checkout
    check_archive
    export_archive validate validation export
    ;;
  upload)
    check_checkout
    check_archive
    export_archive upload app-store-connect upload
    echo "Sent. App Store Connect emails you when Apple has processed it."
    ;;
  *)
    sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'
    [ "${1:-}" = --help ] || exit 1
    ;;
esac
