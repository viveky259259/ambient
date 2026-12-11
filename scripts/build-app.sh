#!/bin/zsh
# Builds build/Ambient.app.
#
#   scripts/build-app.sh                 release build for this Mac, ad-hoc signed
#   scripts/build-app.sh --universal     arm64 + x86_64
#   scripts/build-app.sh --sign "Developer ID Application: Name (TEAMID)"
#   scripts/build-app.sh --run           build, then (re)launch the app
set -euo pipefail
cd "$(dirname "$0")/.."

UNIVERSAL=0 RUN=0 SIGN_ID="${AMBIENT_SIGN_ID:--}"
while (( $# )); do
  case "$1" in
    --universal) UNIVERSAL=1 ;;
    --run) RUN=1 ;;
    --sign) SIGN_ID="$2"; shift ;;
    *) echo "Unknown option: $1" >&2; exit 64 ;;
  esac
  shift
done

VERSION=$(sed -n 's/.*current = "\(.*\)".*/\1/p' Sources/AmbientBase/Version.swift)
BUILD_NUMBER=${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}

ARCH_FLAGS=()
(( UNIVERSAL )) && ARCH_FLAGS=(--arch arm64 --arch x86_64)
# Local ad-hoc builds are dev builds: they include developer tools such as Settings › Performance.
# Developer ID–signed release builds leave them out.
DEV_FLAGS=()
[[ $SIGN_ID == "-" ]] && DEV_FLAGS=(-Xswiftc -DAMBIENT_DEV)
swift build -c release "${ARCH_FLAGS[@]}" "${DEV_FLAGS[@]}" --product AmbientApp
swift build -c release "${ARCH_FLAGS[@]}" "${DEV_FLAGS[@]}" --product ambient
swift build -c release "${ARCH_FLAGS[@]}" "${DEV_FLAGS[@]}" --product AmbientShare
# Where SwiftPM puts products differs between single- and multi-arch builds and between versions.
BIN=$(swift build -c release "${ARCH_FLAGS[@]}" "${DEV_FLAGS[@]}" --show-bin-path)

# The Ambient speaker: its driver (tested, built and signed by its own script), which Settings installs, and the
# stream that plays it on another Mac, which runs as a helper and copies itself there. Each is built again only when
# what it's built from changed.
scripts/build-speaker.sh --sign "$SIGN_ID" --if-needed
SPEAKER_ARCHS=(arm64)
(( UNIVERSAL )) && SPEAKER_ARCHS=(arm64 x86_64)
SPEAKER_SLICES=()
for arch in $SPEAKER_ARCHS; do
  if [[ ! "build/ambient-speaker-$arch" -nt scripts/speaker-pipe.swift ]]; then
    xcrun swiftc -O -swift-version 5 -target "$arch-apple-macos14" -o "build/ambient-speaker-$arch" scripts/speaker-pipe.swift
  fi
  SPEAKER_SLICES+=("build/ambient-speaker-$arch")
done
lipo -create "${SPEAKER_SLICES[@]}" -output build/ambient-speaker

# The phone relay (phone/relay, Dart), which Ambient runs on 127.0.0.1 and publishes over Tailscale. Dart can't build
# for Intel from Apple silicon, so it's arm64 only: on an Intel Mac, Settings › Agents › Phone says so. Built again
# only when its sources changed.
if command -v dart >/dev/null; then
  if [[ ! -f build/ambient-relay || -n "$(find phone/relay/bin phone/relay/lib phone/relay/pubspec.yaml -newer build/ambient-relay 2>/dev/null)" ]]; then
    (cd phone/relay && dart pub get >/dev/null && dart compile exe bin/relay.dart -o ../../build/ambient-relay)
  fi
else
  echo "dart isn't installed: building without the phone relay" >&2
  rm -f build/ambient-relay
fi

# Ambient Review for the web (phone/app), which the relay serves at https://<mac>.<tailnet>.ts.net/ambient/ so a phone's
# camera opens it from the pairing code. Built again only when its sources changed.
WEB=build/phone-web
if command -v flutter >/dev/null; then
  if [[ ! -f $WEB/index.html || -n "$(find phone/app/lib phone/app/web phone/app/pubspec.yaml -newer $WEB/index.html 2>/dev/null)" ]]; then
    (cd phone/app && flutter build web --release --base-href /ambient/ >/dev/null)
    # The renderer (canvaskit, 36 MB) comes from Google's CDN, like any Flutter web app's, so it's left out.
    rm -rf "$WEB" && rsync -a --exclude canvaskit phone/app/build/web/ "$WEB/"
    touch "$WEB/index.html"
  fi
else
  echo "flutter isn't installed: building without the phone web app" >&2
  rm -rf "$WEB"
fi

