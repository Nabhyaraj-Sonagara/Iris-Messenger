#!/bin/bash
# Installs (or updates) Iris from GitHub Releases. No Xcode needed:
#   curl -fsSL https://github.com/Nabhyaraj-Sonagara/Iris-Messenger/releases/download/nightly/install.sh | bash
# Set IRIS_TAG to install another release, e.g. IRIS_TAG=v2.0.0.
# Set IRIS_DIR to install somewhere other than Applications, e.g.
# IRIS_DIR=~/Downloads. Iris runs from any folder.
set -euo pipefail

REPO="Nabhyaraj-Sonagara/Iris-Messenger"
TAG="${IRIS_TAG:-nightly}"
URL="https://github.com/$REPO/releases/download/$TAG/Iris.zip"

fail() { echo "error: $*" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || fail "Iris runs on macOS only."
major="$(sw_vers -productVersion | cut -d. -f1)"
[ "$major" -ge 14 ] || fail "Iris needs macOS 14 or later (this Mac has $(sw_vers -productVersion))."

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

echo "Downloading Iris ($TAG)…"
curl -fL --progress-bar "$URL" -o "$tmp/Iris.zip" || fail "couldn't download $URL"
if curl -fsL "$URL.sha256" -o "$tmp/Iris.zip.sha256" 2>/dev/null; then
  expected="$(awk '{print $1}' "$tmp/Iris.zip.sha256")"
  actual="$(shasum -a 256 "$tmp/Iris.zip" | awk '{print $1}')"
  [ "$expected" = "$actual" ] || fail "checksum mismatch; try again."
fi
ditto -x -k "$tmp/Iris.zip" "$tmp/unzipped"
[ -d "$tmp/unzipped/Iris.app" ] || fail "the download didn't contain Iris.app."

if [ -n "${IRIS_DIR:-}" ]; then
  dest="${IRIS_DIR/#\~/$HOME}"
  mkdir -p "$dest" || fail "can't create $dest"
  [ -w "$dest" ] || fail "can't write to $dest"
else
  dest="/Applications"
  if [ ! -w "$dest" ]; then
    dest="$HOME/Applications"
    mkdir -p "$dest"
  fi
fi

# Remove an existing copy in that folder, and quit any running Iris.
if pgrep -xq Iris; then
  echo "Quitting the running Iris…"
  osascript -e 'tell application "Iris" to quit' >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -xq Iris || break; sleep 0.5; done
fi

rm -rf "$dest/Iris.app"
ditto "$tmp/unzipped/Iris.app" "$dest/Iris.app"
# Files fetched with curl aren't quarantined, but clear it in case.
xattr -dr com.apple.quarantine "$dest/Iris.app" 2>/dev/null || true

version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$dest/Iris.app/Contents/Info.plist" 2>/dev/null || echo "?")"
build="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$dest/Iris.app/Contents/Info.plist" 2>/dev/null || echo "?")"
echo "Installed Iris $version (build $build) in $dest. Opening it…"
open "$dest/Iris.app"
