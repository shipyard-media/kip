#!/bin/sh
# Copies Kip's own kip-connections helper and Kip Messages.app, and local helper binaries (exeat, musterbook,
# planloopd) when present in KIP_BUNDLE_DAEMONS_DIR or Vendor/Helpers, into
# Kip.app/Contents/Helpers on macOS builds. Does nothing for iPhone and iPad builds, and exits
# cleanly when the prebuilt helpers are absent so builds without them still succeed. A
# versions.txt beside them (scripts/run-latest.sh writes one) goes to
# Contents/Resources/HelperVersions.txt, so `run-latest.sh --status` can say which commit of
# each helper the app carries.
set -eu

if [ "${PLATFORM_NAME:-macosx}" != "macosx" ]; then
  exit 0
fi

repo="${SRCROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
src_dir="${KIP_BUNDLE_DAEMONS_DIR:-$repo/Vendor/Helpers}"
dest_dir="${TARGET_BUILD_DIR:?}/${CONTENTS_FOLDER_PATH:?}/Helpers"

# Kip's own helper for Contacts, Notes and Reminders, built (and signed) by its own target
# just before this one. ditto keeps its signature.
connections="${BUILT_PRODUCTS_DIR:-$TARGET_BUILD_DIR}/kip-connections"
if [ -f "$connections" ]; then
  mkdir -p "$dest_dir"
  ditto "$connections" "$dest_dir/kip-connections"
  echo "Bundled helper: kip-connections -> $dest_dir/kip-connections"
fi

# Kip Messages.app, the one part of Kip that macOS may let read the Messages history, and the
# file that has launchd start it when Kip asks something. Both names come from this app's own
# id, so a test copy of Kip with another id has a reader of its own. MessagesReading's
# ReaderService.swift works out the same name.
reader="${BUILT_PRODUCTS_DIR:-$TARGET_BUILD_DIR}/Kip Messages.app"
host_id="${PRODUCT_BUNDLE_IDENTIFIER:-com.toddw.Kip}"
if [ -d "$reader" ]; then
  mkdir -p "$dest_dir"
  rm -rf "$dest_dir/Kip Messages.app"
  ditto "$reader" "$dest_dir/Kip Messages.app"
  agents="${TARGET_BUILD_DIR}/${CONTENTS_FOLDER_PATH}/Library/LaunchAgents"
  mkdir -p "$agents"
  cat > "$agents/$host_id.Messages.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>$host_id.Messages</string>
	<key>BundleProgram</key>
	<string>Contents/Helpers/Kip Messages.app/Contents/MacOS/Kip Messages</string>
	<key>MachServices</key>
	<dict>
		<key>$host_id.Messages</key>
		<true/>
	</dict>
	<key>AssociatedBundleIdentifiers</key>
	<string>$host_id</string>
	<key>ThrottleInterval</key>
	<integer>1</integer>
</dict>
</plist>
PLIST
  echo "Bundled helper: Kip Messages.app -> $dest_dir/Kip Messages.app"
fi

if [ ! -d "$src_dir" ]; then
  exit 0
fi

mkdir -p "$dest_dir"

# What Kip's Doctor needs to set up the workspace image (exeat-tools:local) itself, when the
# image is missing: exeat's Dockerfile.tools and every file it copies in, which Apple's
# container tool builds. Taken from
# $src_dir/WorkspaceImage when it is there, else from an exeat checkout in KIP_EXEAT_SOURCE_DIR.
image_dest="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH:-${CONTENTS_FOLDER_PATH}/Resources}/WorkspaceImage"
image_src=""
if [ -f "$src_dir/WorkspaceImage/images/Dockerfile.tools" ]; then
  image_src="$src_dir/WorkspaceImage"
elif [ -n "${KIP_EXEAT_SOURCE_DIR:-}" ] && [ -f "$KIP_EXEAT_SOURCE_DIR/images/Dockerfile.tools" ]; then
  image_src="$KIP_EXEAT_SOURCE_DIR"
fi
if [ -n "$image_src" ]; then
  for file in images/Dockerfile.tools \
    $(sed -n 's/^COPY \([^- ][^ ]*\) .*/\1/p' "$image_src/images/Dockerfile.tools"); do
    if [ ! -f "$image_src/$file" ]; then
      echo "error: the workspace image needs $file, which isn't in $image_src" >&2
      exit 1
    fi
    mkdir -p "$image_dest/$(dirname "$file")"
    cp -f "$image_src/$file" "$image_dest/$file"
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

if [ -f "$src_dir/versions.txt" ]; then
  cp -f "$src_dir/versions.txt" "${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH:?}/HelperVersions.txt"
fi
