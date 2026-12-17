#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ARCH="$("$ROOT/scripts/target-arch.sh")"
cd "$ROOT"
grep '  Vendor/7zip/7z2603-src\.tar\.xz$' Vendor/7zip/SHA256SUMS.txt | shasum -a 256 -c -
mkdir -p "$ROOT/.build"
SOURCE="$(mktemp -d "$ROOT/.build/7zip-$ARCH.XXXXXXXX")"
trap 'rm -rf "$SOURCE"' EXIT
tar -xJf "$ROOT/Vendor/7zip/7z2603-src.tar.xz" -C "$SOURCE"
cd "$SOURCE/CPP/7zip/Bundles/Alone2"
case "$ARCH" in
  x86_64) MAKEFILE="../../cmpl_mac_x64.mak"; OUTPUT="b/m_x64/7zz" ;;
  arm64) MAKEFILE="../../cmpl_mac_arm64.mak"; OUTPUT="b/m_arm64/7zz" ;;
esac
SDKROOT="$(xcrun --sdk macosx --show-sdk-path)" MACOSX_DEPLOYMENT_TARGET=12.0 \
  make -j4 -f "$MAKEFILE" MY_ARCH="-arch $ARCH -mmacosx-version-min=12.0"
[[ "$(lipo -archs "$OUTPUT")" == "$ARCH" ]]
mkdir -p "$ROOT/Vendor/7zip/$ARCH"
cp "$OUTPUT" "$ROOT/Vendor/7zip/$ARCH/7zz"