# Assemble and sign in a staging folder, then swap it in. build/Ambient.app may be running, and its
# CLI is what agent hooks execute (~/.ambient/bin/ambient); signing code while it executes fails
# with "Input/output error", so in-use files are never written — they're replaced.
DEST=build/Ambient.app
APP=build/.stage/Ambient.app
rm -rf build/.stage
SHARE=$APP/Contents/PlugIns/AmbientShare.appex
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources" "$APP/Contents/PlugIns" \
  "$SHARE/Contents/MacOS" "$SHARE/Contents/Resources"
cp "$BIN/AmbientApp" "$APP/Contents/MacOS/Ambient"
cp "$BIN/ambient" "$APP/Contents/Helpers/ambient"
cp build/ambient-speaker "$APP/Contents/Helpers/ambient-speaker"
[[ -f build/ambient-relay ]] && cp build/ambient-relay "$APP/Contents/Helpers/ambient-relay"
[[ -f $WEB/index.html ]] && cp -R "$WEB" "$APP/Contents/Resources/phone-web"
cp -R build/AmbientSpeaker.driver "$APP/Contents/PlugIns/"
cp Resources/Info.plist "$APP/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$APP/Contents/Info.plist"
cp LICENSE "$APP/Contents/Resources/LICENSE" 2>/dev/null || true
# Ambient in the Share menu: an app extension, which macOS finds in PlugIns and runs sandboxed.
cp "$BIN/AmbientShare" "$SHARE/Contents/MacOS/AmbientShare"
cp Resources/AmbientShare-Info.plist "$SHARE/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$SHARE/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$SHARE/Contents/Info.plist"
# macOS keeps one registration per extension id, and the app turns its extension on and off by id. A dev build with the
# release id would take the installed app's place in the Share menu, so it gets an id and a name of its own.
if [[ $SIGN_ID == "-" ]]; then
  plutil -replace CFBundleIdentifier -string com.viveky259259.Ambient.share.dev "$SHARE/Contents/Info.plist"
  plutil -replace CFBundleDisplayName -string "Ambient Dev" "$SHARE/Contents/Info.plist"
fi
# Copied to remote machines over the user's own transport; sealed by the app's signature, never downloaded.
cp Resources/ambient-remote "$APP/Contents/Resources/ambient-remote"
chmod 755 "$APP/Contents/Resources/ambient-remote"

# The icon is drawn by code; re-render only when the script changes.
ICNS=build/AppIcon.icns
if [[ ! -f $ICNS || scripts/make-icon.swift -nt $ICNS ]]; then
  ICONSET=build/AppIcon.iconset
  rm -rf "$ICONSET" && mkdir -p "$ICONSET"
  swift scripts/make-icon.swift build/icon-1024.png
  for pt in 16 32 128 256 512; do
    sips -z $pt $pt build/icon-1024.png --out "$ICONSET/icon_${pt}x${pt}.png" >/dev/null
    sips -z $((pt * 2)) $((pt * 2)) build/icon-1024.png --out "$ICONSET/icon_${pt}x${pt}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$ICNS"
fi
cp "$ICNS" "$APP/Contents/Resources/AppIcon.icns"
cp "$ICNS" "$SHARE/Contents/Resources/AppIcon.icns"

# Sign inside-out: the helpers and the Share extension, then the app (the driver is signed already). Hardened runtime
# and a timestamp for real identities.
SIGN_FLAGS=(--force --sign "$SIGN_ID")
if [[ $SIGN_ID != "-" ]]; then SIGN_FLAGS+=(--options runtime --timestamp); fi
codesign "${SIGN_FLAGS[@]}" --identifier com.viveky259259.Ambient.cli "$APP/Contents/Helpers/ambient"
codesign "${SIGN_FLAGS[@]}" --identifier com.viveky259259.Ambient.speaker-stream \
  --entitlements Resources/AmbientSpeaker.entitlements "$APP/Contents/Helpers/ambient-speaker"
if [[ -f "$APP/Contents/Helpers/ambient-relay" ]]; then
  codesign "${SIGN_FLAGS[@]}" --identifier com.viveky259259.Ambient.relay \
    --entitlements Resources/AmbientRelay.entitlements "$APP/Contents/Helpers/ambient-relay"
fi
codesign "${SIGN_FLAGS[@]}" --entitlements Resources/AmbientShare.entitlements "$SHARE"
codesign "${SIGN_FLAGS[@]}" --entitlements Resources/Ambient.entitlements "$APP"
codesign --verify --strict "$APP"
rm -rf "$DEST"
mv "$APP" "$DEST"
rmdir build/.stage
APP=$DEST
echo "Built $APP ($VERSION build $BUILD_NUMBER, signed: $SIGN_ID)"

if (( RUN )); then
  pkill -x Ambient 2>/dev/null && sleep 0.5 || true
  open "$APP"
fi
