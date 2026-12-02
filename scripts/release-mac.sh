#!/usr/bin/env bash
# Bump Mac version, build Release, zip for Sparkle, update appcast.
# Signing needs SPARKLE_PRIVATE_KEY_FILE pointing at the ed25519 private key
# that matches SUPublicEDKey in macos/Config/TaskrMac-Info.plist.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED="${TASKR_MAC_DERIVED:-/tmp/TaskrMacRelease}"
PROJECT="$ROOT/macos/TaskrMac.xcodeproj"
PBX="$ROOT/macos/TaskrMac.xcodeproj/project.pbxproj"
DESKTOP="$ROOT/server/desktop"
RELEASES="$DESKTOP/releases"
FEED_BASE="${TASKR_FEED_BASE:-https://server-production-1374.up.railway.app/desktop}"

mkdir -p "$RELEASES"

current_build="$(grep -m1 'CURRENT_PROJECT_VERSION =' "$PBX" | sed -E 's/[^0-9]//g')"
current_short="$(grep -m1 'MARKETING_VERSION =' "$PBX" | sed -E 's/.*= ([0-9.]+);/\1/')"
if [[ -z "$current_build" || -z "$current_short" ]]; then
  echo "Could not read version from $PBX" >&2
  exit 1
fi

next_build=$((current_build + 1))
# Keep major.minor; bump minor for each scripted release unless TASKR_MAC_VERSION is set.
if [[ -n "${TASKR_MAC_VERSION:-}" ]]; then
  next_short="$TASKR_MAC_VERSION"
else
  major="${current_short%%.*}"
  rest="${current_short#*.}"
  minor="${rest%%.*}"
  next_short="${major}.$((minor + 1))"
fi

echo "Version $current_short ($current_build) → $next_short ($next_build)"
sed -i '' -E "s/CURRENT_PROJECT_VERSION = ${current_build};/CURRENT_PROJECT_VERSION = ${next_build};/g" "$PBX"
sed -i '' -E "s/MARKETING_VERSION = ${current_short};/MARKETING_VERSION = ${next_short};/g" "$PBX"

echo "Building Release…"
xcodebuild \
  -project "$PROJECT" \
  -scheme TaskrMac \
  -configuration Release \
  -derivedDataPath "$DERIVED" \
  build \
  | tail -25

APP="$(find "$DERIVED/Build/Products/Release" -name 'Taskr.app' -maxdepth 2 | head -1)"
if [[ -z "$APP" || ! -d "$APP" ]]; then
  echo "Taskr.app missing after build" >&2
  exit 1
fi

ZIP_NAME="Taskr-${next_short}.zip"
ZIP_PATH="$RELEASES/$ZIP_NAME"
rm -f "$ZIP_PATH"
ditto -c -k --keepParent "$APP" "$ZIP_PATH"
LENGTH="$(stat -f%z "$ZIP_PATH")"
echo "Wrote $ZIP_PATH ($LENGTH bytes)"

SIGN_TOOL="$(find "$DERIVED/SourcePackages" -path '*/Sparkle/bin/sign_update' -type f 2>/dev/null | head -1 || true)"
# sign_update prints: sparkle:edSignature="…" length="…"
ENCLOSURE_ATTRS=""
if [[ -n "${SPARKLE_PRIVATE_KEY_FILE:-}" && -f "${SPARKLE_PRIVATE_KEY_FILE}" && -n "$SIGN_TOOL" ]]; then
  ENCLOSURE_ATTRS="$("$SIGN_TOOL" "$ZIP_PATH" -f "$SPARKLE_PRIVATE_KEY_FILE" | tr -d '\n')"
  echo "Signed with Sparkle ed25519"
else
  echo "WARNING: no Sparkle signature."
  echo "Set SPARKLE_PRIVATE_KEY_FILE to the private key for SUPublicEDKey, then re-run."
  echo "Appcast will still be written; Sparkle clients reject unsigned enclosures."
  ENCLOSURE_ATTRS="length=\"$LENGTH\""
fi

PUB_DATE="$(date -u '+%a, %d %b %Y %H:%M:%S +0000')"
URL="$FEED_BASE/releases/$ZIP_NAME"

{
  echo '<?xml version="1.0" encoding="utf-8"?>'
  echo '<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">'
  echo '  <channel>'
  echo '    <title>Taskr</title>'
  echo "    <link>$FEED_BASE/appcast.xml</link>"
  echo '    <description>Taskr for Mac</description>'
  echo '    <item>'
  echo "      <title>Version $next_short</title>"
  echo "      <sparkle:version>$next_build</sparkle:version>"
  echo "      <sparkle:shortVersionString>$next_short</sparkle:shortVersionString>"
  echo "      <pubDate>$PUB_DATE</pubDate>"
  echo "      <enclosure url=\"$URL\" type=\"application/octet-stream\" $ENCLOSURE_ATTRS />"
  echo '    </item>'
  echo '  </channel>'
  echo '</rss>'
} > "$DESKTOP/appcast.xml"

echo "Updated $DESKTOP/appcast.xml"
echo "Next: commit, push, deploy Railway, then Check for Updates in Taskr."
echo "Install locally now with: ./scripts/install-mac.sh"
