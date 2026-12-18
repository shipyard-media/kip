#!/bin/sh
# Builds Vendor/Libtailscale.xcframework: Tailscale's own embeddable library (libtailscale,
# BSD-3-Clause), which lets Kip join your Tailscale network by itself on the Mac, iPhone and
# iPad, with no VPN and no other app. Run it once before `xcodegen generate`, and again when
# LIBTAILSCALE_COMMIT changes. Needs Xcode and Go (`brew install go`).
set -eu

# The commit Kip is built and tested against. Change it on purpose, in its own pull request.
LIBTAILSCALE_COMMIT=6e39932dde8ba75d13a79281cb0792d78e74e79f
# Bump when Kip's own change to the library (below) changes, so it's rebuilt.
PATCH_VERSION=1

root=$(cd "$(dirname "$0")/.." && pwd)
work="$root/build/libtailscale"
out="$root/Vendor/Libtailscale.xcframework"

command -v go >/dev/null || { echo "Go is needed: brew install go" >&2; exit 1; }
command -v xcodebuild >/dev/null || { echo "Xcode is needed." >&2; exit 1; }

if [ -f "$out/.commit" ] && [ "$(cat "$out/.commit")" = "$LIBTAILSCALE_COMMIT $PATCH_VERSION" ]; then
    echo "Vendor/Libtailscale.xcframework is up to date."
    exit 0
fi

mkdir -p "$work"
cd "$work"
if [ ! -d src/.git ]; then
    git init -q src
    git -C src remote add origin https://github.com/tailscale/libtailscale.git
fi
git -C src fetch -q --depth 1 origin "$LIBTAILSCALE_COMMIT"
git -C src checkout -q --force FETCH_HEAD
cd src

# Tailscale's peer service (used for sending files between devices, which Kip doesn't use)
# would otherwise open a real TCP port on every network interface of the Mac and iPhone. Kip's
# node lives entirely inside the app (netstack), which already answers peers on the private
# network itself, so take the same path Tailscale takes on Android: no real port at all.
# The library's source is vendored and this one line is patched; the build stops if the line
# has moved.
go mod vendor
peerapi=vendor/tailscale.com/ipn/ipnlocal/peerapi.go
chmod u+w "$peerapi"
grep -q '^	case "android":$' "$peerapi" || {
    echo "Tailscale's peer service code changed; update the patch in $0." >&2
    exit 1
}
sed -i '' 's/^	case "android":$/	case "android", "darwin", "ios":/' "$peerapi"
grep -q '^	case "android", "darwin", "ios":$' "$peerapi"

export CGO_ENABLED=1
export GOFLAGS=-mod=vendor
# Kip runs on macOS 14 and iOS 17.
export MACOS_TARGET=14.0
mac_sdk=$(xcrun --sdk macosx --show-sdk-path)
mac_cc() { echo "$(xcrun --sdk macosx --find clang) -arch $1 -isysroot $mac_sdk -mmacos-version-min=$MACOS_TARGET"; }

echo "Building for the Mac (Apple silicon and Intel)…"
rm -f libtailscale.a libtailscale_arm64.a libtailscale_amd64.a
GOOS=darwin GOARCH=arm64 CC="$(mac_cc arm64)" MACOSX_DEPLOYMENT_TARGET=$MACOS_TARGET \
    go build -trimpath -buildmode=c-archive -o libtailscale_arm64.a
GOOS=darwin GOARCH=amd64 CC="$(mac_cc x86_64)" MACOSX_DEPLOYMENT_TARGET=$MACOS_TARGET \
    go build -trimpath -buildmode=c-archive -o libtailscale_amd64.a
lipo -create -output libtailscale_macos.a libtailscale_arm64.a libtailscale_amd64.a

echo "Building for iPhone and iPad…"
rm -f libtailscale_ios.a libtailscale_ios_sim_arm64.a libtailscale_ios_sim_x86_64.a
make libtailscale_ios.a
echo "Building for the iPhone and iPad Simulator…"
make libtailscale_ios_sim_arm64.a libtailscale_ios_sim_x86_64.a
lipo -create -output libtailscale_ios_sim.a libtailscale_ios_sim_arm64.a libtailscale_ios_sim_x86_64.a

headers="$work/headers"
rm -rf "$headers"
mkdir -p "$headers"
cp tailscale.h "$headers/"
cat > "$headers/module.modulemap" <<'MAP'
module Libtailscale {
    header "tailscale.h"
    link "resolv"
    export *
}
MAP

rm -rf "$out"
mkdir -p "$root/Vendor"
xcodebuild -create-xcframework \
    -library libtailscale_macos.a -headers "$headers" \
    -library libtailscale_ios.a -headers "$headers" \
    -library libtailscale_ios_sim.a -headers "$headers" \
    -output "$out"
cp LICENSE "$out/LICENSE"
echo "$LIBTAILSCALE_COMMIT $PATCH_VERSION" > "$out/.commit"
echo "Made Vendor/Libtailscale.xcframework ($LIBTAILSCALE_COMMIT, Kip patch $PATCH_VERSION)."
