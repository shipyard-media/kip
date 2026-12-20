#!/bin/sh
# Copies local helper binaries (exeat, musterbook, planloopd) into Kip.app/Contents/Helpers
# on macOS builds when present in KIP_BUNDLE_DAEMONS_DIR or Vendor/Helpers. Exits cleanly when
# absent so CI and developer builds without prebuilt helpers still succeed.
set -eu

if [ "${PLATFORM_NAME:-macosx}" != "macosx" ]; then
  exit 0
fi

repo="${SRCROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
src_dir="${KIP_BUNDLE_DAEMONS_DIR:-$repo/Vendor/Helpers}"

if [ ! -d "$src_dir" ]; then
  exit 0
fi

dest_dir="${TARGET_BUILD_DIR:?}/${CONTENTS_FOLDER_PATH:?}/Helpers"
mkdir -p "$dest_dir"

for bin in exeat musterbook planloopd; do
  if [ -f "$src_dir/$bin" ]; then
    cp -f "$src_dir/$bin" "$dest_dir/$bin"
    chmod 755 "$dest_dir/$bin"
    if [ "${CODE_SIGNING_ALLOWED:-NO}" = "YES" ] && [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ] && [ "${EXPANDED_CODE_SIGN_IDENTITY}" != "-" ]; then
      if [ "${ENABLE_HARDENED_RUNTIME:-NO}" = "YES" ]; then
        codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" --options runtime --timestamp "$dest_dir/$bin"
      else
        codesign --force --sign "$EXPANDED_CODE_SIGN_IDENTITY" "$dest_dir/$bin"
      fi
    fi
    echo "Bundled helper: $bin -> $dest_dir/$bin"
  fi
done
