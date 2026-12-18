#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
ARCH="$(./scripts/target-arch.sh --native)"
./scripts/target-arch.sh --native "Vendor/7zip/$ARCH/7zz" >/dev/null
# Check the opposite chip's executable as data only, even on machines with Rosetta.
if [[ "$ARCH" == arm64 ]]; then other=x86_64; else other=arm64; fi
if ARCH="$other" ./scripts/target-arch.sh --native >/dev/null 2>&1 ||
   ./scripts/target-arch.sh --native "Vendor/7zip/$other/7zz" >/dev/null 2>&1; then
  echo "Native architecture guard accepted $other on $ARCH" >&2
  exit 1
fi
BUILD="$ROOT/.build/$ARCH"
mkdir -p "$BUILD/module-cache" "$ROOT/.build/cache"
export CLANG_MODULE_CACHE_PATH="$BUILD/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$BUILD/module-cache"
arch "-$ARCH" "$(xcrun --find swift)" test --disable-sandbox --cache-path "$ROOT/.build/cache" --scratch-path "$BUILD" --arch "$ARCH"
