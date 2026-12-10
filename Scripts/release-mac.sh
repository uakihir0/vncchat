#!/bin/sh
# Builds the Mac app in Release, packages it as a DMG and a ZIP, and publishes a GitHub release.
#
#   Scripts/release-mac.sh 0.1.0            # build, package and create release v0.1.0
#   Scripts/release-mac.sh 0.1.0 --dry-run  # build and package only (output in build/release)
#
# Signing (settings come from the git-ignored local/release.env or the environment):
#   TEAM_ID + ASC_KEY_PATH/ASC_KEY_ID/ASC_ISSUER_ID  archive and export with a Developer ID through
#                                                   Xcode (the certificate is created if needed)
#   DEVELOPER_ID="Developer ID Application: …"      sign an existing identity with codesign
#   neither                                         ad-hoc signature
# NOTARY_PROFILE (from `xcrun notarytool store-credentials`) notarizes and staples app and DMG.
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

# Personal signing settings stay in the git-ignored local/ folder (see Config/release.local.env.example).
LOCAL="$ROOT/local"
for old in Config/release.local.env Config/Signing.local.xcconfig; do
  if [ -f "$old" ]; then
    echo "error: $old is no longer read; move it into local/ (release.env / Signing.xcconfig)" >&2
    exit 1
  fi
done
if [ -f "$LOCAL/release.env" ]; then
  # shellcheck disable=SC1091
  . "$LOCAL/release.env"
fi

COMMON_SETTINGS="MARKETING_VERSION=$VERSION CURRENT_PROJECT_VERSION=$(git rev-list --count HEAD) CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO"

if [ -n "${TEAM_ID:-}" ]; then
  # Developer ID through Xcode, using the account in Xcode → Settings → Accounts (cloud-managed
  # certificate) or, if configured, an App Store Connect API key with the Admin role.
  # Authentication flags as positional parameters, so paths with spaces stay intact.
  set -- -allowProvisioningUpdates
  if [ -n "${ASC_KEY_PATH:-}" ]; then
    set -- "$@" -authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID" \
      -authenticationKeyIssuerID "$ASC_ISSUER_ID"
  fi
  echo "==> Archiving $APP_NAME $VERSION (Release, Apple silicon)"
  rm -rf "${OUT:?}/$APP_NAME.xcarchive" "${OUT:?}/export"
  # shellcheck disable=SC2086
  xcodebuild archive -project VNCChat.xcodeproj -scheme VNCChat -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$OUT/DerivedData" \
    -archivePath "$OUT/$APP_NAME.xcarchive" DEVELOPMENT_TEAM="$TEAM_ID" $COMMON_SETTINGS "$@" -quiet
  mkdir -p "$LOCAL"
  cat > "$LOCAL/ExportOptions.plist" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$TEAM_ID</string>
  <key>signingStyle</key><string>automatic</string>
  <key>destination</key><string>export</string>
</dict>
</plist>
PLIST_EOF
  echo "==> Exporting with a Developer ID"
  # shellcheck disable=SC2086
  xcodebuild -exportArchive -archivePath "$OUT/$APP_NAME.xcarchive" -exportPath "$OUT/export" \
    -exportOptionsPlist "$LOCAL/ExportOptions.plist" "$@" -quiet
  APP="$OUT/export/$APP_NAME.app"
  DEVELOPER_ID="$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=\(Developer ID Application.*\)$/\1/p' | head -1)"
  [ -n "$DEVELOPER_ID" ] || { echo "error: export is not signed with a Developer ID" >&2; exit 1; }
else
  echo "==> Building $APP_NAME $VERSION (Release, Apple silicon)"
  # shellcheck disable=SC2086
  xcodebuild -project VNCChat.xcodeproj -scheme VNCChat -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$OUT/DerivedData" \
    $COMMON_SETTINGS -quiet build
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
fi
codesign --verify --deep --strict "$APP"
# Distribution builds must not be debuggable.
if codesign -d --entitlements - "$APP" 2>/dev/null | grep -q get-task-allow; then
  echo "error: get-task-allow is present in the release build" >&2
  exit 1
fi

NOTARIZE=""
if [ -n "${DEVELOPER_ID:-}" ] && [ -n "${NOTARY_PROFILE:-}" ]; then NOTARIZE=1; fi
if [ -n "$NOTARIZE" ]; then
  echo "==> Notarizing the app"
  ditto -c -k --keepParent "$APP" "$OUT/notarize-app.zip"
  xcrun notarytool submit "$OUT/notarize-app.zip" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  rm -f "$OUT/notarize-app.zip"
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

if [ -n "$NOTARIZE" ]; then
  echo "==> Notarizing the disk image"
  # Cloud-managed certificates (Xcode export) aren't in the keychain; an unsigned DMG can still be
  # notarized and stapled, and the app inside is already signed and stapled.
  if security find-identity -v -p codesigning | grep -qF "$DEVELOPER_ID"; then
    codesign --sign "$DEVELOPER_ID" --timestamp "$DMG"
  fi
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
fi

(cd "$OUT" && shasum -a 256 "$(basename "$DMG")" "$(basename "$ZIP")" > SHA256SUMS.txt)
cat "$OUT/SHA256SUMS.txt"

if [ "$DRY_RUN" = "--dry-run" ]; then
  echo "==> Dry run: packages are in $OUT"
  exit 0
fi

SIGNING_NOTE="This build is ad-hoc signed and not notarized. On first launch macOS says it can't verify the developer: open **System Settings → Privacy & Security** and click **Open Anyway** (or run \`xattr -dr com.apple.quarantine /Applications/VNCChat.app\`)."
if [ -n "$NOTARIZE" ]; then
  SIGNING_NOTE="The app is signed with a Developer ID and notarized by Apple, so it opens without warnings."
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

if gh release view "v$VERSION" >/dev/null 2>&1; then
  echo "==> Updating existing release v$VERSION"
  gh release upload "v$VERSION" "$DMG" "$ZIP" "$OUT/SHA256SUMS.txt" --clobber
  gh release edit "v$VERSION" --notes-file "$NOTES"
else
  echo "==> Publishing release v$VERSION"
  gh release create "v$VERSION" "$DMG" "$ZIP" "$OUT/SHA256SUMS.txt" \
    --title "VNCChat $VERSION" --notes-file "$NOTES" --target "$(git rev-parse HEAD)"
fi
