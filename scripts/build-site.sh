#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=.build/website
mkdir -p "$out/screenshots"
cp site/*.{html,css,js,svg} "$out/"
cp docs/screenshots/{overview-current,region-workspace-light,region-scroll-tab,pinned-editor,recording-settings,clipboard-horizontal,clipboard-snippets,finder-menu-settings,utilities,monitor,quick-record,settings-navigation}.png "$out/screenshots/"
echo "Built $out/index.html"
