#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
CONFIG="${CONFIGURATION:-release}"
ARCH="$("$ROOT/scripts/target-arch.sh")"
SIGN_COMMAND=(python3 "$ROOT/scripts/sign.py")
BUILD="$ROOT/.build/$ARCH"
mkdir -p "$BUILD/module-cache" "$ROOT/.build/cache"
export CLANG_MODULE_CACHE_PATH="$BUILD/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$BUILD/module-cache"
ENGINE="$ROOT/Vendor/7zip/$ARCH/7zz"
if [[ ! -x "$ENGINE" ]]; then
  ARCH="$ARCH" ./scripts/build-7zip.sh
fi
[[ "$(lipo -archs "$ENGINE")" == "$ARCH" ]] || { echo "Incorrect architecture: $ENGINE" >&2; exit 1; }
SDK="$(xcrun --sdk macosx --show-sdk-path)"
SWIFT_BUILD=(swift build --disable-sandbox --cache-path "$ROOT/.build/cache" --scratch-path "$BUILD" --configuration "$CONFIG" --arch "$ARCH")
"${SWIFT_BUILD[@]}"
BIN="$("${SWIFT_BUILD[@]}" --show-bin-path)"
APP="$ROOT/dist/$ARCH/iTools.app"
DEV_BUILD=""
if [[ "${1:-}" == "--local-stage" ]]; then
  [[ -z "${ITOOLS_RELEASE_STAGE:-}" && "${3:-}" =~ ^[0-9]+$ ]] || exit 2
  APP="${2:?Missing staging directory}/iTools.app"
  [[ ! -e "$APP" ]] || { echo "Local staging directory is not empty" >&2; exit 1; }
  DEV_BUILD="$3"
elif [[ -n "${ITOOLS_RELEASE_STAGE:-}" ]]; then
  APP="$ITOOLS_RELEASE_STAGE/iTools.app"
  [[ ! -e "$APP" ]] || { echo "Release staging directory is not empty" >&2; exit 1; }
elif [[ -e "$APP" ]]; then
  rm -rf "$APP"
