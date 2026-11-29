#!/usr/bin/env bash
# Build a Starling app for iOS and assemble it into a real .app bundle, then
# optionally install and launch it on a simulator.
#
#   build/ios-app.sh [app] [--device] [--run] [--sim NAME] [--no-build]
#
# Default app: TerminalApp. Default target: the iOS simulator, because that is
# the one that needs no signing identity and no provisioning profile — a
# device build is the same tree with `--device` and a real signature.
#
# This is stage.sh's counterpart for iOS and exists for the same reason: an
# iOS app cannot run out of .build under any circumstances. A bare Mach-O is
# not an app there, the loader will only follow @rpath into the bundle, and
# the engine's own asset lookup goes through NSBundle. So the layout below is
# not a packaging step that happens at the end — it is the only arrangement in
# which the thing runs at all.
#
#   Terminal.app/
#     TerminalApp                     the executable (CFBundleExecutable)
#     Info.plist                      identity, min OS, device family
#     flutter_assets/                 found by FLTAssetsPathFromBundle's
#                                     bare-`flutter_assets` fallback
#     FlutterSwift_*.bundle           SwiftPM resource bundles: the terminal's
#                                     DejaVu/Roboto Mono faces reach the engine
#                                     through Bundle.module, which resolves
#                                     inside the main bundle
#     Frameworks/
#       Flutter.framework             the engine, and icudtl.dat with it
#       libswift_bridge.dylib         the Swift bridge, @rpath'd beside it
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
APP="TerminalApp"
MODE="sim"
RUN=0
BUILD=1
SIM="iPhone 16 Pro"

while [ $# -gt 0 ]; do
    case "$1" in
        --device)   MODE="device" ;;
        --run)      RUN=1 ;;
        --no-build) BUILD=0 ;;
        --sim)      SIM="$2"; shift ;;
        -*)         echo "unknown option: $1" >&2; exit 2 ;;
        *)          APP="$1" ;;
    esac
    shift
done

if [ "$MODE" = "device" ]; then
    SDK_NAME="iphoneos"
    TRIPLE="arm64-apple-ios17.0"
    ENGINE_OUT="$REPO/engine/src/out/ios_debug_arm64"
    STARLING_IOS_VALUE="device"
else
    SDK_NAME="iphonesimulator"
    TRIPLE="arm64-apple-ios17.0-simulator"
    ENGINE_OUT="$REPO/engine/src/out/ios_debug_sim_arm64"
    STARLING_IOS_VALUE="1"
fi

SDK_PATH="$(xcrun --sdk "$SDK_NAME" --show-sdk-path)"
if [ ! -f "$ENGINE_OUT/Flutter.framework/Flutter" ]; then
    echo "error: no iOS engine at $ENGINE_OUT" >&2
    echo "       build it in the engine repo:" >&2
    echo "         ./flutter/tools/gn --ios ${MODE:+--simulator --simulator-cpu arm64}" >&2
    echo "         ninja -C out/$(basename "$ENGINE_OUT") \\" >&2
    echo "             flutter/shell/platform/darwin/ios:universal_flutter_framework \\" >&2
    echo "             flutter/lib/ui/swift:swift_bridge" >&2
    exit 1
fi

PKG="$REPO/apps/$APP"
[ -d "$PKG" ] || { echo "error: no app package at $PKG" >&2; exit 1; }

if [ "$BUILD" = 1 ]; then
    echo "==> building $APP for $SDK_NAME"
    STARLING_IOS="$STARLING_IOS_VALUE" \
        swift build -c release --package-path "$PKG" \
            --triple "$TRIPLE" --sdk "$SDK_PATH"
fi

BUILT="$PKG/.build/$(basename "$TRIPLE" | sed 's/^arm64-apple-ios[0-9.]*/arm64-apple-ios/')/release"
# SwiftPM names the directory after the triple with the version stripped:
# arm64-apple-ios-simulator, or arm64-apple-ios for a device.
[ -d "$BUILT" ] || BUILT="$PKG/.build/arm64-apple-ios-simulator/release"
[ -f "$BUILT/$APP" ] || { echo "error: no $APP binary under $BUILT" >&2; exit 1; }

