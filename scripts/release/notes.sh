#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
previous="$(git describe --tags --abbrev=0 --match 'v[0-9]*.[0-9]*.[0-9]*' HEAD^ 2>/dev/null || true)"

cat <<'NOTES'
【发布前替换本段】用 1 至 3 条短句介绍本版已验证的任务。第一条写清能做什么、从哪里操作、相关设置是否保留或需要怎样调整。

## 下载和安装

1. 从苹果菜单打开「关于本机」查看芯片。M 系列下载以 `arm64.dmg` 结尾的文件，Intel 选 `x86_64.dmg`。需 macOS 12 或更新版本。
2. 打开 DMG。若旧版仍在运行，右键点击菜单栏的「i」图标或监控数字，选择「退出 iTools」。将 iTools 拖到右侧「应用程序」文件夹，拷贝完成后从「应用程序」打开 iTools。
3. 首次使用截图、分屏等功能时，按[功能授权指南](https://wtone.github.io/itools/#permissions)开启需要的权限。更新后可能需要重新授权。

## 首次打开提示「Apple 无法验证」？

本版本使用临时签名，未经 Apple Developer ID 签名或公证。仅在确认来源可信且文件未被篡改时继续。[查看安装图解](https://wtone.github.io/itools/#install)

1. 在「未打开 iTools.app」提示中点「完成」。
2. 打开「系统设置」→「隐私与安全性」，向下滚动到「安全性」。macOS 12 请到「系统偏好设置」→「安全性与隐私」→「通用」。
3. 在 iTools.app 旁点「仍要打开」。按提示验证身份，再次询问时选「仍要打开」或「打开」。

**若提示应用已损坏、将损害电脑或含恶意软件，请停止安装。** 可参阅 [Apple 安全说明](https://support.apple.com/zh-cn/102445)。

如需核对下载文件，请在下载目录运行 `shasum -a 256 iTools-*.dmg`，与本页 `SHA256SUMS.txt` 对应文件的校验值比对。

## 提交记录

NOTES
git log --no-merges --format='- %s (%h)' "${previous:+$previous..}HEAD"
