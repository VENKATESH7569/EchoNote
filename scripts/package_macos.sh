#!/usr/bin/env bash
set -euo pipefail

OUT_DIR="${1:-dist}"
VERSION_TAG="${2:-v1.0.3}"

if [ -n "$VERSION_TAG" ]; then
  ZIP_NAME="EchoNote-${VERSION_TAG}-macOS.zip"
  DMG_NAME="EchoNote-${VERSION_TAG}-macOS.dmg"
else
  ZIP_NAME="EchoNote-macOS.zip"
  DMG_NAME="EchoNote-macOS.dmg"
fi

APP_PATH="$(find build/macos/Build/Products/Release -maxdepth 1 -name '*.app' | head -n 1)"
if [ -z "$APP_PATH" ] || [ ! -d "$APP_PATH" ]; then
  echo "ERROR: Built macOS .app not found under build/macos/Build/Products/Release" >&2
  exit 1
fi

mkdir -p "$OUT_DIR"
STAGE_DIR="$(mktemp -d /tmp/echonote_dmg_XXXXXX)"
trap 'rm -rf "$STAGE_DIR"' EXIT

WORK_APP="${STAGE_DIR}/EchoNote.app"
cp -R "$APP_PATH" "$WORK_APP"

# Bundle Apple Privacy Manifest
if [ -f "macos/Runner/PrivacyInfo.xcprivacy" ]; then
  cp "macos/Runner/PrivacyInfo.xcprivacy" "${WORK_APP}/Contents/Resources/PrivacyInfo.xcprivacy"
fi

# Strip any extended/quarantine attributes prior to signing
xattr -cr "$WORK_APP" || true

ENTITLEMENTS="macos/Runner/Release.entitlements"
NOTARIZED=0

if [ -n "${APPLE_CERT_BASE64:-}" ] && [ -n "${APPLE_SIGNING_IDENTITY:-}" ]; then
  echo "==> Signing macOS app with Developer ID certificate..."
  KEYCHAIN_PATH="/tmp/echonote_signing.keychain-db"
  CERT_PATH="/tmp/echonote_devid.p12"
  KEYCHAIN_PASS="$(openssl rand -hex 16)"

  echo "$APPLE_CERT_BASE64" | base64 --decode > "$CERT_PATH"
  security create-keychain -p "$KEYCHAIN_PASS" "$KEYCHAIN_PATH"
  security set-keychain-settings -lut 21600 "$KEYCHAIN_PATH"
  security unlock-keychain -p "$KEYCHAIN_PASS" "$KEYCHAIN_PATH"
  security import "$CERT_PATH" -k "$KEYCHAIN_PATH" -P "${APPLE_CERT_PASSWORD:-}" -T /usr/bin/codesign
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PASS" "$KEYCHAIN_PATH"
  security list-keychains -d user -s "$KEYCHAIN_PATH"

  find "$WORK_APP" -type f \( -name '*.dylib' -o -name '*.so' \) -exec \
    codesign --force --sign "$APPLE_SIGNING_IDENTITY" --options runtime --timestamp {} \;
  codesign --force --deep --sign "$APPLE_SIGNING_IDENTITY" \
    --options runtime --timestamp --entitlements "$ENTITLEMENTS" "$WORK_APP"
  rm -f "$CERT_PATH"
else
  echo "==> Deep ad-hoc signing all nested frameworks, dylibs & entitlements..."
  find "$WORK_APP" -type f \( -name '*.dylib' -o -name '*.so' \) -exec \
    codesign --force --sign - {} \;
  codesign --force --deep --sign - --entitlements "$ENTITLEMENTS" "$WORK_APP"
fi

codesign --verify --deep --strict --verbose=2 "$WORK_APP"

ditto -c -k --sequesterRsrc --keepParent "$WORK_APP" "${OUT_DIR}/${ZIP_NAME}"
ln -s /Applications "${STAGE_DIR}/Applications"

cat > "${STAGE_DIR}/Open EchoNote Safely.command" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
TARGET="/Applications/EchoNote.app"
if [ ! -d "$TARGET" ]; then
  SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
  if [ -d "${SCRIPT_DIR}/EchoNote.app" ]; then
    echo "Installing EchoNote.app into /Applications..."
    cp -R "${SCRIPT_DIR}/EchoNote.app" "$TARGET"
  else
    echo "Please drag EchoNote.app into /Applications first."
    exit 1
  fi
fi
echo "Clearing browser quarantine attribute on $TARGET..."
xattr -cr "$TARGET"
codesign --verify --deep "$TARGET" || true
echo "Opening EchoNote..."
open "$TARGET"
EOF
chmod +x "${STAGE_DIR}/Open EchoNote Safely.command"

cat > "${STAGE_DIR}/README_MACOS_INSTALL.txt" <<'EOF'
EchoNote for macOS (macOS 13.0+)
================================

Why does macOS show "'EchoNote' Not Opened / Apple could not verify..."?
Because macOS Sequoia Gatekeeper blocks open-source apps downloaded via
Safari/Chrome unless they carry a paid Apple Developer notarization ticket.

Option 1 (Fastest — Terminal, clears browser quarantine cleanly):
  1. Drag EchoNote.app into Applications.
  2. Run:
       xattr -cr /Applications/EchoNote.app && open /Applications/EchoNote.app

Option 2 (System Settings GUI — no Terminal needed):
  1. Drag EchoNote.app into Applications and try opening it once.
  2. Click "Done" on the Apple Gatekeeper popup.
  3. Open System Settings -> Privacy & Security -> scroll down -> click
     "Open Anyway" next to EchoNote.

Permissions needed on first run:
  - System Settings -> Privacy & Security -> Microphone
  - System Settings -> Privacy & Security -> Screen & System Audio Recording
    (required only for capturing Zoom/Teams/Meet system audio cleanly)
EOF

DMG_OUT="${OUT_DIR}/${DMG_NAME}"
hdiutil create -volname "EchoNote" -srcfolder "$STAGE_DIR" -ov -format UDZO "$DMG_OUT"

if [ -n "${APPLE_SIGNING_IDENTITY:-}" ] && [ -n "${APPLE_ID:-}" ] && [ -n "${APPLE_TEAM_ID:-}" ] && [ -n "${APPLE_APP_PASSWORD:-}" ]; then
  echo "==> Submitting DMG for Apple Notarization..."
  codesign --force --sign "$APPLE_SIGNING_IDENTITY" --timestamp "$DMG_OUT"
  xcrun notarytool submit "$DMG_OUT" \
    --apple-id "$APPLE_ID" \
    --team-id "$APPLE_TEAM_ID" \
    --password "$APPLE_APP_PASSWORD" \
    --wait
  xcrun stapler staple "$DMG_OUT"
  NOTARIZED=1
fi

echo "Packaged macOS build (notarized=${NOTARIZED}): ${DMG_OUT}, ${OUT_DIR}/${ZIP_NAME}"