fi
if [[ -z "${ITOOLS_RELEASE_STAGE:-}" ]]; then
  DEV_SOURCE="源码包"
  DEV_VERSION=0.0.0
  if [[ "$(git rev-parse --show-toplevel 2>/dev/null || true)" == "$ROOT" ]] && revision="$(git rev-parse --short HEAD 2>/dev/null)"; then
    DEV_SOURCE="$revision"
    tag="$(git describe --tags --exact-match --match 'v[0-9]*' 2>/dev/null || true)"
    if [[ -n "$(git status --porcelain)" ]]; then
      DEV_SOURCE="$revision · 有改动"
    elif [[ "$tag" =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
      DEV_SOURCE="$tag · $revision"
      DEV_VERSION="${tag#v}"
    fi
  fi
fi
copy_info() {
  cp "$1" "$2"
  if [[ -n "${ITOOLS_RELEASE_STAGE:-}" ]]; then
    plutil -replace CFBundleShortVersionString -string "${ITOOLS_RELEASE_VERSION:?}" "$2"
    plutil -replace CFBundleVersion -string "${ITOOLS_RELEASE_BUILD:?}" "$2"
  else
    plutil -replace CFBundleShortVersionString -string "$DEV_VERSION" "$2"
    if [[ -n "$DEV_BUILD" ]]; then plutil -replace CFBundleVersion -string "$DEV_BUILD" "$2"; fi
    plutil -insert IToolsDevelopmentSource -string "$DEV_SOURCE" "$2"
  fi
}
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/PlugIns/IToolsFinder.appex/Contents/MacOS"
copy_info Resources/Info.plist "$APP/Contents/Info.plist"
copy_info Extensions/FinderSync/Info.plist "$APP/Contents/PlugIns/IToolsFinder.appex/Contents/Info.plist"
cp "$BIN/ITools" "$APP/Contents/MacOS/ITools"
EXTENSION="$APP/Contents/PlugIns/IToolsFinder.appex/Contents/MacOS/IToolsFinder"
xcrun swiftc -swift-version 5 -O -whole-module-optimization -sdk "$SDK" \
  -target "$ARCH-apple-macosx12.0" -module-name IToolsFinder \
  -application-extension -parse-as-library -emit-executable -Xlinker -e -Xlinker _NSExtensionMain \
  -framework AppKit -framework FinderSync Extensions/FinderSync/FinderSync.swift Sources/IToolsCore/FinderActions.swift Sources/IToolsCore/FinderBridge.swift Sources/IToolsCore/FinderLaunchEvent.swift Sources/IToolsCore/FinderMenuLayout.swift Sources/IToolsCore/FinderMenuBuilder.swift -o "$EXTENSION"
xcrun swift scripts/make-icon.swift "$BUILD/AppIcon.iconset"
iconutil -c icns "$BUILD/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
cp Resources/MenuBarTemplate.svg "$APP/Contents/Resources/"
FINDER_RESOURCES="$APP/Contents/PlugIns/IToolsFinder.appex/Contents/Resources"
mkdir -p "$FINDER_RESOURCES"
cp "$APP/Contents/Resources/AppIcon.icns" Resources/MenuBarTemplate.svg "$FINDER_RESOURCES/"
mkdir -p "$APP/Contents/Helpers" "$APP/Contents/Resources/ThirdParty/7zip"
cp "$ENGINE" "$APP/Contents/Helpers/7zz"
cp Vendor/7zip/License.txt Vendor/7zip/COPYING.LGPL.txt Vendor/7zip/7z2603-src.tar.xz Vendor/7zip/PROVENANCE.md "$APP/Contents/Resources/ThirdParty/7zip/"
"${SIGN_COMMAND[@]}" "$APP/Contents/Helpers/7zz"
WORKER="$APP/Contents/Helpers/iTools Finder Actions.app"
mkdir -p "$WORKER/Contents/MacOS" "$WORKER/Contents/Resources"
cp "$APP/Contents/MacOS/ITools" "$WORKER/Contents/MacOS/IToolsFinderActions"
copy_info Resources/FinderActions-Info.plist "$WORKER/Contents/Info.plist"
cp "$APP/Contents/Resources/AppIcon.icns" "$WORKER/Contents/Resources/AppIcon.icns"
"${SIGN_COMMAND[@]}" "$WORKER"
LOGIN_APP="$APP/Contents/Library/LoginItems/iTools Login.app"
mkdir -p "$LOGIN_APP/Contents/MacOS" "$LOGIN_APP/Contents/Resources"
xcrun swiftc -swift-version 5 -O -whole-module-optimization -sdk "$SDK" \
  -target "$ARCH-apple-macosx12.0" -module-name IToolsLogin \
  -framework AppKit Helpers/LoginItem/main.swift Sources/IToolsCore/LoginLaunch.swift -o "$LOGIN_APP/Contents/MacOS/IToolsLogin"
copy_info Resources/LoginItem-Info.plist "$LOGIN_APP/Contents/Info.plist"
cp "$APP/Contents/Resources/AppIcon.icns" "$LOGIN_APP/Contents/Resources/AppIcon.icns"
"${SIGN_COMMAND[@]}" "$LOGIN_APP"
"${SIGN_COMMAND[@]}" --entitlements Extensions/FinderSync/Finder.entitlements "$APP/Contents/PlugIns/IToolsFinder.appex"
"${SIGN_COMMAND[@]}" --entitlements Resources/ITools.entitlements "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
for binary in "$APP/Contents/MacOS/ITools" "$EXTENSION" "$APP/Contents/Helpers/7zz" \
    "$WORKER/Contents/MacOS/IToolsFinderActions" "$LOGIN_APP/Contents/MacOS/IToolsLogin"; do
  [[ "$(lipo -archs "$binary")" == "$ARCH" ]] || { echo "Expected $ARCH: $binary" >&2; exit 1; }
done
echo "Built: $APP"
if [[ "${1:-}" == "--open" ]]; then open "$APP"; fi
