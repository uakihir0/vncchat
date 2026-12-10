#!/bin/sh
# Builds the Mac app in Release, packages it as a DMG and a ZIP, and publishes a GitHub release.
#
#   Scripts/release-mac.sh 0.1.0            # build, package and create release v0.1.0
#   Scripts/release-mac.sh 0.1.0 --dry-run  # build and package only (output in build/release)
#
# The app is ad-hoc signed unless DEVELOPER_ID (e.g. "Developer ID Application: Name (TEAMID)")
# is set; with NOTARY_PROFILE (a `notarytool store-credentials` profile) it is also notarized.
set -eu

VERSION="${1:?usage: Scripts/release-mac.sh <version> [--dry-run]}"
DRY_RUN="${2:-}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build/release"
APP_NAME="VNCChat"
DMG="$OUT/$APP_NAME-$VERSION-macOS.dmg"
ZIP="$OUT/$APP_NAME-$VERSION-macOS.zip"

cd "$ROOT"
mkdir -p "$OUT"

# Personal signing settings stay out of git (see Config/release.local.env.example).
if [ -f Config/release.local.env ]; then
  # shellcheck disable=SC1091
  . Config/release.local.env
fi

echo "==> Building $APP_NAME $VERSION (Release, Apple silicon)"
xcodebuild -project VNCChat.xcodeproj -scheme VNCChat -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$OUT/DerivedData" \
  MARKETING_VERSION="$VERSION" CURRENT_PROJECT_VERSION="$(git rev-list --count HEAD)" \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
  -quiet build
APP="$OUT/DerivedData/Build/Products/Release/$APP_NAME.app"

if [ -n "${DEVELOPER_ID:-}" ]; then
  echo "==> Signing with $DEVELOPER_ID"
  # Nested code first (frameworks, dylibs, extensions), then the app itself.
  find "$APP/Contents" \( -name "*.framework" -o -name "*.dylib" -o -name "*.appex" -o -name "*.xpc" \) -prune -print |
    while IFS= read -r item; do
      codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID" "$item"
    done
  codesign --force --options runtime --timestamp \
    --entitlements VNCChat/Resources/VNCChat-macOS.entitlements \
    --sign "$DEVELOPER_ID" "$APP"
fi
codesign --verify --deep --strict "$APP"
# Distribution builds must not be debuggable.
if codesign -d --entitlements - "$APP" 2>/dev/null | grep -q get-task-allow; then
  echo "error: get-task-allow is present in the release build" >&2
  exit 1
fi

echo "==> Packaging"
STAGE="$OUT/dmg-stage"
rm -rf "${STAGE:?}" "$DMG" "$ZIP"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/$APP_NAME.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "$APP_NAME $VERSION" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
rm -rf "${STAGE:?}"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

if [ -n "${DEVELOPER_ID:-}" ] && [ -n "${NOTARY_PROFILE:-}" ]; then
  echo "==> Notarizing"
  codesign --sign "$DEVELOPER_ID" --timestamp "$DMG"
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
fi

(cd "$OUT" && shasum -a 256 "$(basename "$DMG")" "$(basename "$ZIP")" > SHA256SUMS.txt)
cat "$OUT/SHA256SUMS.txt"

if [ "$DRY_RUN" = "--dry-run" ]; then
  echo "==> Dry run: packages are in $OUT"
  exit 0
fi

SIGNING_NOTE="This build is ad-hoc signed and not notarized. On first launch macOS says it can't verify the developer: open **System Settings → Privacy & Security** and click **Open Anyway** (or run \`xattr -dr com.apple.quarantine /Applications/VNCChat.app\`)."
if [ -n "${DEVELOPER_ID:-}" ] && [ -n "${NOTARY_PROFILE:-}" ]; then
  SIGNING_NOTE="Signed with a Developer ID and notarized by Apple."
fi

NOTES="$OUT/notes.md"
cat > "$NOTES" <<NOTES_EOF
## VNCChat $VERSION for Mac

**Requirements:** macOS 27 or later on Apple silicon. The assistant needs Apple Intelligence turned on (System Settings → Apple Intelligence & Siri); without it VNCChat works as a regular VNC client.

### Install
1. Download **$APP_NAME-$VERSION-macOS.dmg** below and open it.
2. Drag **VNCChat** to **Applications**.
3. $SIGNING_NOTE

Try the built-in **Demo Desktop** first, or connect to a Mac with Screen Sharing turned on (System Settings → General → Sharing).

### Checksums (SHA-256)
\`\`\`
$(cat "$OUT/SHA256SUMS.txt")
\`\`\`
NOTES_EOF

echo "==> Publishing release v$VERSION"
gh release create "v$VERSION" "$DMG" "$ZIP" "$OUT/SHA256SUMS.txt" \
  --title "VNCChat $VERSION" --notes-file "$NOTES" --target "$(git rev-parse HEAD)"