# The bundle name drops the "App" suffix the SwiftPM target carries, so the
# home screen reads "Terminal" the way every other Starling surface names it.
NAME="${APP%App}"
OUT="$REPO/.stage-ios/$NAME.app"
rm -rf "$OUT"
mkdir -p "$OUT/Frameworks"

cp "$BUILT/$APP" "$OUT/$APP"
for b in "$BUILT"/*.bundle; do
    [ -e "$b" ] && cp -R "$b" "$OUT/"
done
cp -R "$REPO/sdk/Resources/flutter_assets" "$OUT/flutter_assets"
cp -R "$ENGINE_OUT/Flutter.framework" "$OUT/Frameworks/Flutter.framework"
cp "$ENGINE_OUT/libswift_bridge.dylib" "$OUT/Frameworks/libswift_bridge.dylib"

# UIRequiredDeviceCapabilities is deliberately absent: the simulator is not
# arm64e and listing arm64 there has rejected simulator installs before.
# UILaunchScreen (empty dict) is required from iOS 14 — without it the app
# launches into a letterboxed 320x480 canvas on a modern screen, which reads
# as "the terminal renders tiny" rather than "the bundle is missing a key".
# The document app is "Writer" to the user, as on macOS (build/macos-app.sh).
case "$NAME" in
  OfficeApp) DISPLAY_NAME="${STARLING_APP_DISPLAY_NAME:-Writer}" ;;
  *) DISPLAY_NAME="${STARLING_APP_DISPLAY_NAME:-$NAME}" ;;
esac
# The Office app is a document app: it appears in Files' "Open in…" and as a
# default handler, opens documents where they live (iCloud Drive, other
# providers), and its Documents folder shows in Files. Types are declared by
# UTI — the three OOXML ones are system-defined — so no exported types needed.
DOCUMENT_KEYS=""
# ($NAME has lost its "App" suffix by here, so test $APP: comparing $NAME to "OfficeApp"
# was never true, and the document types, file sharing and the iPad orientations
# - all four are what make iPadOS offer Split View and Stage Manager - were never written.)
if [ "$APP" = "OfficeApp" ]; then
  doctype() { # name, role, UTIs...
    local n="$1"; shift
    printf '    <dict><key>CFBundleTypeName</key><string>%s</string><key>CFBundleTypeRole</key><string>Editor</string><key>LSHandlerRank</key><string>Alternate</string><key>LSItemContentTypes</key><array>' "$n"
    for u in "$@"; do printf '<string>%s</string>' "$u"; done
    printf '</array></dict>\n'
  }
  DOCUMENT_KEYS="  <key>CFBundleDocumentTypes</key>
  <array>
$(doctype "Word Document" org.openxmlformats.wordprocessingml.document public.rtf public.plain-text)$(doctype "PowerPoint Presentation" org.openxmlformats.presentationml.presentation)$(doctype "Excel Workbook" org.openxmlformats.spreadsheetml.sheet public.comma-separated-values-text public.tab-separated-values-text)  </array>
  <key>LSSupportsOpeningDocumentsInPlace</key> <true/>
  <key>UIFileSharingEnabled</key>              <true/>
  <key>UISupportsDocumentBrowser</key>         <true/>
  <key>NSCameraUsageDescription</key>          <string>Take a photo to insert as a picture.</string>
  <key>UISupportedInterfaceOrientations~ipad</key>
  <array>
    <string>UIInterfaceOrientationPortrait</string>
    <string>UIInterfaceOrientationPortraitUpsideDown</string>
    <string>UIInterfaceOrientationLandscapeLeft</string>
    <string>UIInterfaceOrientationLandscapeRight</string>
  </array>
"
fi
# More than one window only for an app that serves them (see the manifest below).
MULTI_SCENES=false
[ "$NAME" = Office ] && MULTI_SCENES=true
case "${STARLING_IOS_MULTI_SCENES:-}" in 1) MULTI_SCENES=true ;; 0) MULTI_SCENES=false ;; esac
cat > "$OUT/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>        <string>en</string>
  <key>CFBundleExecutable</key>               <string>$APP</string>
  <key>CFBundleIdentifier</key>               <string>build.starling.$(echo "$NAME" | tr '[:upper:]' '[:lower:]')</string>
  <key>CFBundleInfoDictionaryVersion</key>    <string>6.0</string>
  <key>CFBundleName</key>                     <string>$DISPLAY_NAME</string>
  <key>CFBundleDisplayName</key>              <string>$DISPLAY_NAME</string>
  <key>CFBundlePackageType</key>              <string>APPL</string>
  <key>CFBundleShortVersionString</key>       <string>0.1</string>
  <key>CFBundleVersion</key>                  <string>1</string>
  <key>LSRequiresIPhoneOS</key>               <true/>
  <key>MinimumOSVersion</key>                 <string>17.0</string>
  <key>UILaunchScreen</key>                   <dict/>
  <key>UIDeviceFamily</key>                   <array><integer>1</integer><integer>2</integer></array>
  <key>UISupportedInterfaceOrientations</key>
  <array>
    <string>UIInterfaceOrientationPortrait</string>
    <string>UIInterfaceOrientationLandscapeLeft</string>
    <string>UIInterfaceOrientationLandscapeRight</string>
  </array>
  <key>NSUserActivityTypes</key>
  <array><string>build.starling.new-window</string></array>
  <key>CFBundleSupportedPlatforms</key>       <array><string>$( [ "$MODE" = device ] && echo iPhoneOS || echo iPhoneSimulator )</string></array>
  <!-- The window comes from a scene (FlUIKitSceneDelegate). One scene only unless the app can serve more
       than one window: with this on, the system itself offers "new window" and a scene the app cannot serve
       is an empty window. OfficeApp serves them (one tree per window, docs/plans/ipad-multi-window.md);
       STARLING_IOS_MULTI_SCENES=0|1 overrides. -->
  <key>UIApplicationSceneManifest</key>
  <dict>
    <key>UIApplicationSupportsMultipleScenes</key> <$MULTI_SCENES/>
    <key>UISceneConfigurations</key>
    <dict>
      <key>UIWindowSceneSessionRoleApplication</key>
      <array>
        <dict>
          <key>UISceneConfigurationName</key>     <string>Default</string>
          <key>UISceneDelegateClassName</key>     <string>FlUIKitSceneDelegate</string>
        </dict>
      </array>
    </dict>
  </dict>
$DOCUMENT_KEYS</dict>
</plist>
PLIST

# Ad-hoc is enough for the simulator, which checks that a signature exists and
# not who made it. A device build needs a real identity: pass one in
# $STARLING_IOS_IDENTITY along with a provisioning profile in the bundle.
IDENTITY="${STARLING_IOS_IDENTITY:--}"
codesign --force --sign "$IDENTITY" --timestamp=none \
    "$OUT/Frameworks/libswift_bridge.dylib" >/dev/null 2>&1 || true
codesign --force --sign "$IDENTITY" --timestamp=none \
    "$OUT/Frameworks/Flutter.framework" >/dev/null 2>&1 || true
codesign --force --sign "$IDENTITY" --timestamp=none "$OUT"

echo "==> $OUT"

[ "$RUN" = 1 ] || exit 0
[ "$MODE" = "sim" ] || { echo "--run drives a simulator only" >&2; exit 2; }

BUNDLE_ID="build.starling.$(echo "$NAME" | tr '[:upper:]' '[:lower:]')"
DEV="$(xcrun simctl list devices available | grep -m1 "$SIM (" | sed 's/.*(\([A-F0-9-]*\)).*/\1/')"
[ -n "$DEV" ] || { echo "error: no available simulator matching '$SIM'" >&2; exit 1; }

xcrun simctl boot "$DEV" 2>/dev/null || true
xcrun simctl bootstatus "$DEV" -b >/dev/null 2>&1 || true
open -a Simulator --args -CurrentDeviceUDID "$DEV" 2>/dev/null || true
xcrun simctl install "$DEV" "$OUT"
# SIMCTL_CHILD_* is how an env var reaches the app rather than simctl itself,
# which is how the terminal is pointed at a daemon (STARLING_TERMD_HOST/PORT).
xcrun simctl launch --console-pty "$DEV" "$BUNDLE_ID"
