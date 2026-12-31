#!/bin/bash
# Builds build/DonutDock.app.
#   --install  also copies it to /Applications and opens it
#   --release  makes a universal, Developer ID signed zip for sharing. Set NOTARY_PROFILE to a
#              profile saved with `xcrun notarytool store-credentials` to notarize it too.
set -euo pipefail
cd "$(dirname "$0")"

# Swift would record the oldest macOS we support as the one the app was made for, and then macOS gives it the looks of that time.
MACOS="$(plutil -extract LSMinimumSystemVersion raw Support/Info.plist)"
# -S leaves out the debug notes, which name the folders on the Mac it was built on.
FLAGS=(-c release -Xlinker -S -Xlinker -platform_version -Xlinker macos -Xlinker "$MACOS" -Xlinker "$(xcrun --sdk macosx --show-sdk-version)")
CERT='Apple Development|Developer ID Application'
TIMESTAMP=--timestamp=none
if [[ "${1:-}" == "--release" ]]; then
  FLAGS+=(--arch arm64 --arch x86_64)
  CERT='Developer ID Application'
  TIMESTAMP=--timestamp
fi

swift build "${FLAGS[@]}"
APP=build/DonutDock.app
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build "${FLAGS[@]}" --show-bin-path)/DonutDock" "$APP/Contents/MacOS/"
cp Support/Info.plist "$APP/Contents/"
cp -R Support/Languages/*.lproj "$APP/Contents/Resources/"

# A glass icon for macOS 26 and later, and a plain one for macOS 15.
xcrun actool "$PWD/Support/AppIcon.icon" --compile "$PWD/$APP/Contents/Resources" --app-icon AppIcon --platform macosx \
  --minimum-deployment-target "$MACOS" --output-partial-info-plist "$PWD/build/icon.plist" >/dev/null

# Without a certificate, "-" (ad-hoc) also works.
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -v cert="$CERT" '$0 ~ cert {print $2; exit}')}"
if [[ "${1:-}" == "--release" && -z "$IDENTITY" ]]; then
  echo "A release needs a Developer ID Application certificate." >&2
  exit 1
fi
codesign --force --options runtime --entitlements Support/DonutDock.entitlements "$TIMESTAMP" --sign "${IDENTITY:--}" "$APP"
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  osascript -e 'quit app id "app.donutdock.DonutDock"' 2>/dev/null || true
  sleep 1
  rm -rf /Applications/DonutDock.app
  cp -R "$APP" /Applications/
  open /Applications/DonutDock.app
fi

if [[ "${1:-}" == "--release" ]]; then
  # Installed copies refuse an update signed by anyone else, so never let one out.
  TEAM="$(sed -n 's/.*subject\.OU\] = "\(.*\)".*/\1/p' Sources/DonutDock/Updater.swift)"
  codesign --verify --strict -R="anchor apple generic and certificate leaf[subject.OU] = \"$TEAM\"" "$APP"

  ZIP="build/DonutDock-$(plutil -extract CFBundleShortVersionString raw Support/Info.plist).zip"
  ditto -c -k --keepParent "$APP" "$ZIP"
  if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$APP"
    ditto -c -k --keepParent "$APP" "$ZIP"
  else
    echo "Not notarized: macOS will block the first launch on other Macs."
  fi
  echo "Built $ZIP"
fi
