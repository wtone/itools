# 发布 iTools 与维护官网

从 `master` 已包含的提交推送版本标签后，GitHub Actions 会为两种芯片各打一个 DMG，生成更新说明和 SHA-256 校验文件，创建 **Release 草稿**。维护者确认后再发布，应用和官网才会看到新版本。

**开发者在同一台 Mac 试用不同版本**，请用[本地固定签名安装](DEVELOPMENT.md#本地安装)。例如 `./scripts/install-local.sh --version v0.18.0 --check` 会按标签重编并与安装版比较签名。去掉 `--check` 才会安装。该流程不修改 GitHub 附件。验证用户下载到的原始包时，仍需检查 Actions 生成的 DMG。

## 首次配置与演练

向 `master` 提交的 PR 运行双芯片测试与官网检查。PR 和推送到 `master` 的改动涉及本地安装脚本、相关测试或本工作流时，两种芯片还会运行 `python3 scripts/test-install-local.py`。无法核对变更范围时也运行。测试在临时目录模拟替换与回退，保留已安装的副本。代码检出不保留凭据，不打包、不创建草稿，也不部署网站。

1. 把工作流、构建脚本、应用、测试和网站源码一起提交到 `master` 并推送。仓库需要允许 GitHub Actions 运行。打包任务只读，创建草稿的任务使用 GitHub 自带的 `GITHUB_TOKEN` 和 `contents: write` 权限。
2. 在 [Actions → iTools · Tests and release](https://github.com/wtone/itools/actions/workflows/release.yml) 点 **Run workflow**，选择 `master`，填写测试版本号，例如 `v0.18.0`。
3. 运行成功后在页面底部分别下载 `itools-dmg-arm64` 和 `itools-dmg-x86_64`，各自解压到独立目录。演练产物保留 7 天，不会创建标签或 Release。平时推送到 `master` 的应用和构建相关改动只跑两种芯片的测试。

| 示例文件 | 用途 |
| --- | --- |
| `iTools-0.18.0-arm64.dmg` | Apple 芯片，含 M 系列 |
| `iTools-0.18.0-x86_64.dmg` | Intel Mac |
| `SHA256SUMS.txt` | 每份演练产物内附本架构的校验值，创建草稿时合成包含两行的清单 |
| `notes.md` | 草稿首段留给维护者填写，附安装和校验说明。末尾列出上一个版本标签之后的非合并提交标题和短提交号，首次包含全部此类提交 |

Apple 芯片使用 `macos-15`，Intel 使用 `macos-15-intel`。[GitHub 托管运行器](https://docs.github.com/en/actions/reference/runners/github-hosted-runners)分别核对自身架构，运行测试并只构建对应的 DMG。任一任务失败都不会创建草稿。

[GitHub 计划在 2027 年秋季停止提供 Intel macOS 运行器](https://github.blog/changelog/2025-09-19-github-actions-macos-13-runner-image-is-closing-down/)。届时如需继续原生验证 Intel 版，应提前把该任务迁到自托管 Intel Mac。

两个 DMG 都应能打开。窗口左边是 iTools，右边是「应用程序」文件夹。正式发布前建议分别在两类 Mac 上试装，确认主窗口、截图和权限提示符合预期。安装前先退出旧版，保留上一版安装包以便回退。

## 候选包图形操作验证

分别在已登录桌面的 Apple 芯片 Mac 和 Intel Mac 上打开对应 DMG。在仓库根目录运行以下命令，将 `app` 改成这次候选应用的实际路径，避免测到旧版。脚本核对本机架构和签名后运行隔离副本。

```bash
(
  set -eo pipefail
  app="/Volumes/iTools/iTools.app"
  out="$(mktemp -d)"
  echo "验证输出 $out"
  sw_vers -productVersion
  ./scripts/target-arch.sh --native "$app"
  plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist"
  plutil -extract CFBundleVersion raw "$app/Contents/Info.plist"
  ITOOLS_SMOKE_OUTPUT="$out" ./scripts/test-ui.sh "$app" --capture-editor-check 2>&1 | tee "$out/ui.log"
)
```

在[验证记录](VALIDATION.md#双芯片图形操作记录)按版本和芯片新增两行。对照日志分别核实截图选区与标注导出、合成视频剪辑与导出、隔离剪贴板队列排序与放回。已完成的项目记「通过」，报错项记「失败」并附报错，未执行的项目记「跳过」并写原因。缺对应设备记「未验证」。Swift 测试、打包检查或另一种芯片的结果均不能代填。

基础检查使用合成内容，副本排除了访达扩展、登录项、文件与 URL 接收入口。真实窗口录制、访达右键操作和登录启动请用完整应用另测并逐项记录。

## 写给升级用户的首段

打开 Release 草稿，整段替换「【发布前替换本段】」提示。选 1 至 3 个这次验证过的任务，第一条写清操作入口、能完成什么，以及已有设置是否保留。若设置有变化，给出调整步骤。后面的安装、权限、安全提示、校验命令和提交记录都保留。

应用的「软件更新」窗口按纯文本显示发布正文。先写最有用的一两句，避免用大标题、表格或链接开头。在 GitHub 预览草稿，再把正文当作纯文本读一遍，确认无需滚动就能找到第一个任务和设置影响。

以 [v0.19.1 的快捷面板排序](CHANGELOG.md#v0191) 为例，首段可以这样写。

> 默认按 ⌃⌥空格打开快捷面板，点「编辑」就能把常用工具拖到第一排。升级会保留自定义排序。默认布局的第二项改为录屏。

## 创建草稿与正式发布

先确认准备发布的改动已经提交并推送。每次发版使用尚未发布的 `v主版本.次版本.修订号`，各段用十进制整数，不加前导零。

```bash
git switch master
git pull --ff-only origin master
git status --short
git log -1 --oneline
```

确认工作区干净，当前提交就是要发布的版本，再推送标签。

```bash
printf '输入本次新标签 vX.Y.Z '
read -r tag
git tag -a "$tag" -m "iTools $tag" && git push origin "refs/tags/$tag"
```

1. 在 [Actions](https://github.com/wtone/itools/actions) 查看测试、打包及草稿创建结果。主程序、访达扩展和两个辅助程序的版本号来自标签，构建号取源码中的构建号加工作流运行序号。版本只写入打包目录，源码清单保持原样。
2. 在 [Releases](https://github.com/wtone/itools/releases) 打开草稿，按[首段写法](#写给升级用户的首段)替换提示，核对安装说明、提交记录和三个附件。下载两个 DMG 与校验文件到同一目录，运行 `shasum -a 256 -c SHA256SUMS.txt`，两行均应显示 `OK`。
3. 按[候选包图形操作验证](#候选包图形操作验证)记录两种芯片的结果和未测范围。确认无误后点 **Publish release**，将其作为最新正式版。官网和应用都会读取 [GitHub 最新正式版](https://api.github.com/repos/wtone/itools/releases/latest)。不要更改附件名称。草稿和预发布版不会用于更新。

**出现问题时**，临时网络故障可重跑失败任务。遇到同名草稿或正式版时，工作流会停止以保护现有内容，请先检查已有 Release 及附件。代码有误时修复后使用新版本号，不移动已发布的标签。

## 本地复现

直接运行 `scripts/build.sh` 得到开发版。四个组件使用同一份源码标识。工作区干净且 HEAD 对应正式格式标签时显示标签和提交号，可按标签版本检查更新。其他提交显示短提交号，本地修改会额外标记。没有 Git 元数据时显示「源码包」。后两种情况使用内部版本 `0.0.0` 并跳过版本比较。下方的发布打包脚本会单独注入正式版本与构建号。

在 Mac 安装 Xcode 和 Python 3.11 或更新版本。工作流使用 Xcode 16.4 和 Python 3.13。每种芯片的首次打包会在 `.build/dmg-release/<架构>` 创建独立 Python 环境，安装锁定版本和哈希的 DMG 构建依赖。

默认按本机芯片构建。M 系列 Mac 只运行 `arm64`，Intel Mac 只运行 `x86_64`，包括临时测试副本、界面测试和更新验证。两种安装包的运行测试分别交给对应的 Mac 或 GitHub Actions。手动核验另一种芯片的 DMG 时，只做校验和、只读挂载、签名和架构检查。跨架构启动临时副本也可能触发 [macOS 的 Rosetta 兼容性提醒](https://developer.apple.com/news/?id=w5ngl9k2)。

```bash
arch="$(./scripts/target-arch.sh --native)"
ARCH="$arch" ./scripts/test.sh
ARCH="$arch" ./scripts/release/build.sh v0.18.0
./scripts/release/notes.sh > "dist/release/v0.18.0/$arch/notes.md"
(cd "dist/release/v0.18.0/$arch" && shasum -a 256 -c SHA256SUMS.txt)
```

构建脚本只读挂载对应 DMG，检查拖拽入口、临时签名、版本和二进制架构，包含内置的 7zz。本地打包不会安装应用、推送标签或发布文件。草稿末尾的提交记录只包含已提交的改动。

发布脚本显式使用 `SIGN_IDENTITY=-`，不依赖本机私钥。发布包使用临时签名，未接入 Apple Developer ID 和公证。macOS 可能阻止启动，旧授权可能需要重新授予。SHA-256 用于检查下载完整性，不能独立验证发布者身份。详见[权限与签名说明](PERMISSIONS.md)。

## 官网与 GitHub Pages

官网源文件在 [site/](../site/)，截图复用 [docs/screenshots/](screenshots/)。第一次启用时，进入[仓库的 Pages 设置](https://github.com/wtone/itools/settings/pages)，在 **Build and deployment → Source** 选择 **GitHub Actions**，然后在 [Actions → Website](https://github.com/wtone/itools/actions/workflows/pages.yml) 选择 `master` 并点 **Run workflow**。部署地址以任务输出为准，默认是 `https://wtone.github.io/itools/`。[GitHub Pages 工作流说明](https://docs.github.com/en/pages/getting-started-with-github-pages/using-custom-workflows-with-github-pages)

之后推送官网、截图、网站构建脚本或 Pages 工作流到 `master` 会自动测试和部署。页面在访问时读取最新版本，发布新版本无需修改网站。没有正式版、请求失败或附件不完整时，页面保留 GitHub 和源码入口。

官网的功能说明展示当前源码，下载区只读取正式版。更新界面时同步替换 `docs/screenshots/` 下对应的脱敏 PNG 截图和 `site/index.html` 的替代文字。页面内嵌图片引用同名 `.webp` 缩略图，直接查看原图的文字链接使用 `.png`。构建时自动生成缩略图并保留原图，无需提交 WebP 文件。点击放大后才请求 PNG。

本地预览需要 Node.js 和 Python 3。若当前 Python 缺少支持 WebP 的 Pillow，首次构建会联网安装到独立的 `.build/site-tools` 环境。在仓库根目录运行以下命令，然后打开 [本地预览](http://127.0.0.1:8080/)。

```bash
node --test site/tests/*.test.cjs
./scripts/build-site.sh
python3 -m http.server 8080 --bind 127.0.0.1 --directory .build/website
```
