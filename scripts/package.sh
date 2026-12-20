#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# This helper belongs to the historical ad-hoc build only. Never label a
# newer candidate as 0.1.0 or replace an existing rollback package.
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' dist/ClipCopy.app/Contents/Info.plist)"
if [[ "$version" != "0.1.0" || -e releases/ClipCopy-0.1.0-arm64.zip || -e releases/SHA256SUMS.txt ]]; then
  echo "Historical package unavailable. Use scripts/sign-release.py for a new release." >&2
  exit 1
fi
file dist/ClipCopy.app/Contents/MacOS/ClipCopy | grep 'arm64'
codesign --verify --strict dist/ClipCopy.app
mkdir -p releases
ditto -c -k --sequesterRsrc --keepParent dist/ClipCopy.app releases/ClipCopy-0.1.0-arm64.zip
(cd releases && shasum -a 256 ClipCopy-0.1.0-arm64.zip > SHA256SUMS.txt)
