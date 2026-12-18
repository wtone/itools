#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
scenario="${1:-idle}"
case "$scenario" in
  idle) source=Idle ;;
  panel|stitch|record) source=Scenarios ;;
  *) echo "Usage: $0 [idle|panel|stitch|record]" >&2; exit 2 ;;
esac
arch="$(scripts/target-arch.sh --native)"
scratch="$PWD/.build/$arch/debug"
[[ -f "$scratch/ITools.product/Objects.LinkFileList" ]] || { echo 'Run scripts/test.sh first.' >&2; exit 1; }
dir="$(mktemp -d "$PWD/.build/performance.XXXXXXXX")"
echo "$scenario output .build/${dir##*/}"
mkdir -p "$dir/cache" "$dir/off" "$dir/on"
src="$PWD/scripts/performance"
xcrun swiftc -parse-as-library -module-name MonitorProbe -target "$arch-apple-macosx12.0" \
  -I "$scratch/Modules" -I Sources/SystemBridge/include \
  -Xcc -fmodule-map-file="$scratch/SystemBridge.build/module.modulemap" \
  -module-cache-path "$dir/cache" "$src/Metrics.swift" "$src/$source.swift" \
  -Xlinker -filelist -Xlinker "$scratch/ITools.product/Objects.LinkFileList" -framework IOKit -o "$dir/$source"
trap 'jobs -pr | while read -r pid; do kill "$pid" 2>/dev/null || true; done' EXIT
trap 'exit 130' INT TERM
for mode in off on; do
  HOME="$dir/$mode" CFFIXED_USER_HOME="$dir/$mode" ITOOLS_SMOKE_OUTPUT="$dir/$mode" NSUnbufferedIO=YES \
    "$dir/$source" --smoke-test "$scenario" "$mode" >"$dir/$mode.csv" &
  echo "$mode $!"
  if [[ "$mode" == off ]]; then off=$!; else on=$!; fi
  # Run foreground work in sequence, overlapping only the five-minute recovery period.
  if [[ "$mode" == off && "$scenario" != idle ]]; then
    until [[ -s "$dir/off.csv" ]] && grep -q "^$scenario," "$dir/off.csv"; do
      kill -0 "$off" 2>/dev/null || { wait "$off"; exit 1; }
      sleep 1
    done
  fi
done
wait "$off"
wait "$on"
tail -n 2 "$dir"/{off,on}.csv
