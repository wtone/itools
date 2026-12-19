#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out=.build/website
mkdir -p "$out/screenshots"
cp site/*.{html,css,js,svg} "$out/"

python=python3
if ! "$python" -c 'import sys; from PIL import features; from PIL.Image import Resampling; sys.exit(not features.check("webp"))' 2>/dev/null; then
  env_dir=.build/site-tools
  python="$env_dir/bin/python3"
  if [[ ! -x "$python" ]]; then python3 -m venv "$env_dir"; fi
  "$python" -m pip install --disable-pip-version-check --only-binary=:all: 'Pillow>=11.3,<14'
fi

"$python" - "$out" <<'PY'
import re
import shutil
import sys
from pathlib import Path
from PIL import Image

out = Path(sys.argv[1])
html = (out / 'index.html').read_text(encoding='utf-8')
images = set(re.findall(r'screenshots/[\w-]+\.(?:webp|png)', html))
for original in sorted({Path(name).with_suffix('.png') for name in images}):
    source = Path('docs') / original
    shutil.copyfile(source, out / original)
    thumbnail = original.with_suffix('.webp')
    if str(thumbnail) in images:
        with Image.open(source) as image:
            image.thumbnail((768, 560), Image.Resampling.LANCZOS)
            image.save(out / thumbnail, quality=82, method=5)
PY
echo "Built $out/index.html"
