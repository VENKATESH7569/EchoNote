#!/usr/bin/env bash
# Sign the exact iOS build published to GitHub and upload it to App Store Connect.
set -euo pipefail
umask 077
work="$(mktemp -d)"
keychain="$work/signing.keychain-db"
trap 'security delete-keychain "$keychain" >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
unzip -q "$1" -d "$work"
app="$work/Payload/Runner.app"
printf '%s' "$IOS_PROFILE_BASE64" | base64 -D > "$app/embedded.mobileprovision"
printf '%s' "$IOS_CERT_BASE64" | base64 -D > "$work/signing.p12"
security cms -D -i "$app/embedded.mobileprovision" > "$work/profile.plist"
/usr/libexec/PlistBuddy -x -c 'Print Entitlements' "$work/profile.plist" > "$work/entitlements.plist"
bundle="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")"
team="$(/usr/libexec/PlistBuddy -c 'Print TeamIdentifier:0' "$work/profile.plist")"
test "$(/usr/libexec/PlistBuddy -c 'Print application-identifier' "$work/entitlements.plist")" = "$team.$bundle"
test "$(/usr/libexec/PlistBuddy -c 'Print get-task-allow' "$work/entitlements.plist")" = "false"
password="$(openssl rand -hex 32)"
security create-keychain -p "$password" "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$work/signing.p12" -k "$keychain" -P "$IOS_CERT_PASSWORD" -T /usr/bin/codesign
security list-keychains -d user -s "$keychain" "$(security default-keychain -d user | tr -d ' "')"
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" >/dev/null
identity="$(security find-identity -v -p codesigning "$keychain" | awk '/Apple Distribution|iPhone Distribution/{print $2; exit}')"
test -n "$identity"
find "$app/Frameworks" -depth \( -name '*.framework' -o -name '*.dylib' \) -exec codesign --force --sign "$identity" --keychain "$keychain" {} \;
codesign --force --sign "$identity" --keychain "$keychain" --entitlements "$work/entitlements.plist" "$app"
codesign --verify --deep --strict "$app"
(cd "$work" && ditto -c -k --keepParent Payload upload.ipa)
mkdir -p "$work/private_keys"
printf '%s' "$ASC_PRIVATE_KEY_BASE64" | base64 -D > "$work/private_keys/AuthKey_${ASC_KEY_ID}.p8"
(cd "$work" && xcrun altool --upload-app --type ios -f upload.ipa --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER")
