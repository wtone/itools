#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=.build/website
mkdir -p "$out/screenshots"
cp site/*.{html,css,js,svg} "$out/"
cp docs/screenshots/{overview-current,region-scroll-tab,clipboard-horizontal,utilities,settings-navigation,menu-shortcuts}.png "$out/screenshots/"
echo "Built $out/index.html"
