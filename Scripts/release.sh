#!/usr/bin/env bash
#
# Build a release, sign it with Developer ID, have Apple notarize it, then zip it,
# EdDSA-sign the zip, and (re)generate the Sparkle appcast. Afterwards upload the
# zip to a GitHub release and commit appcast.xml —
# raw.githubusercontent.com/.../appcast.xml is the app's SUFeedURL.
#
# The login keychain needs:
#   - a "Developer ID Application" certificate of team $TEAM_ID
#     (Xcode › Settings › Accounts › Manage Certificates… › + › Developer ID Application)
#   - notarytool credentials saved as $NOTARY_PROFILE, once:
#       xcrun notarytool store-credentials open-caffeine \
#           --apple-id <Apple ID> --team-id DS9D9QBUJR
#   - Sparkle's EdDSA private key, saved under the account $SPARKLE_ACCOUNT; its
#     public half is SUPublicEDKey in project.yml
#
# Usage:  Scripts/release.sh
#   SIGN_IDENTITY=<SHA-1 or name>  sign with another certificate of the team
#   SIGN_ONLY=1                    stop once the app is signed and checked
#                                  (no notarization, zip, or appcast)
set -euo pipefail
cd "$(dirname "$0")/.."
REPO="$(pwd)"

TEAM_ID="${TEAM_ID:-DS9D9QBUJR}"
NOTARY_PROFILE="${NOTARY_PROFILE:-open-caffeine}"
SPARKLE_ACCOUNT="${SPARKLE_ACCOUNT:-open-caffeine}"
SIGN_ONLY="${SIGN_ONLY:-0}"

VERSION=$(grep 'MARKETING_VERSION' project.yml | head -1 | sed -E 's/.*"([^"]+)".*/\1/')
DIST="$REPO/dist"
DOWNLOAD_PREFIX="https://github.com/hwajin-me/homebrew-tap/releases/download/open-caffeine-v$VERSION/"

fail() { echo "✗ $*" >&2; exit 1; }

# Picked by SHA-1, so a Developer ID of another team is never used.
if [ -n "${SIGN_IDENTITY:-}" ]; then
    IDENTITY="$SIGN_IDENTITY"
else
    IDENTITY=$(security find-identity -v -p codesigning | awk -v team="($TEAM_ID)\"" \
        '!id && /"Developer ID Application: / && index($0, team) { id = $2 } END { print id }')
fi
[ -n "$IDENTITY" ] || fail "No \"Developer ID Application\" certificate of team $TEAM_ID in the keychain.
  Create one in Xcode › Settings › Accounts › Manage Certificates… › + › Developer ID Application."
if [ "$SIGN_ONLY" != 1 ]; then
    xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1 ||
        fail "No notarytool credentials saved as \"$NOTARY_PROFILE\". Save them once with:
  xcrun notarytool store-credentials $NOTARY_PROFILE --apple-id <Apple ID> --team-id $TEAM_ID"
fi

echo "▸ Building Release v${VERSION}…"
xcodegen generate >/dev/null
# The scheme gathers test coverage, and Xcode then instruments plain builds too.
xcodebuild -project OpenCaffeine.xcodeproj -scheme OpenCaffeine -configuration Release \
    -destination 'generic/platform=macOS' ONLY_ACTIVE_ARCH=NO \
    -derivedDataPath "$REPO/.build/release" \
    ENABLE_CODE_COVERAGE=NO CLANG_COVERAGE_MAPPING=NO build >/dev/null
APP="$REPO/.build/release/Build/Products/Release/Open Caffeine.app"
HELPER="$APP/Contents/MacOS/OpenCaffeineHelper"
GUARD="$APP/Contents/MacOS/OpenCaffeineBrightnessGuard"
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
for binary in "$APP/Contents/MacOS/Open Caffeine" "$HELPER" "$GUARD"; do
    # Without a generic destination xcodebuild builds only for this Mac's chip.
    for arch in arm64 x86_64; do
        lipo "$binary" -verify_arch "$arch" || fail "${binary##*/} has no $arch code."
    done
    if nm -m "$binary" | grep __llvm_profile >/dev/null; then
        fail "${binary##*/} still has code-coverage instrumentation."
    fi
done

