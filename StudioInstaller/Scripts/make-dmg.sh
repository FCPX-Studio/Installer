#!/bin/bash
# Packages a notarized installer app into a signed, notarized and stapled DMG.
#
# Usage:
#   Scripts/make-dmg.sh "Depth Studio"         → Releases/Depth Studio Installer.app
#   Scripts/make-dmg.sh Quiet                 → Releases/Quiet Installer.app
#   Scripts/make-dmg.sh path/to/Some.app       → that app
#
# Releases is "FCPX Studio Installer/Releases", where Xcode's Distribute App exports the app.
# The DMG is written next to the app, named from the embedded Product.json and the app version,
# e.g. "Releases/Depth Studio 1.0.dmg".
#
# One-time setup (stores the notarization credentials in the keychain):
#   xcrun notarytool store-credentials "FCPXStudioNotary" \
#       --apple-id "you@example.com" --team-id "7PZAH8AHT4"
#   (asks for an app-specific password created at https://account.apple.com)
#
# Optional environment overrides:
#   NOTARY_PROFILE  keychain profile name (default: FCPXStudioNotary)
#   SIGN_IDENTITY   signing identity (default: first "Developer ID Application" in the keychain)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
RELEASES_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)/Releases"
NOTARY_PROFILE="${NOTARY_PROFILE:-FCPXStudioNotary}"

fail() { echo "error: $*" >&2; exit 1; }
step() { echo; echo "==> $*"; }

[ $# -eq 1 ] || fail "usage: $(basename "$0") <product name | path/to/Installer.app>"
case "${1%/}" in
    *.app) APP="${1%/}" ;;
    *) APP="${RELEASES_DIR}/$1 Installer.app" ;;
esac

# --- Preflight checks -------------------------------------------------------------------------

[ -d "${APP}" ] || fail "installer not found at ${APP}"

step "Checking ${APP}"
codesign --verify --deep --strict "${APP}" || fail "the installer signature is invalid"
xcrun stapler validate "${APP}" >/dev/null 2>&1 \
    || fail "the installer is not notarized. Export it from Xcode with Distribute App > Direct Distribution first"

if [ -z "${SIGN_IDENTITY:-}" ]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning \
        | grep "Developer ID Application" | head -n 1 | awk '{print $2}')"
fi
[ -n "${SIGN_IDENTITY}" ] || fail "no \"Developer ID Application\" certificate found in the keychain"

xcrun notarytool history --keychain-profile "${NOTARY_PROFILE}" >/dev/null 2>&1 \
    || fail "notarization profile \"${NOTARY_PROFILE}\" not found. Run the one-time setup described at the top of this script"

# Product name comes from the manifest embedded in the installer, the version from its Info.plist.
MANIFEST="${APP}/Contents/Resources/Product.json"
PRODUCT_NAME="$(plutil -extract displayName raw -o - "${MANIFEST}" 2>/dev/null || true)"
[ -n "${PRODUCT_NAME}" ] || PRODUCT_NAME="$(basename "${APP}" .app)"
VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "${APP}/Contents/Info.plist")"

VOLUME_NAME="${PRODUCT_NAME} ${VERSION}"
OUTPUT_DIR="$(dirname "${APP}")"
DMG="${OUTPUT_DIR}/${VOLUME_NAME}.dmg"
echo "Product: ${PRODUCT_NAME} ${VERSION}"
echo "DMG:     ${DMG}"

# --- Build the DMG ----------------------------------------------------------------------------

STAGING="$(mktemp -d)"
trap 'rm -rf "${STAGING}"' EXIT

step "Creating disk image"
# Renaming the bundle folder does not affect its signature. ditto preserves the stapled ticket.
ditto "${APP}" "${STAGING}/${PRODUCT_NAME} Installer.app"
rm -f "${DMG}"
hdiutil create -volname "${VOLUME_NAME}" -srcfolder "${STAGING}" \
    -fs HFS+ -format UDZO -imagekey zlib-level=9 -ov "${DMG}" >/dev/null

step "Signing disk image"
codesign --sign "${SIGN_IDENTITY}" --timestamp "${DMG}"

# --- Notarize and staple ----------------------------------------------------------------------

step "Notarizing (usually a few minutes)"
RESULT="${STAGING}/notary.json"
xcrun notarytool submit "${DMG}" --keychain-profile "${NOTARY_PROFILE}" --wait \
    --output-format json > "${RESULT}" || true
STATUS="$(plutil -extract status raw -o - "${RESULT}" 2>/dev/null || echo "Unknown")"
SUBMISSION_ID="$(plutil -extract id raw -o - "${RESULT}" 2>/dev/null || echo "")"
echo "Status: ${STATUS}"

if [ "${STATUS}" != "Accepted" ]; then
    if [ -n "${SUBMISSION_ID}" ]; then
        echo "Notarization log:" >&2
        xcrun notarytool log "${SUBMISSION_ID}" --keychain-profile "${NOTARY_PROFILE}" >&2 || true
    else
        cat "${RESULT}" >&2
    fi
    fail "notarization failed"
fi

step "Stapling ticket"
xcrun stapler staple "${DMG}"

step "Verifying"
spctl --assess --type open --context context:primary-signature --verbose "${DMG}"

echo
echo "Done: ${DMG}"
echo "SHA-256: $(shasum -a 256 "${DMG}" | awk '{print $1}')"
