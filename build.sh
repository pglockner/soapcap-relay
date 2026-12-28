#!/usr/bin/env bash
# Builds build/Soapcap Relay.app.
# Signs ad hoc by default. Set RELAY_SIGN_IDENTITY to a stable local code
# signing identity to keep macOS privacy grants across rebuilds, or to a
# Developer ID Application identity for a build to hand to notarize.sh.
# RELAY_BUNDLE_ID and RELAY_OUT give a build its own identifier and
# folder, so that one signed another way can sit beside the usual one: its
# permissions, settings, model and transcripts are its own.
# RELAY_TEST_SESSIONS=1 makes a trial build, with a Test menu of made-up
# sessions.
set -eu
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cd "$here"

# Marketing version from VERSION; build number is the commit count, so it
# rises with every commit (CFBundleVersion must only ever increase).
version=$(tr -d '[:space:]' < VERSION)
build=$(git rev-list --count HEAD 2>/dev/null || echo 1)

swift build -c release
identity="${RELAY_SIGN_IDENTITY:--}"
id="${RELAY_BUNDLE_ID:-com.jukenzie.soapcap-relay}"
app="${RELAY_OUT:-$here/build}/Soapcap Relay.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Assets/relay.icns "$app/Contents/Resources/relay.icns"
# The formats' instructions are data files; the app reads them from its Resources.
cp -R Sources/SoapcapNote/Resources/prompts "$app/Contents/Resources/prompts"
# The app has a Test menu when these are there.
if [ "${RELAY_TEST_SESSIONS:-}" = 1 ]; then
  mkdir "$app/Contents/Resources/test-sessions"
  cp Tests/RelayTests/Fixtures/sessions/*.txt Assets/test-sessions/*.txt "$app/Contents/Resources/test-sessions/"
fi
bin=$(swift build -c release --show-bin-path)
cp "$bin/Soapcap" "$app/Contents/MacOS/Soapcap Relay"
# Resource bundles of the packages the app links (one holds the Metal library
# the de-identification model runs on). They are looked up in Resources.
for bundle in "$bin"/*.bundle; do
  case "$(basename "$bundle")" in soapcap-relay_SoapcapNote.bundle) continue ;; esac  # its files are copied above
  [ -f "$bundle/Contents/Info.plist" ] && cp -R "$bundle" "$app/Contents/Resources/"
done
# Without the Metal library the app quits the first time it de-identifies,
# so a build that lacks it is not worth producing.
if [ ! -f "$app/Contents/Resources/mlx-swift_Cmlx.bundle/Contents/Resources/default.metallib" ]; then
  echo "build.sh: the Metal library (mlx-swift_Cmlx.bundle) is missing from $bin" >&2
  exit 1
fi
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Soapcap Relay</string>
  <key>CFBundleIdentifier</key><string>$id</string>
  <key>CFBundleExecutable</key><string>Soapcap Relay</string>
  <key>CFBundleIconFile</key><string>relay</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$build</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key>
  <string>Soapcap Relay transcribes your microphone on-device during a session.</string>
  <key>NSAudioCaptureUsageDescription</key>
  <string>Soapcap Relay transcribes what this Mac plays, the other side of a call, on-device during a session.</string>
</dict></plist>
PLIST
# Every build runs under the hardened runtime, as a notarized one must, so
# that what it forbids shows up here first. The microphone needs the
# entitlement; hearing the Mac's audio needs none. Apple's timestamp is only
# wanted on a build for release.
case "$identity" in "Developer ID Application"*) stamp=--timestamp ;; *) stamp=--timestamp=none ;; esac
codesign --force --options runtime $stamp --sign "$identity" --identifier "$id" \
  --entitlements Assets/Soapcap.entitlements "$app"
echo "Built $app"
echo "Run: open \"$app\""
