#!/bin/sh
# Writes which build this is into the built app's Info.plist, so Kip can show it: at the bottom
# of Settings on iPhone and iPad, and in About Kip on the Mac. Xcode runs it on every build
# (project.yml), after the Info.plist is made and before the app is signed, so every local
# build, on any branch, gets its own date.
#
#   CFBundleVersion           the build number: how many commits the checkout has, so it goes
#                             up with each change (a shallow clone, like CI's, counts 1)
#   KipBuildDate              when this build ran, in UTC (ISO 8601)
#   KipCommit                 the short hash of the commit it was built from
#   KipCommitHasLocalChanges  YES when tracked files had changes that weren't committed
#
# Outside a git checkout, or without git, the build number stays CURRENT_PROJECT_VERSION and
# only the date is written.
set -eu

plist="${TARGET_BUILD_DIR:?}/${INFOPLIST_PATH:?}"
repo="${SRCROOT:-$(cd "$(dirname "$0")/.." && pwd)}"

plutil -replace KipBuildDate -string "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$plist"

if commit=$(git -C "$repo" rev-parse --short HEAD 2>/dev/null); then
  count=$(git -C "$repo" rev-list --count HEAD)
  # Xcode rewrites KipKit/Package.resolved while it builds: it adds the pins it resolved and a
  # new originHash. That alone isn't a local change (kip#152). Any other change to it is: a pin
  # that was changed or removed shows as a removed line other than originHash.
  resolved=KipKit/Package.resolved
  if [ -n "$(git -C "$repo" status --porcelain --untracked-files=no -- . ":(exclude)$resolved" 2>/dev/null)" ] ||
     git -C "$repo" diff -U0 HEAD -- "$resolved" 2>/dev/null |
       grep '^-' | grep -v '^---' | grep -qv '"originHash"'; then
    changed=YES
  else
    changed=NO
  fi
  plutil -replace CFBundleVersion -string "$count" "$plist"
  plutil -replace KipCommit -string "$commit" "$plist"
  plutil -replace KipCommitHasLocalChanges -bool "$changed" "$plist"
  echo "Kip build $count, commit $commit (local changes: $changed)"
else
  plutil -remove KipCommit "$plist" 2>/dev/null || true
  plutil -remove KipCommitHasLocalChanges "$plist" 2>/dev/null || true
  echo "note: $repo isn't a git checkout, so Kip's build number stays ${CURRENT_PROJECT_VERSION:-as set}"
fi