echo "▸ Signing…"
sign() { codesign --force --timestamp --options runtime --sign "$IDENTITY" "$@"; }
# Inside out, since each signature seals the code inside it. Sparkle ships its
# helpers ad-hoc signed (Autoupdate with an application-identifier entitlement
# that has no provisioning profile behind it, so it is dropped here).
for xpc in "$SPARKLE"/Versions/Current/XPCServices/*.xpc; do
    sign --preserve-metadata=entitlements "$xpc"
done
sign "$SPARKLE/Versions/Current/Autoupdate"
sign "$SPARKLE/Versions/Current/Updater.app"
sign "$SPARKLE"
# The app pins the helper's identifier. The helpers have no entitlements; the app has
# only Location, for profile conditions.
sign --preserve-metadata=identifier "$HELPER"
sign --preserve-metadata=identifier "$GUARD"
sign --entitlements OpenCaffeine/OpenCaffeine.entitlements "$APP"

echo "▸ Checking signatures…"
codesign --verify --deep --strict "$APP"
# Notarization refuses any executable not signed by the team with the hardened
# runtime and a secure timestamp.
while IFS= read -r -d '' file; do
    case "$(file -b "$file")" in Mach-O*) ;; *) continue ;; esac
    where="${file#"$APP/"}"
    info=$(codesign -dvv "$file" 2>&1) || fail "Not signed: $where"
    grep -q "^TeamIdentifier=$TEAM_ID\$" <<<"$info" || fail "Not signed by team $TEAM_ID: $where"
    grep -q '^CodeDirectory .*flags=.*runtime' <<<"$info" || fail "No hardened runtime: $where"
    grep -q '^Timestamp=' <<<"$info" || fail "No secure timestamp: $where"
done < <(find "$APP" -type f -print0)
# The app, the lid-mode helper and the brightness guard only talk to a peer that
# meets this requirement (PeerTrust.requirement(forPeer:)).
peer() { echo "=identifier \"$1\" and anchor apple generic and certificate leaf[subject.OU] = \"$TEAM_ID\""; }
codesign --verify -R "$(peer com.opencaffeine.OpenCaffeine)" "$APP"
codesign --verify -R "$(peer com.opencaffeine.OpenCaffeine.helper)" "$HELPER"
codesign --verify -R "$(peer com.opencaffeine.OpenCaffeine.brightness-guard)" "$GUARD"
for job in LaunchDaemons/com.opencaffeine.OpenCaffeine.helper LaunchAgents/com.opencaffeine.OpenCaffeine.brightness-guard; do
    plutil -lint -s "$APP/Contents/Library/$job.plist"
done
AUTHORITY=$(codesign -dvv "$APP" 2>&1)
AUTHORITY=$(grep -m1 '^Authority=' <<<"$AUTHORITY")

if [ "$SIGN_ONLY" = 1 ]; then
    echo ""
    echo "✓ Signed and checked (${AUTHORITY#Authority=}): $APP"
    echo "  SIGN_ONLY: not notarized, zipped, or added to the appcast."
    exit 0
fi

GEN="$REPO/.build/release/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast"
[ -x "$GEN" ] || fail "Sparkle's generate_appcast is missing at $GEN."
# An update signed with any other key would be refused by every installed copy.
if [[ -n "${SPARKLE_PRIVATE_KEY_FILE:-}" ]]; then
    SPARKLE_KEY_ARGS=(--ed-key-file "$SPARKLE_PRIVATE_KEY_FILE")
else
    SPARKLE_KEY_ARGS=(--account "$SPARKLE_ACCOUNT")
    PUBLIC_KEY=$("$(dirname "$GEN")/generate_keys" --account "$SPARKLE_ACCOUNT" -p) ||
        fail "No Sparkle key for account $SPARKLE_ACCOUNT in the keychain."
    [ "$PUBLIC_KEY" = "$(plutil -extract SUPublicEDKey raw -o - "$APP/Contents/Info.plist")" ] ||
        fail "The Sparkle key of account $SPARKLE_ACCOUNT doesn't match the app's SUPublicEDKey."
fi

echo "▸ Notarizing (usually a few minutes)…"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
ditto -c -k --keepParent "$APP" "$WORK/upload.zip"
xcrun notarytool submit "$WORK/upload.zip" --keychain-profile "$NOTARY_PROFILE" \
    --wait --output-format json >"$WORK/result.json" || true
STATUS=$(plutil -extract status raw -o - "$WORK/result.json" 2>/dev/null || echo "no result")
if [ "$STATUS" != Accepted ]; then
    cat "$WORK/result.json" >&2
    if ID=$(plutil -extract id raw -o - "$WORK/result.json" 2>/dev/null); then
        xcrun notarytool log "$ID" --keychain-profile "$NOTARY_PROFILE" >&2 || true
    fi
    fail "Notarization: $STATUS"
fi
xcrun stapler staple -q "$APP"
spctl --assess --type execute --verbose "$APP"

echo "▸ Zipping app…"
mkdir -p "$DIST"
ZIP="$DIST/Open-Caffeine-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

echo "▸ Generating signed appcast…"
# From a folder with only this zip: next to older ones, generate_appcast would list
# them under this release's URL and add delta updates that are never uploaded.
mkdir "$WORK/appcast"
cp "$ZIP" "$WORK/appcast/"
"$GEN" "${SPARKLE_KEY_ARGS[@]}" --download-url-prefix "$DOWNLOAD_PREFIX" -o "$WORK/appcast/appcast.xml" "$WORK/appcast"
cp "$WORK/appcast/appcast.xml" "$REPO/appcast.xml"


echo ""
echo "✓ Built, notarized, and signed (${AUTHORITY#Authority=}): $ZIP"
echo "  Next:"
echo "  1) Commit project.yml, CHANGELOG.md, and appcast.xml as \"Release v$VERSION\"."
echo "  2) Publish the ZIP and signed appcast to the central distribution repository:"
echo "     gh release create open-caffeine-v$VERSION \"$ZIP\" appcast.xml --repo hwajin-me/homebrew-tap --latest=false --notes-file <notes.md>"
echo "  3) Push main to keep the previous Sparkle feed available to installed versions."
