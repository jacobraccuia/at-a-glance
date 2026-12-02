#!/usr/bin/env bash
# Build Taskr for Mac (Release) and install into /Applications.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED="${TASKR_MAC_DERIVED:-/tmp/TaskrMacInstall}"
PROJECT="$ROOT/macos/TaskrMac.xcodeproj"
SCHEME="TaskrMac"

echo "Building Taskr Mac (Release)…"
xcodebuild \
  -project "$PROJECT" \
  -scheme "$SCHEME" \
  -configuration Release \
  -derivedDataPath "$DERIVED" \
  build \
  | tail -20

APP="$(find "$DERIVED/Build/Products/Release" -name 'Taskr.app' -maxdepth 2 | head -1)"
if [[ -z "$APP" || ! -d "$APP" ]]; then
  echo "Build finished but Taskr.app was not found under $DERIVED" >&2
  exit 1
fi

echo "Quitting running Taskr (if any)…"
osascript -e 'tell application "Taskr" to quit' >/dev/null 2>&1 || true
killall Taskr >/dev/null 2>&1 || true
sleep 1

echo "Installing to /Applications/Taskr.app…"
rm -rf /Applications/Taskr.app
cp -R "$APP" /Applications/Taskr.app
xattr -cr /Applications/Taskr.app >/dev/null 2>&1 || true

SHORT="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' /Applications/Taskr.app/Contents/Info.plist 2>/dev/null || echo '?')"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' /Applications/Taskr.app/Contents/Info.plist 2>/dev/null || echo '?')"
echo "Installed Taskr $SHORT ($BUILD)"

if [[ "${TASKR_MAC_OPEN:-1}" == "1" ]]; then
  open -n /Applications/Taskr.app
  echo "Opened /Applications/Taskr.app"
fi
