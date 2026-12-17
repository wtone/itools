#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
tag="${1:-}"
if [[ ! "$tag" =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
  echo "Usage: scripts/release/build.sh vX.Y.Z (decimal, no leading zeros)" >&2
  exit 2
fi
arch="$(./scripts/target-arch.sh)"
version="${tag#v}"
run="${GITHUB_RUN_NUMBER:-1}"
base="$(plutil -extract CFBundleVersion raw Resources/Info.plist)"
[[ "$run" =~ ^[1-9][0-9]*$ && "$base" =~ ^[1-9][0-9]*$ ]] || exit 2
build=$((base + run))
out="$PWD/dist/release/$tag/$arch"
cache="$PWD/.build/dmg-release/$arch"
mkdir -p "$cache" "$out"
python3 -m venv "$cache/env"
"$cache/env/bin/python3" -m pip install --disable-pip-version-check --only-binary=:all: \
  --require-hashes -r scripts/release/requirements.txt

work="$(mktemp -d "$cache/stage.XXXXXXXX")"
mount="$work/mount"
cleanup() {
  if [[ -e "$mount/iTools.app" ]]; then hdiutil detach "$mount" || return 1; fi
  rm -rf "$work"
}
trap cleanup EXIT
mkdir "$mount"
stage="$work/$arch"
dmg="$work/iTools-$version-$arch.dmg"
ITOOLS_RELEASE_VERSION="$version" ITOOLS_RELEASE_BUILD="$build" ITOOLS_RELEASE_STAGE="$stage" \
  ARCH="$arch" CONFIGURATION=release SIGN_IDENTITY=- ./scripts/build.sh

xcrun swift -module-cache-path "$PWD/.build/$arch/module-cache" scripts/release/installer.swift "$stage" "$version" "$arch"
"$cache/env/bin/dmgbuild" -s scripts/release/dmg.py -D "stage=$stage" "iTools $version $arch" "$dmg"
hdiutil verify "$dmg"
hdiutil attach -nobrowse -readonly -mountpoint "$mount" "$dmg"
app="$mount/iTools.app"
[[ "$(readlink "$mount/Applications")" == /Applications && -s "$mount/.DS_Store" ]]
codesign --verify --deep --strict "$app"
for bundle in "$app" "$app/Contents/PlugIns/IToolsFinder.appex" \
    "$app/Contents/Helpers/iTools Finder Actions.app" "$app/Contents/Library/LoginItems/iTools Login.app"; do
  info="$bundle/Contents/Info.plist"
  [[ "$(plutil -extract CFBundleShortVersionString raw "$info")" == "$version" ]]
  [[ "$(plutil -extract CFBundleVersion raw "$info")" == "$build" ]]
  binary="$bundle/Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$info")"
  [[ -x "$binary" && "$(lipo -archs "$binary")" == "$arch" ]]
done
[[ -x "$app/Contents/Helpers/7zz" && "$(lipo -archs "$app/Contents/Helpers/7zz")" == "$arch" ]]
hdiutil detach "$mount"
echo "Verified $tag ($build) $arch DMG"

(
  cd "$work"
  shasum -a 256 "iTools-$version-$arch.dmg" > SHA256SUMS.txt
  shasum -a 256 -c SHA256SUMS.txt
  mv "$dmg" SHA256SUMS.txt "$out/"
)
echo "Release files: $out"
