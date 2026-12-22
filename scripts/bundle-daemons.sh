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

# What Kip's Doctor needs to set up the workspace image (exeat-tools:local) itself, when the
# image is missing: exeat's Dockerfile.tools and the two files it copies in. Taken from
# $src_dir/WorkspaceImage when it is there, else from an exeat checkout in KIP_EXEAT_SOURCE_DIR.
image_dest="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH:-${CONTENTS_FOLDER_PATH}/Resources}/WorkspaceImage"
image_src=""
if [ -f "$src_dir/WorkspaceImage/images/Dockerfile.tools" ]; then
  image_src="$src_dir/WorkspaceImage"
elif [ -n "${KIP_EXEAT_SOURCE_DIR:-}" ] && [ -f "$KIP_EXEAT_SOURCE_DIR/images/Dockerfile.tools" ]; then
  image_src="$KIP_EXEAT_SOURCE_DIR"
fi
if [ -n "$image_src" ]; then
  for file in images/Dockerfile.tools images/chromium-policy.json demo/entrypoint.sh; do
    if [ -f "$image_src/$file" ]; then
      mkdir -p "$image_dest/$(dirname "$file")"
      cp -f "$image_src/$file" "$image_dest/$file"
    fi
  done
  echo "Bundled workspace image recipe -> $image_dest"
fi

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
