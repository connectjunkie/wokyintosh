#!/bin/zsh

cd "$(dirname "$0")" || exit 1

ROOT="$PWD"
BUILD_SCRIPT="$ROOT/Build Wokyintosh.command"
APP="$ROOT/build/Wokyintosh.app"
DIST="$ROOT/dist"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Wokyintosh/Info.plist")"
OUT="$DIST/Wokyintosh-$VERSION-macOS.zip"

# Sign and notarize when a Developer ID certificate is available; otherwise
# sign ad-hoc. Save the notarization credentials once with:
#   xcrun notarytool store-credentials wokyintosh-notary
NOTARY_PROFILE="${NOTARY_PROFILE:-wokyintosh-notary}"
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
  | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | sed -n 1p)"
IDENTITY="${IDENTITY:--}"

fail() {
  echo ""
  echo "ERROR: $1"
  echo "No release ZIP was produced."
  echo ""
  echo "Press Return to close this window."
  read
  exit 1
}

# Create dist immediately so its presence does not depend on the build.
mkdir -p "$DIST"

echo ""
echo "Wokyintosh $VERSION — GitHub Release Packager"
echo "========================================="
echo ""
echo "Project:"
echo "$ROOT"
echo ""
echo "Release folder:"
echo "$DIST"
echo ""

if [ ! -x "$BUILD_SCRIPT" ]; then
  chmod +x "$BUILD_SCRIPT" 2>/dev/null
fi

echo "Step 1/2 — Building Wokyintosh…"
echo ""

CODESIGN_IDENTITY="$IDENTITY" "$BUILD_SCRIPT"
BUILD_STATUS=$?

if [ $BUILD_STATUS -ne 0 ]; then
  echo ""
  echo "ERROR: Wokyintosh build failed."
  echo "The dist folder has been created, but no release ZIP was produced."
  echo ""
  echo "Press Return to close this window."
  read
  exit $BUILD_STATUS
fi

if [ ! -d "$APP" ]; then
  echo ""
  echo "ERROR: Build finished, but Wokyintosh.app was not found at:"
  echo "$APP"
  echo ""
  echo "Press Return to close this window."
  read
  exit 1
fi

echo ""
echo "Step 2/2 — Packaging GitHub release…"
echo ""

rm -f "$OUT"

if [ "$IDENTITY" != "-" ]; then
  echo "Notarizing with Apple (usually a few minutes)…"
  UPLOAD="$(mktemp -d)/Wokyintosh.zip"
  /usr/bin/ditto -c -k --keepParent "$APP" "$UPLOAD" || fail "Could not prepare the app for notarization."
  # notarytool can exit 0 for a rejected app, so check the reported status.
  RESULT="$(xcrun notarytool submit "$UPLOAD" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1)"
  echo "$RESULT"
  rm -rf "${UPLOAD:h}"
  echo "$RESULT" | grep -q "status: Accepted" || fail "Apple did not notarize the app."
  xcrun stapler staple "$APP" || fail "Could not attach the notarization ticket."
  /usr/sbin/spctl --assess --type execute --verbose "$APP" || fail "Gatekeeper does not accept the app."
fi

if ! /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT"; then
  echo ""
  echo "ERROR: Could not create the release ZIP."
  echo ""
  echo "Press Return to close this window."
  read
  exit 1
fi

if [ ! -f "$OUT" ]; then
  echo ""
  echo "ERROR: Release ZIP was not created."
  echo ""
  echo "Press Return to close this window."
  read
  exit 1
fi

echo ""
echo "SUCCESS"
echo "======="
echo ""
echo "GitHub Release file:"
echo "$OUT"
echo ""
echo "This is the file to upload to GitHub Releases."
echo ""
if [ "$IDENTITY" = "-" ]; then
  echo "Note: this build is ad-hoc signed and is NOT Apple-notarized."
else
  echo "Signed by: $IDENTITY"
  echo "Notarized by Apple."
fi
echo ""

open "$DIST"

echo "The dist folder has been opened in Finder."
echo ""
echo "Press Return to close this window."
read
