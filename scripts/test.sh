#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
ARCH="$("$ROOT/scripts/target-arch.sh")"
BUILD="$ROOT/.build/$ARCH"
mkdir -p "$BUILD/module-cache" "$ROOT/.build/cache"
export CLANG_MODULE_CACHE_PATH="$BUILD/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$BUILD/module-cache"
arch "-$ARCH" "$(xcrun --find swift)" test --disable-sandbox --cache-path "$ROOT/.build/cache" --scratch-path "$BUILD" --arch "$ARCH"
