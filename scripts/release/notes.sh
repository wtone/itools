#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
previous="$(git describe --tags --abbrev=0 --match 'v[0-9]*.[0-9]*.[0-9]*' HEAD^ 2>/dev/null || true)"

echo '## 更新内容'
echo
git log --no-merges --format='- %s (%h)' "${previous:+$previous..}HEAD"
cat <<'NOTES'

## 下载和安装

- M 系列芯片选择 `arm64.dmg`，Intel 芯片选择 `x86_64.dmg`。系统要求为 macOS 12 或更新版本。
- 退出正在运行的 iTools，打开 DMG，将 iTools 拖到右侧「应用程序」文件夹，替换旧版后重新打开。
- 本版本仅使用临时签名，未经 Apple Developer ID 签名或公证。macOS 可能阻止打开，更新后部分权限可能需要重新授权。
- 校验下载文件时，将对应 DMG 与 `SHA256SUMS.txt` 放在同一目录，对照 `shasum -a 256 iTools-*.dmg` 输出与校验文件中的相应记录。
NOTES
