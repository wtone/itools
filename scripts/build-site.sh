#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=.build/website
mkdir -p "$out/screenshots"
cp site/*.{html,css,js,svg} "$out/"
grep -Eo 'screenshots/[[:alnum:]_-]+\.png' site/index.html | sort -u | while read -r image; do
  cp "docs/$image" "$out/$image"
done
echo "Built $out/index.html"
