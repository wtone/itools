# 验证记录

## 双芯片图形操作记录

按[候选包图形操作验证](RELEASES.md#候选包图形操作验证)逐包追加记录。前三项为隔离界面自检，后三项为完整应用实测。更换构建后单独记录。

### 2026-12-22 · v0.20.0

| 版本（构建号）与来源 | 芯片与系统 | 截图编辑 | 录制与剪辑 | 剪贴板队列 | 真实窗口录制 | 访达扩展 | 登录项 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0.20.0（67），`267a4df` 发布 DMG | Apple 芯片 arm64，macOS 27.2.1 | 通过 | 通过 | 通过 | 跳过 | 跳过 | 跳过 |
| 0.20.0（67），`267a4df` 发布 DMG | Intel x86_64，无本地设备 | 未验证 | 未验证 | 未验证 | 未验证 | 未验证 | 未验证 |

- [发版工作流](https://github.com/wtone/itools/actions/runs/50964858617)在两种芯片上各通过 185 项单元测试。下载草稿附件后，两个 DMG 均通过 SHA-256、只读挂载、代码签名、组件版本及架构检查。
- Apple 芯片包运行 `./scripts/test-ui.sh` 的 `--capture-editor-check`，共 138 项通过。隔离自检日志第 59–60 行核对选区和标注导出，第 83–90 行核对合成录制剪辑、保存冲突及找回，第 100–102 行核对队列排序、重试和放回，第 115 行核对悬停隐藏历史与主动查看。未覆盖安装发布包，因此跳过完整应用的三项实测。Intel 版未在本机启动。

### 2026-12-20 分阶段优化，第 13 阶段开发版

| 版本（构建号）与来源 | 芯片与系统 | 截图编辑 | 录制与剪辑 | 剪贴板队列 | 真实窗口录制 | 访达扩展 | 登录项 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0.0.0（41），`4e55320` 加本地改动，临时签名 Debug | Apple 芯片 arm64，macOS 27.2.1 | 通过 | 通过 | 通过 | 跳过 | 跳过 | 跳过 |
| 同轮源码，未在 Intel 上验证 | Intel x86_64 | 未验证 | 未验证 | 未验证 | 未验证 | 未验证 | 未验证 |

- Apple 芯片开发版通过 185 项单测和 138 条隔离自检。工作树内 `.build/phase13-final-ui.log` 第 59–60 行核对选区和标注导出，第 83–89 行核对裁剪步长和导出，第 100–102 行核对队列重试、排序和放回。未覆盖安装或运行包含访达扩展、登录项的完整应用。
- 另在隔离应用中实录合成色卡窗口。区域录制暂停前、暂停中、恢复后分别有 22、0、24 帧，窗口录制为 24、0、25 帧（`.build/phase13-live-ui.log` 第 24–30 行）。真实麦克风未开启，完整应用的录制仍记为跳过。
- 从相同的目录识别代码单独编译测试程序。在自建只读镜像根目录识别为安装副本，在普通可写目录未触发。界面用模拟授权和快捷键检查重启后的取字提示，未改变 macOS 授权。更新窗使用本地示例，没有实际下载安装包。
- `python3 scripts/test-install-local.py` 通过 7 项。读取工作流中的命令在本机复核了相关文件有改动、无改动和基准提交不可用三条路径，未触发远端 CI。官网构建及 15 项 Node 测试通过。离线 Chromium 在 320、390、1366、1440 像素宽度验证三条教程直达、两种复制方式、拒绝复制、接口失败和缺校验文件。未对外发布。

### 2026-12-20 分阶段优化，第 09 阶段开发版

本轮只记录本地临时签名 Debug 的验证进度，不代表线上版本或发布 DMG 的结果。

| 版本（构建号）与来源 | 芯片与系统 | 截图编辑 | 录制与剪辑 | 剪贴板队列 | 真实窗口录制 | 访达扩展 | 登录项 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 0.0.0（41），`4e55320` 加本地改动 | Apple 芯片 arm64，macOS 27.2.1 | 通过 | 通过 | 通过 | 跳过 | 跳过 | 跳过 |
| 同轮源码，未在 Intel 上验证 | Intel x86_64 | 未验证 | 未验证 | 未验证 | 未验证 | 未验证 | 未验证 |

本次 Apple 芯片验证使用 `dist/arm64/iTools.app`。184 项单测、119 条自检通过。隔离日志 `.build/phase09-ui.log` 第 14、16 行覆盖长图标注及 PNG，第 61–62 行记录固定和可变帧率的实际方向键步长，第 78–80 行覆盖附件重试、队列顺序与放回。日志在本地构建目录，重新验证可运行上方链接中的命令。

第 04 阶段曾用隔离副本和合成窗口实录。本次不沿用当时结果，完整应用的录屏、访达扩展和登录项未测。Intel 缺对应设备。

## 2026-12-18 本地安装、签名诊断与使用说明

本次在 Apple 芯片 Mac 上使用当前工作区验证。以下结果针对本地源码，公开下载以 [GitHub Releases](https://github.com/wtone/itools/releases) 为准。

| 检查 | 结果与范围 |
| --- | --- |
| [本地安装](DEVELOPMENT.md#本地安装) | 分别对工作区和 `v0.18.0` 运行 `--check`。两份构建与已安装的 0.18.2（66）签名要求、身份指纹一致。另从原始 v0.18.0 Apple 芯片发布包识别出不同的临时签名。 |
| 安装保护 | `python3 -B scripts/test-install-local.py` 通过 7 项。临时目录模拟覆盖和启动，检查备份、拒绝更换签名、拒绝退出、安装路径变动、启动失败回退及回退失败保留原包。没有覆盖真实安装目录。 |
| [权限诊断](PERMISSIONS.md#升级后首次恢复授权) | 实际签名包的 `--permission-check` 能读取路径、签名和各项授权。隔离界面测试通过 5 组检查，覆盖首次检测、身份保持或变化、未知身份、只读检查、授权引导与返回处理。未改动真实系统授权。 |
| 应用回归 | `./scripts/test.sh` 通过 163 项。隔离的测试副本使用 `--capture-editor-check` 输出 85 条通过记录，包含截图、贴图、录制、剪贴板和分屏。当前代码导出的 154 条命令与[快捷键清单](SHORTCUT_CATALOG.tsv)逐行一致。 |
| 网站与图片 | 网站构建与 8 项 Node 测试通过。使用归档的 v0.18.1 元数据在本地验证两种芯片及校验文件的链接。1440、820、390 和 320 像素宽度下，12 个工具页无横向溢出。19 处放大入口的 18 张图均能解码。 |

界面图来自当前代码和示例数据。未在 Intel 实机复测，未在线发布或验证本次改动的线上下载。

## 历史记录

较早的评审见 [2026-12-17 体验评审](AUDIT-2026-12-17.md) 与 [2026-10-07 功能与界面检查](AUDIT-2026-10-07.md)。以下保留当时的操作和测试环境。

验证日期：2026-09-09；0.6.1 启动修复补充于 2026-09-10。开发及运行环境：**Intel x86_64、macOS 13.7.8 (22H730)、Swift 5.9.2、Xcode macOS SDK 14.2**。

## 已完成

| 检查 | 结果 |
| --- | --- |
| Swift Debug 编译 | 通过 |
| Swift Release 编译及 app 组装 | 通过 |
| 主程序 / Finder 扩展架构 | x86_64 原生可执行文件 |
| Mach-O 最低系统版本 | 12.0 |
| Info.plist / entitlement 格式 | 通过 plutil 校验 |
| 主程序与嵌入扩展 ad-hoc 签名 | 通过 codesign --verify --deep --strict |
| 核心测试 | 51 项通过，0 失败 |
| 8 个页面 + 深色总览 | 应用自身 NSView 渲染导出成功；人工查看主要页面 |
| 标注渲染 | 合成图片 640×340 导出尺寸保持不变 |
| 不透明遮盖 | 导出像素检查为黑色 |
| 裁剪 | 输出 600×220，尺寸检查通过 |
| 离线 OCR | Vision 识别出合成图片中的 Intel / Monterey |
| URL 请求保护 | 公开 itools:// 链接只进入待确认状态；0.5.0 内部 Finder 通道见下方 |
| 系统指标 | 在本机读取到实际 CPU、16 GB 内存、磁盘/网络、温度和双风扇读数 |

原始测试日志位于构建时的 .build / 临时日志目录，自检图片位于 .build/smoke-final。图中剪贴板与截图编辑内容是合成测试样例，未读取用户剪贴板，也没有截取桌面或其他应用。

程序自检首先验证像素、OCR 和裁剪，再切换页面并缓存各自的 NSView。它可以发现崩溃、缺少视图和部分布局问题，**不能代替鼠标/键盘交互或系统权限流程的端到端测试**。

## 原有核心测试覆盖

- 文本/二进制/Unicode 存储往返。
- 历史指纹、表示顺序无关性、去重时保留收藏/分组/身份。
- 收藏保留、过期淘汰、条数与容量配额、短语变量替换。
- 文件名路径逃逸拒绝、新建/复制/移动不覆盖既有数据、目录不能移动到自身之内。
- 包含 shell 特殊字符的文件名按普通字符串处理。
- 重命名交换、同名冲突预检、暂存失败回滚。
- SHA-256 标准向量与自动避让名称。
- 负坐标显示器、多种布局边界。
- URL 跟踪参数移除、业务参数保留、翻译文本转义。

## 尚需用户授权/额外设备的验收

以下功能已有源码实现，但本轮没有获得对应系统权限或设备条件来完成全部交互验收：

- **macOS 12 实机运行**：当前仅在 macOS 13.7.8 运行；12.0 兼容性来自部署目标、可用性编译检查及旧版 API 选择，尚非 12 系统上的实测结论。
- 屏幕录制授权后的真实截图选择、取消、Retina/外接屏边界、延时行为。
- 屏幕/区域/麦克风录制、暂停/继续、磁盘满、音频设备拔插后的恢复与播放。
- 实际视频的 GIF、压缩与时间段导出。
- 辅助功能授权后的全局粘贴、跨屏窗口移动和拒绝调整窗口。
- Finder 扩展在系统设置启用后的右键菜单与 URL 完整交接；已完成编译、打包、签名及所有宿主路由自检；真实 Finder 菜单点击仍待手动验收。
- 真实剪贴板类型、第三方密码应用保密标记、文件别名及粘贴目标的兼容性。
- 四款商业应用各自的安装、付费功能、文件交接和 macOS 12 兼容版本。
- 其他 Intel 代际的 SMC 键、电池健康统计，以及系统睡眠/唤醒。
- Apple Silicon / universal 构建、Developer ID、公证、公开分发。

## 手动验收步骤

1. 把 app 放到固定位置，首次启动确认窗口、菜单栏、模块启停和重启后的设置。
2. 开启剪贴板，复制测试文本/图片/多文件；搜索、收藏、分组、重启、导出/导入；关闭后再复制，确认不再新增。
3. 允许屏幕录制，截图并测试 Esc 取消、Space 选窗口、3 秒延时、裁剪、遮盖导出、OCR 与贴图。
4. 录制一段 5 秒测试视频，暂停后继续，停止保存，确认音画与时长；再测试区域与音频设备。
5. 允许辅助功能，在可丢弃文档的输入框检查粘贴；在普通窗口测试三种全局布局快捷键并还原。
6. 在临时测试文件夹内启用右键扩展，检查新建/复制/移动/重命名/隐藏/哈希/ZIP/废纸篓。验证同名文件不被覆盖。
7. 开启监控，和系统工具比较趋势；关闭后观察采样停止；温度未知时应明确显示不可用。
8. 开启 30 分钟防休眠后立即停止，确认会话释放；退出应用应释放所有采样器、快捷键和防休眠断言。

## 0.1.1 菜单栏更新验证

- 新增 6 项测试：旧用户默认值、全部关闭后的保存恢复、独立开关、未知配置兼容、数值/网速/磁盘口径、GPU 驱动字段与缺失读数。
- 真实 NSStatusItem 集成自检：同时创建七项、只保留内存/网速、全部关闭并移除、恢复七项；均通过。
- 暂停读数检查：七种指标均显示「—」，不继续显示旧数值。
- GPU 实机采样：当前 Intel 与 AMD 显卡均返回使用率（一次采样为 1% / 4%，不是固定值）。
- 已查看设置页面渲染和菜单栏两行字体渲染。自检设置修改不写入用户菜单栏偏好。
- 独立读数复用每 2 秒的既有采样计时器，无外部 ioreg 进程、无 Metal 设备创建、无额外驱动安装。


## 0.2.0 访达菜单更新验证

- 45 项核心测试全部通过。新增 17 项覆盖同名文件夹、目录解散冲突/预览变化、隐藏文件与符号链接、权限位保留、危险删除边界、乱码编码、扫描取消、文件变更快照，以及 ZIP/7z 单项/跨目录/隐藏文件往返、AES 密码正确/错误、密码字符边界、压缩失败清理。
- 新增跨目录测试发现 7-Zip 默认会去掉每个输入文件的父路径，已以明确的相对路径及保留路径选项修复；不同目录的同名文件不再冲突。
- 本机 GUI 自检通过所有 Finder 路由的待确认接收、未知路由拒绝、扩展名属性、自定义图标设置/恢复、真正 Finder 替身的写入/解析、应用内 7-Zip 加密压缩。
- 页面渲染发现文件选择按钮文字及硬编码版本号问题，已修复。自检不读取用户剪贴板或桌面图像。
- 主程序、Finder 扩展及 7-Zip 均验证为 x86_64，Mach-O minimum macOS 12.0；实际运行系统仍是 13.7.8。
- 测试日志：.build/file-tests.log、.build/finder-release-build.log、.build/finder-smoke.log；图片：docs/screenshots/finder-tools.png。
- 自动化未实际向 AirDrop 接收者发送文件，未删除用户文件，也未修改其他软件的扩展启用状态。

- Finder 扩展注册复核：pluginkit 显示「+ app.itools.mac.finder(0.2.0)」，即用户启用状态；其他原有扩展保持原状态。Finder 内最终显示和点击交互仍需要用户实际查看。


## 0.3.0 快捷面板

- 51 项核心测试通过。新增 6 项验证配置增减、恢复、排序、显式空配置、未知/重复 ID、测试模式不写用户配置，以及清洁模式 Esc 长按/松开/自动重复/一分钟超时。
- 原生 NSPopover 打开/关闭自检通过，显式限定宽度与屏幕可用高度，防止 SwiftUI 内容测量导致面板尺寸异常。
- 自己的 NSView 导出浅色、深色、编辑列表和清洁提示图；已人工检查默认 15 项操作及编辑界面的标签、排序按钮。
- System Events 深色/Dock/菜单栏脚本与 Finder 废纸篓脚本完成编译检查，没有执行；实际使用时仍受系统自动化权限控制。
- 清洁模式未在用户设备上启动全局按键拦截；测试了退出策略，实际事件拦截及特殊系统快捷键行为仍需辅助功能权限后的交互验收。
- 清洁生命周期包含超时、长按 Esc、鼠标退出、应用失焦、用户会话锁定、系统休眠、显示器变化和事件 tap 被停用。
- 防休眠时限计时器加入 common run-loop mode，防止打开文字菜单时推迟释放；退出清理 idle/display 两种断言。
- 日志 .build/quick-tests.log、.build/quick-build.log、.build/quick-smoke.log；预览 docs/screenshots/quick-panel.png、quick-panel-dark.png。

- 最终包实机自检：短暂创建并释放系统/亮屏两种防休眠断言通过，5 个系统应用 bundle ID 全部解析成功，未修改持久电源配置。

## 0.4.0 全局快捷键与独立剪贴板

- 63 项核心测试通过。新增 12 项覆盖保留按键、组合冲突、清除 / 修改 / 恢复持久化、升级时用户组合优先、未知 ID 保留、测试模式不写偏好、面板布局 / 数字行为保存、搜索与输入法不误触、数字 / 小键盘 / 修饰键、筛选、选择边界及负坐标显示器。
- 最终包自检确认 149 项功能 ID 唯一，所有 FinderActions 和 QuickAction 均有设置条目；13 组默认按键无内部重复且满足验证规则。
- 真实 NSPanel 可成为 key window；NSEvent 验证方向选择、数字选择、纯文本复制路由、仅复制偏好、中文组词时回车不粘贴、搜索输入数字保留、Esc 关闭及重复呼出切换。选择动作通过注入回调记录，未向外部应用粘贴。
- 使用独立 NSPasteboard 验证文本、RTF、多表示、纯文本移除格式、PNG 原数据及文件 URL 往返；确认通用剪贴板 changeCount 未被测试改变。
- 真实 Carbon 快捷键注册、应用事件分发、更换绑定和注销均通过。修正了初版自检在主队列闭包里阻塞等待该队列的异步回调问题，最终采用异步续接检查；没有向系统发送模拟全局按键。
- 自己的视图导出并检查：横向、竖向、深色、短语、快捷键指南、设置，以及原有 8 个主页面。常用剪贴板入口优先展示，移除多余的分段控件标签。
- 最终日志：.build/shortcuts-tests.log、.build/shortcuts-build.log、.build/shortcuts-smoke.log；导出：.build/smoke-shortcuts-final；文档预览：docs/screenshots/clipboard-*.png、shortcut-*.png。
- 主程序 / Finder 扩展 / 7-Zip 的目标仍为 x86_64、minimum macOS 12.0；实际运行 macOS 13.7.8。尚未完成 macOS 12 实机、其他应用辅助功能粘贴、各种原生全屏 / 多屏及与第三方全局热键冲突的人工验收。

## 0.4.1 Finder 点击与安装位置

- 69 项核心测试通过。新增 6 项覆盖仅保留菜单 tag 时的请求恢复、旧菜单点击不会指向新文件、请求表过期、中文/空格/参数字符编码、非法/过长请求拒绝、移动/重命名后的包含应用定位、失效旧路径回退与错误应用拒绝。
- 原生 GUI 自检构造没有 representedObject 的 NSMenuItem，将其 tag 解析回原请求，再确认主程序正确保存待处理 action 与原路径；没有直接执行文件操作。既有截图、剪贴板、监控和快捷键自检全部通过。
- 启动测试用 NSWorkspace 指定实际 .app 路径，验证完全退出后的冷启动、进程运行时第二次请求、同一 PID 复用、中文及特殊字符文件路径保持完整、主窗口可见并定位访达页面，测试文件内容未变。
- 在用户已移动的 `/Applications/iTools.app` 更新至 0.4.1，替换前对原 0.4.0 应用包归档备份并检查 ZIP；签名校验后更新 LaunchServices / PlugInKit，保留扩展启用状态。开发副本的注册被移除，安装位置为唯一登记的 Finder 扩展。
- 测试日志：.build/finder-fix-tests.log、.build/finder-fix-build.log、.build/finder-fix-smoke.log、.build/finder-launch-built.log、.build/finder-launch-installed.log、.build/finder-fix-install.log。
- 测试覆盖缺失附加对象的回调、真实主程序启动和请求接收；未自动操作用户 Finder 的右键菜单。用户可重新打开右键菜单点击项目，主程序展示请求后仍需「确认并执行」。


## 0.5.0 Finder 直接执行

- 核心测试 **73 项通过，0 失败**，新增内部请求协议隔离、所有动作往返、重复 / 未知 / 过长 / 无效参数拒绝、逐次点击编号及移动后组件定位测试。
- Debug / Intel Release 构建通过。新增的后台操作组件与主程序、Finder 扩展均为 x86_64 / macOS 12.0 部署目标；完整应用通过递归严格签名校验。
- 通过真实 Launch Services 对构建包及 `/Applications/iTools.app` 各运行 **22 次直接请求**：7 种新建格式、同名编号、隐藏 / 显示、跨目录剪切粘贴、SHA-256、扫描、ZIP / 7z、错误处理及异步排队。真实临时文件的结果通过验证，原文件未被覆盖。
- 冷启动、热启动保持同一 accessory 进程；没有新建主程序进程，测试期间可见组件窗口为 0；重复投递同一个请求未重复新建。内部协议没有全局 URL handler。
- 终端测试检查选中文件的父目录与选中文件夹原样传给 Terminal 打开函数。**这一集成测试用观察钩子替代实际 Terminal 启动与 Finder reveal**，没有向用户终端输入命令或读取 / 改写用户剪贴板；结果对话框在该模式记录标题，不弹出。真实鼠标右键和专用对话框仍需日常实机交互验收。
- 原有应用 GUI 自检通过，包括 149 个快捷键动作、Carbon 注册 / 分发 / 替换 / 注销、独立剪贴板面板、主界面渲染、OCR、菜单栏、Finder 公共链接仅待确认及压缩加密。
- 已将安装位置更新到 0.5.0，原 0.4.1 应用 ZIP 备份保存在 `.build/install-backups`。只重新登记 iTools 扩展，PlugInKit 保留启用，登记路径为 `/Applications/iTools.app/Contents/PlugIns/IToolsFinder.appex`。
- 本轮日志：`.build/finder-direct-tests.log`、`finder-direct-build.log`、`finder-direct-integration.log`、`finder-direct-installed.log`、`finder-direct-smoke.log`、`finder-direct-install.log`。实际运行系统仍为 Intel / macOS 13.7.8；macOS 12 兼容性来自部署目标及可用性编译检查。


## 0.6.0 优先系统联动

- 核心测试 **76 项通过**。新增系统应用选择参数、禁止给其他动作附加应用参数、多选应用交集与系统顺序、压缩需要密码与普通损坏区分；未加密档案不先询问密码。
- GUI 自检通过：标准 NSURL 文件剪贴板读写、部分移动后保留未完成项、外部拷贝文件、用户中途复制新内容后不覆盖、旧剪切失效；测试使用独立 pasteboard，不读取或修改用户剪贴板。
- 重命名 / 批量重命名 / 编码修复在同一窗口输入、预览、应用，已导出自身 NSView 并检查布局；原有 149 个快捷键及剪贴板、菜单栏、8 个页面自检继续通过。
- 已通过 macOS NSWorkspace.recycle 将唯一合成 TXT 移到系统废纸篓，没有附加确认或主窗口。CLI 从废纸篓还原时被 macOS 隐私保护拒绝，未申请完全磁盘访问，也未修改权限；该合成「未命名.txt」保留在系统废纸篓（来源 `.build/finder-native-built-2/paste destination/未命名.txt`，内容为测试文本）。没有改动用户既有废纸篓文件。
- 因上述环境限制，完整重复测试中的回收函数使用测试目录内的替代实现，验证压缩校验 / 原件检查 / 回收回调 / 失败处理；其他文件操作仍真实执行。终端、应用打开和 Finder reveal 沿用观察钩子；真实 Finder 右键点击、接收者选择等仍需实际使用验收。
- 测试须串行运行：GUI 自检会主动启动主程序，不能与「未拉起主程序」的进程检查同时运行。
- 日志：`.build/finder-native-tests.log`、`finder-native-build.log`、`finder-native-integration.log`、`finder-native-smoke.log`；窗口渲染位于 `.build/smoke-finder-native`。

- 最终构建包及 `/Applications/iTools.app` 各通过 **29 项直接请求回归**，没有新主程序进程或可见主窗口。安装版 0.6.0 与构建产物四个可执行文件逐项一致，均为 x86_64 / minos 12.0；递归严格签名及 ZIP 完整性校验通过。原 0.5.0 应用已归档备份，Finder 扩展保持启用、只登记安装位置。

## 0.6.1：Finder 沙盒首次启动修复（2026-09-10）

- 用户重启后的系统日志明确记录 `NSOSStatusErrorDomain -10820 / kLSAppDoesNotClaimTypeErr`，新建 TXT 和进入终端均在 Launch Services 转交阶段失败。安装签名正常。使用相同沙盒 entitlement 的独立探针成功复现旧的「打开未注册内部 URL」失败；此前普通进程的启动测试不足以覆盖这个边界。
- 新通道由 `FinderLaunchEvent` 共用：显式 `openApplication` + `aevt/oapp` 的私有请求列表参数，不注册公开 URL，不新增自动化授权。接收器在 `applicationWillFinishLaunching` 注册。普通启动没有操作参数时不执行文件动作；异常列表整体拒绝。
- **81 项核心测试通过**，包含新增的启动参数往返、公共链接/错误事件/非文本内容拒绝、列表数量限制、不激活窗口、错误提示及安装路径替换设置。
- 构建包与 `/Applications/iTools.app` **分别通过真实沙盒冷、热启动及 29 项操作回归**。每次先移除仅被测后台组件的旧 Launch Services 注册，并确认组件未运行；沙盒发送器无法写测试目录（实际验证拒绝写入），后台首次创建 TXT、第二次创建重名编号文件，原文件内容保留，Finder 实际选中文件，主程序进程集合不变。
- 批量测试会话由普通控制器启用隔离钩子，再由同一个沙盒发送器投递全部请求，覆盖新建多格式、终端文件父目录/文件夹、隐藏显示、剪切粘贴、哈希扫描、ZIP/7z、校验、回收回调、解散、写权限、打开方式、错误路径、队列和重复 UUID。29 份回执均保持同一 accessory PID、没有 iTools 可见窗口，也没有启动主程序。终端/外部应用打开和回收在批量回归中使用钩子；用户剪贴板和废纸篓未被本轮测试改写。
- 测试方式调整：NSWorkspace 实测过滤了沙盒调用方的 launch arguments 和环境变量，因此没有用测试钩子的启动成功冒充实际冷启动。首次两条 TXT 请求使用未经修改的真实组件；它们会显示测试目录的 Finder 窗口。旧的环境变量测试尝试已移除。
- 已安装 **0.6.1 / build 9**，旧 0.6.0 保存于 `.build/install-backups/iTools-0.6.0-8e50e830-2878-43ec-823b-f132ec2ec9c9.zip`。扩展保持启用并仅登记 `/Applications/iTools.app`。主程序、扩展、操作组件、7zz 均为 x86_64 / minos 12.0，安装与构建产物 SHA256 逐项一致；严格递归签名和 `iTools-0.6.1-intel.zip` 完整性校验通过。
- 本轮没有重启用户电脑，也未自动点击真实 Finder 菜单；验证的是与扩展一致的沙盒发送路径、清除该组件旧注册后的进程冷启动和实际文件结果。macOS 12 实机及真正注销/重启后菜单点击仍需手动验收，不能以本机 macOS 13 测试替代。

可复查日志：`.build/finder-reboot-tests.log`、`.build/finder-reboot-sandbox-built.log`、`.build/finder-reboot-sandbox-installed.log`、`.build/finder-reboot-install.log`、`.build/finder-reboot-binaries.log`；汇总在 `dist/verification.txt`。测试目录为 `.build/finder-reboot-sandbox-built-2` 和 `.build/finder-reboot-sandbox-installed-1`。

## 0.7.0：自定义 Finder 一级菜单（2026-09-10）

- **86 项核心测试通过**。新增菜单默认布局、跨分组提升、无重复/遗漏、隐藏空分组与空总菜单、未知未来 ID 保留但不渲染、损坏配置安全回退。
- 原生 NSMenu 验证通过：未选择、常用组合、单独提升打开方式、全部提升，共 47 项操作完整保留；原分组中不重复显示已提升项；tag 回调仍携带正确文件/目录，打开方式保留默认应用与其他应用选择。无选择上下文时叶子菜单禁用。
- 专用配置域使用扩展只读授权。`scripts/test-finder-menu-preferences.py` 实际验证沙盒进程不能写工作区，但可读菜单配置；同一 PID 连续读到主程序更新、清空选择和新配置，另一个新进程仍能读到持久化结果。只使用随机测试键，测试后清除，没有修改用户真实菜单选择。
- 原生界面完整自检最终通过：新面板浅色/深色、8 个主页面、剪贴板焦点与数字/方向键/IME/Escape、149 项快捷命令、Carbon 注册和释放、状态栏与快捷面板。早期新增设置快照影响了后续焦点自检；快照渲染改至焦点检查之后，未修改剪贴板运行逻辑。浅色按钮文字对比度已修正，导出图像已逐项查看。
- `/Applications/iTools.app` 已更新到 **0.7.0 / build 10**。安装版通过真实沙盒冷/热启动新建 TXT 和 **29 项直接操作回归**；批量测试中的终端/外部应用打开、回收和剪贴板使用原有隔离钩子。新菜单位置不改变执行通道，不启动主程序。
- 已验证安装包内实际 Finder 扩展 entitlement：沙盒开启，仅对 `app.itools.mac.finder-menu` 偏好域增加只读访问。主程序、扩展、操作组件、7zz 均为 x86_64 / minos 12.0，构建与安装的 SHA256 一致。严格签名、ZIP 完整性校验通过；扩展保持启用且仅登记安装位置。
- 旧版备份：`.build/install-backups/iTools-0.6.1-8d954bec-5d99-44f0-8505-4c6ff5fb36c4.zip`。本轮没有重启电脑或自动点击真实 Finder 菜单；验证覆盖共用 NSMenu 构建器、真实沙盒配置读取及后台执行。macOS 12 实机仍待验收。

日志：`.build/finder-menu-tests.log`、`.build/finder-menu-preferences.log`、`.build/finder-menu-smoke.log`、`.build/finder-menu-installed.log`、`.build/finder-menu-binaries.log`；汇总：`dist/verification.txt`。设置预览：`docs/screenshots/finder-menu-settings.png`、`docs/screenshots/finder-menu-settings-dark.png`。


## 0.8.0 自启动开关 · 2026-09-10

- 已安装到 `/Applications/iTools.app`，版本 0.8.0 / build 11，Intel x86_64 / macOS 12.0 部署目标。主程序、Finder 扩展、文件操作组件、自启动组件、7zz 共 5 个可执行文件完成架构、部署目标、签名与构建/安装哈希核对。
- 94 项核心测试全部通过，新增自启动状态、首次注册 notFound、兼容作业状态、异步开关失败与重试，以及登录事件识别测试。日志：`.build/login-item-tests.log`。
- macOS 13.7.8 的真实 ServiceManagement 注册成功：disabled → enabled → disabled，开启和关闭均无错误；新进程读取恢复后的关闭状态。未保留启用状态。日志：`.build/login-item-installed.log`；系统回执：`.build/login-item-installed-final/registration.json`。
- 显式登录事件的冷启动只出现菜单栏、无主窗口、无 Dock 图标；再次投递登录事件不激活窗口；手动重新打开显示主窗口。实际内置自启动组件正确定位安装目录，主程序已运行时退出且不重复启动。
- 已安装版完整 GUI 自检通过：149 项快捷键、剪贴板面板焦点与数字键、菜单栏读数、Finder 一级布局、8 页面和深色总览。自启动设置的浅色关闭/深色待允许预览已导出并目视检查，主设置页实际显示「未开启」。日志：`.build/login-item-smoke.log`，图像：`docs/screenshots/login-settings.png` 和 `login-settings-approval.png`。
- Finder 沙盒回归通过：生产模式冷/热新建 TXT，以及 29 项直接操作回归，未打开主程序；Terminal、应用交接及废纸篓使用隔离观察钩子。日志：`.build/login-item-finder.log`。
- 包：`dist/iTools-0.8.0-intel.zip`，ZIP 完整性、签名和 SHA256 已核验。初始 0.7.0 安装备份保存在 `.build/install-backups/iTools-0.7.0-da5d98be-9cf5-4948-8ca9-931182878b74.zip`。

验证范围：本轮没有注销用户或物理重启，macOS 12 分支仍需 Monterey 真机登录验收。第一次集成运行因系统首次状态 notFound 跳过注册测试，随后按 Apple DTS 说明修正状态映射并通过最终真实注册/注销验证；没有把跳过记录作为注册通过依据。


## 0.8.1 侧边栏整行点击 · 2026-09-10

主窗口的统一导航按钮在 label 内填满可用宽度，并在内边距、背景之后使用矩形 contentShape，将图标、文字及行内空白纳入点击范围。全部 8 个页面复用同一处修改，保留原布局、选中样式及原生 Button 语义。

- Release 构建与完整签名通过；已安装到 `/Applications/iTools.app`，版本 0.8.1 / build 12。
- 现有原生 GUI 自检通过：8 页面与深色总览、快捷键和剪贴板面板、菜单栏、Finder 布局、自启动状态预览；已查看窗口与效率页渲染，侧边栏布局保持原样。本轮未通过桌面鼠标自动化点选侧边栏。日志：`.build/sidebar-smoke.log`。
- 5 个可执行文件均为 x86_64 / macOS 12.0 部署目标，构建与安装版本哈希一致。日志：`.build/sidebar-binaries.log`。
- ZIP 完整性与 SHA256 已验证：`dist/iTools-0.8.1-intel.zip`。

本轮仅修改导航按钮命中区域，未新增或重复运行核心单元测试，未重新注册自启动项目。

## 0.9.0 统一快捷键面板 · 2026-09-10

- 核心测试 **98 项通过，0 失败**。新增目录覆盖全部动作且不重复、未知动作回退、按功能归类、跨分类多词 / 按键搜索以及已设置过滤。日志：`.build/shortcut-center-tests-final.log`。
- 指南与编辑共用一个浮动窗口，包含 8 个整行可点击分类、用途卡片及行内录入。生产清单全部 149 个动作各出现一次，保留原命令 ID 和存储格式。剪贴板数字键、使用行为和横竖布局使用同一份原有偏好。
- 原生自检验证实际 `RecorderView` 成为窗口第一响应者，并向该响应者发送应用内按键事件；普通文字和重复组合被拒绝。真实 Carbon 临时注册造成的系统占用在保存时报告错误，原绑定保留；释放占用后保存 / 清除正常，Esc 只取消编辑，搜索、分类入口、失焦和关闭均恢复全局按键。
- 自检模型禁用持久化，测试结束恢复原绑定，并核对 `shortcuts.v1` 原始数据未被改写。没有向其他应用发送模拟全局按键，没有切换系统自启动状态。
- 导出并目视检查了浅色 / 深色剪贴板分类、常用入口、访达分组、窄窗口单列、跨分类搜索、空结果、已设置过滤和行内冲突。禁用的保存按钮已采用明确文字颜色，避免浅色外观下文字不可见。

本轮验证使用 Intel / macOS 13.7.8；macOS 12 兼容性通过部署目标与编译可用性检查，仍需 Monterey 真机交互验收。界面验证使用自身 NSView 和真实控制器，没有自动点击桌面上的其他应用。

最终构建日志：`.build/shortcut-center-build-final.log`。一次完整自检在旧剪贴板检查中未取得键盘焦点而停止（保留 `.build/shortcut-center-smoke-final.log`）；同一构建重新运行后，包括该焦点检查及新增编辑检查在内的全部自检通过，日志：`.build/shortcut-center-smoke-verified.log`。没有通过跳过或放宽焦点断言来获得通过结果。预览位于 `.build/smoke-shortcut-center-verified`，文档使用其中的最终图像。

已更新 `/Applications/iTools.app` 至 **0.9.0 / build 13**，Finder 扩展保持启用且只登记安装位置。主程序、扩展、文件操作组件、自启动组件及 7zz 共 5 个可执行文件均为 x86_64 / minos 12.0，安装与构建 SHA256 一致，完整签名校验通过。ZIP 完整性及 SHA256 已验证：`dist/iTools-0.9.0-intel.zip`。日志：`.build/shortcut-center-install.log`、`shortcut-center-binaries.log`、`shortcut-center-package.log`；汇总：`dist/verification.txt`。

旧 0.8.1 备份：`.build/install-backups/iTools-0.8.1-92976a2c-fbd2-41c6-867a-8da4349767c4.zip`。本轮未重新注册或修改自启动开关，也未改写已有快捷键、剪贴板布局或 Finder 菜单偏好。

## 0.9.1 更多操作图标修正 · 2026-09-10

快捷键面板的共用 `ShortcutActionRow` 明确隐藏原生菜单下拉指示器，只显示三点图标；菜单及 label 使用 30 × 30 pt 区域并保留原生 Menu 和辅助功能名称。全部 149 项功能共用此修改，不影响执行或清除逻辑。所用 `menuIndicator` 经本地 SDK 确认为 macOS 12.0 可用。

- Release 构建、签名和现有完整原生 GUI 自检通过；已目视检查浅色、深色及窄窗口单列预览，三点旁不再出现下拉箭头。未新增或重复运行核心单元测试，未用桌面鼠标自动化点击菜单。
- 已安装 **0.9.1 / build 14** 到 `/Applications/iTools.app`。5 个可执行文件均为 x86_64 / minos 12.0，构建与安装哈希一致。Finder 扩展保持启用，既有偏好未修改。
- 安装包 `dist/iTools-0.9.1-intel.zip` 的完整性和 SHA256 已验证。旧版备份：`.build/install-backups/iTools-0.9.0-79cafcf0-cd9d-4d96-b096-aa484d9cbb2c.zip`。

日志：`.build/shortcut-menu-build.log`、`shortcut-menu-smoke.log`、`shortcut-menu-install.log`、`shortcut-menu-binaries.log`、`shortcut-menu-package.log`。预览：`.build/smoke-shortcut-menu`；文档截图已更新。实机系统为 Intel / macOS 13.7.8。

## 0.10.0 屏幕底部剪贴板 · 2026-09-10

- 核心测试 **101 项通过，0 失败**。新增屏幕可用区域与 Dock 间距、负坐标 / 小屏边界、首次默认横向且保留明确竖向偏好的测试。旧布局存储值未改变。
- 真实面板控制器验证横向窗口取得焦点、实际 frame 与 `NSScreen.visibleFrame` 计算结果一致；方向键、类型筛选后的数字选择、空结果不使用旧记录、关闭和再次呼出均通过。原有搜索 / IME / Esc、文本 / 富文本 / 图片 / 文件私有剪贴板回归通过。
- 已导出并目视检查底部卡片的浅色、深色、窄屏和空结果，以及保留的竖向样式。黑白图片的浅深色预览均经 OCR 验证保留 Monterey 文字；缩略图不改变复制时使用的原始内容。检查原始分辨率 PNG，避免预览工具缩放带来的显示差异。
- 最终完整原生 GUI 自检通过，包括全部 149 项快捷键目录、真实行内录入响应者与系统快捷键冲突、Finder 一级菜单、状态栏及自启动设置预览。未向其他应用发送全局按键；测试使用禁用持久化的偏好模型、私有剪贴板及合成样例。
- 之前两次运行在原有快捷键编辑检查中遇到首次布局焦点竞争（日志 `clipboard-bottom-smoke.log`、`clipboard-bottom-smoke-verified.log`）。测试现先等待指南首帧布局，再模拟用户进入编辑；保留全部焦点与冲突断言，最终 `clipboard-bottom-smoke-release.log` 全部通过。
- 已安装 **0.10.0 / build 15** 到 `/Applications/iTools.app`。主程序、Finder 扩展、文件操作组件、自启动组件、7zz 共 5 个可执行文件均为 x86_64 / minos 12.0，构建与安装 SHA256 一致，完整签名校验通过。Finder 扩展保持启用且只登记安装位置；没有更改自启动开关或用户已有快捷键。
- 安装包 `dist/iTools-0.10.0-intel.zip` 的 ZIP 完整性与 SHA256 已核验。旧版备份：`.build/install-backups/iTools-0.9.1-3b2ff942-2c55-46d0-b53a-a339e9b12029.zip`。

日志：`.build/clipboard-bottom-tests.log`、`clipboard-bottom-build-release.log`、`clipboard-bottom-smoke-release.log`、`clipboard-bottom-install.log`、`clipboard-bottom-binaries.log`、`clipboard-bottom-package.log`。最终图片位于 `.build/smoke-clipboard-bottom-release`，文档截图已同步。

实机系统为 Intel / macOS 13.7.8；macOS 12 实机、物理多显示器和原生全屏空间中的交互仍需实际验收。本轮没有自动化点击桌面上的其他应用或改变用户剪贴板记录。

## 0.11.0 主窗口与指标面板材质 · 2026-09-10

- 主窗口采用统一石墨侧栏和浅深色工作区；设置等功能分区、剪贴板记录、截图编辑区和应用集成卡片共用边界与材质。主窗口内容区通过环境值启用分区卡片，独立快捷键工作台和底部剪贴板保持原布局。
- 指标弹框使用原有实时数据，增加曲线面积、使用率轨道及类型色图标；系统应用独立排列，快捷操作区分悬停、开启和禁用状态。标准 540 × 760 pt 预览完整显示默认 15 项操作；540 × 500 pt 保持滚动内容和固定底栏。更多自定义项目仍可滚动访问。
- Release 编译、应用组装与签名通过。初次编译已成功，但沙盒内 `iconutil` 返回 Invalid Iconset；同一图标集经获准的沙盒外转换通过，随后完整构建通过。最终日志：`.build/interface-build-release.log`。
- 完整原生 GUI 自检通过：149 项快捷键、真实 Carbon 注册与录入焦点 / 冲突恢复、底部剪贴板和图片预览 OCR、Finder 47 项菜单分布、菜单栏指标及自启动设置预览。日志：`.build/interface-smoke-release.log`。本轮没有改动核心业务模型，未新增或重复执行核心单元测试。
- 导出全部 8 个主页面，并增加深色设置 / 系统状态、最低内容宽度总览 / 设置，以及紧凑指标弹框。已目视检查重点页面的文字对比度、菜单图标、控件边界、图表填充和操作可见性；第一轮过高的指标卡片已收紧。最终导出位于 `.build/smoke-interface-release`，17 张主界面与面板预览已同步到 `docs/screenshots`。
- 已安装 **0.11.0 / build 16** 到 `/Applications/iTools.app`；5 个可执行文件均为 x86_64 / minos 12.0，构建与安装 SHA256 一致，4 个 bundle 的版本与最低系统要求一致，严格签名验证通过。Finder 扩展保留启用状态，既有快捷键、外观选择、自启动与其他偏好不迁移。
- 包：`dist/iTools-0.11.0-intel.zip`，ZIP 完整性及 SHA256 通过。备份：`.build/install-backups/iTools-0.10.0-7b5247e5-3117-44fb-9cdf-442b2bb7d735.zip`。安装、二进制与包校验日志分别为 `.build/interface-install.log`、`interface-binaries.log`、`interface-package.log`。

验证使用 Intel / macOS 13.7.8。macOS 12 仍是编译部署目标，尚未完成 Monterey 实机验收。界面检查使用本应用 NSView 渲染与自身控制器，不是对桌面其他应用的鼠标操作测试。自检使用合成剪贴板 / 截图样例和原有只读系统采样，没有替换用户数据或修改系统外观偏好。

## 0.12.0 iCopy 布局与原生毛玻璃 · 2026-09-10

- 按用户提供的 iCopy 图片重新布局：炭灰透明侧栏、居中品牌、彩色分类图标、卡片外分组标题、半透明圆角内容面板。移除总览深蓝横幅；设置短内容双列显示，最低宽度改为单列。
- 主窗口与顶部指标面板使用同一原生 `NSVisualEffectView` 背景和轻微淡色染色，浅深色分别适配；遵守「减少透明度」系统设置。
- 新增完整窗口检查：内容高度覆盖整个 NSThemeFrame，标题栏透明、标题隐藏且无分隔线，窗口本身非不透明；三个系统按钮均位于侧栏背景内，真实 hitTest 仍命中原生按钮，没有被顶部拖动区遮挡。导出包括按钮的完整窗口，避免仅检查内容区而遗漏顶栏色差。
- 受控背景实验曾在 `.build/glass-smoke-release.log` 中触发透色像素断言失败。进一步用不含 SwiftUI 的原生 NSVisualEffectView 对照：后方橙 / 蓝测试窗口本身确实改变颜色，但 `.hudWindow` 与 `.underWindowBackground` 的单窗口及指定双窗口捕获均返回固定玻璃底色。日志：`.build/glass-capture-materials.log`。因此移除这一不适用本机捕获方式的断言，保留全部窗口配置、材质及按钮命中检查；不将导出图片宣称为实时桌面模糊的像素验收。实验只涉及本次创建的窗口，没有请求额外录屏权限或捕获其他应用。
- 最终构建 `.build/glass-build-final.log` 成功。直接执行二进制的两次回归在剪贴板浮窗键盘焦点处中断（`glass-smoke-final.log`、`glass-smoke-verified.log`）；同一构建通过 macOS LaunchServices 正常打开后，完整回归全部通过：`.build/glass-smoke-launch.log`。没有改动或跳过剪贴板焦点断言。
- 最终回归覆盖 149 项快捷命令及真实 Carbon 注册、剪贴板横竖面板与图片 OCR、47 项 Finder 菜单、自启动设置预览、菜单栏指标、8 个主页面，以及浅深色和最低宽度的完整窗口框检查。导出位于 `.build/smoke-glass-launch`，文档预览已同步。核心业务模型未修改，本轮未重复执行核心单元测试。
- 已更新 `/Applications/iTools.app` 为最终 **0.12.0 / build 17**。安装前该位置已有本轮较早的 0.12.0 构建；按确切 SHA256 确认并备份后替换，备份为 `.build/install-backups/iTools-0.12.0-preview-e6ed837d-9c45-4475-b00e-c814e16eea1d.zip`。安装日志 `.build/glass-install-final.log`。
- 5 个二进制均为 x86_64 / minos 12.0，安装与构建 SHA256 一致；4 个 bundle 版本一致，严格签名验证通过。Finder 扩展保持启用。分发包 `dist/iTools-0.12.0-intel.zip` 完整性及 SHA256 已校验；日志 `.build/glass-binaries-final.log`、`.build/glass-package.log`。

实机验证系统为 Intel / macOS 13.7.8；macOS 12 仍为编译部署目标。完整窗口图片用于布局、按钮位置与对比度检查，不能替代在用户桌面上移动窗口时的实时毛玻璃观感验收。

## 0.12.1 透明滚动条轨道 · 2026-09-10

- 主窗口、顶部指标面板、快捷键中心、剪贴板、Finder 菜单设置及截图缩略图区改用 GlassScrollView。清除滚动视图与 clip view 的底色，GlassScroller 只覆盖轨道绘制；原生滑块、拖动处理、常驻 / 自动隐藏样式和系统偏好保留。
- 独立原生组件对照验证浅色 / 深色 legacy 滑块：实色轨道消失；发往测试窗口自身的鼠标拖动事件将内容从 y=0 滚至 y=408，target/action 仍为原 NSScrollView。日志 `.build/scroll-probe/result.log`；没有向桌面其他应用发送输入。
- 最终构建及完整原生 GUI 回归一次通过，使用 LaunchServices 正常启动。覆盖 149 项快捷命令、剪贴板焦点与横向滚动选择、47 项 Finder 菜单、菜单栏读数、8 个主页面、浅深色及最低宽度窗口框。已目视检查总览、深色设置和快捷面板的透明轨道。日志 `.build/scrollbar-build.log`、`.build/scrollbar-smoke.log`；图片 `.build/smoke-scrollbar`，文档预览已同步。核心业务模型未改，本轮未重复核心单元测试。
- 已安装 0.12.1 / build 18；5 个二进制均为 x86_64 / minos 12.0，构建与安装 SHA256 相同，4 个 bundle 版本一致，签名及分发 ZIP 校验通过。Finder 扩展保持启用，系统滚动条偏好未改。旧版备份 `.build/install-backups/iTools-0.12.0-462f784d-65c3-4dcd-a13b-36c1ee68e662.zip`；安装、二进制与打包日志为 `.build/scrollbar-install.log`、`scrollbar-binaries.log`、`scrollbar-package.log`。

实机系统 Intel / macOS 13.7.8；macOS 12 兼容性仍由部署目标和可用性编译检查覆盖。

## 0.12.2 顶部面板柔和彩色图标 · 2026-09-10

- 快捷操作使用浅色半透明底座和按用途分类的彩色字形；启用时增加填色和勾选角标，悬停使用透明高亮。已查看浅色、深色和紧凑高度面板预览，常用 15 项入口仍可见。
- 仅顶部面板启用 softIndicators：滑块绘制宽度缩至 5 点，降低浅色外观下的填充浓度，透明轨道保持不变；保留原生命中区域和事件跟踪，高对比度模式增加填充浓度。独立组件浅深色拖动检查均将内容从 y=0 移至 y=408，日志 `.build/soft-panel-scroll-probe.log`。
- 最终构建及完整原生 GUI 回归通过，包含主窗口、顶部面板、149 个快捷命令、剪贴板焦点和图片预览、47 项 Finder 菜单及登录设置预览。日志 `.build/soft-panel-build.log`、`.build/soft-panel-smoke.log`；面板导出 `.build/smoke-soft-panel`，文档四张快捷面板图片已同步。未改动核心业务模型，未重复运行核心单元测试。
- 已安装 0.12.2 / build 19。5 个二进制 x86_64 / minos 12.0，安装与构建 SHA256 一致，4 个 bundle 版本一致，签名及 ZIP 完整性检查通过。原 0.12.1 备份 `.build/install-backups/iTools-0.12.1-61188085-76a5-449c-a227-514318c99b40.zip`。安装、二进制与打包日志：`.build/soft-panel-install.log`、`soft-panel-binaries.log`、`soft-panel-package.log`。

实机验证仍为 Intel / macOS 13.7.8；macOS 12 为编译部署目标。


## 0.12.3 — 主窗口浅色滑块与移除应用集成（2026-09-10）

- 主窗口共用的 `GlassScrollView` 启用 `softIndicators`，七个页面的外侧滚动条复用顶部弹框的 5 pt 浅色滑块、透明轨道和浅深色适配。原生滚动、拖动范围及系统滚动条偏好保留。
- 移除应用集成页面、模型和检测服务、原应用启动/图片交接、页面快捷键及四个原应用快捷键，清理总览和设置能力说明。快捷键工作台变为七类、144 项命令；系统应用快捷入口及 Finder 文件工具保留。
- 20 项快捷键及分类测试全部通过，包括用旧版五项集成绑定模拟升级：旧动作不再注册或占用组合键，其余自定义绑定、手动清除状态和重启后的新分配保留。仅使用隔离的 UserDefaults 测试域。日志 `.build/main-cleanup-tests.log`。
- 构建及完整原生 GUI 自检通过：144 项动作各归类一次、Carbon 注册/冲突/注销、剪贴板面板、47 项 Finder 菜单、菜单栏与登录设置、七个主页面。完整窗口检查确认原生毛玻璃、标题栏按钮和透明浅色滑块。目视检查系统状态、深色设置与七类快捷键工作台，导出位于 `.build/smoke-main-cleanup`，当前文档截图已更新。日志 `.build/main-cleanup-build.log`、`.build/main-cleanup-smoke.log`。
- 安装至 `/Applications/iTools.app`，原 0.12.2 已备份；四个 bundle 均为 0.12.3 / build 20，五个可执行文件均为 x86_64、最低 macOS 12，构建/安装 SHA256 相同且完整签名有效，Finder 扩展已注册。包 `dist/iTools-0.12.3-intel.zip` 的 ZIP 完整性已验证，SHA256 为 `7aaa890d9d5c4837e9bd57ab715595f97a50f2b9a59c4edf265aa5f6b03d956f`。

## 0.13.0 权限状态、提示层级与粘贴（2026-09-10）

- 23 项粘贴就绪 / 快捷键 / 分类测试通过；随后收紧超时判断后，3 项粘贴边界测试再次通过。覆盖目标关闭、剪贴板变化、修饰键未释放、目标未激活，以及已到截止时间但目标刚激活时拒绝发送。
- 授权窗口自检注入未授权 / AX 已授权但事件发送未授权 / 均已授权状态，检查单实例、层级与焦点、回到系统设置时可隐藏、刷新不重试、拒绝粘贴不改剪贴板和不消耗队列。没有实际申请隐私权限或向其他应用发送按键。
- 初次原生检查发现普通 NSPanel 无法可靠取得焦点，已显式允许成为 key window；移除快捷键面板执行动作时多余的目标应用激活。后续检查又发现同步嵌套 RunLoop 无法及时处理主队列激活通知，验证流程改为异步等待；保留失败日志，未降低 key-window 断言。
- 重新打开应用时的忙碌/启动错误在授权窗口内显示，避免再次产生被覆盖的主窗口错误框。
- 固定本地证书签名的实际 designated requirement 绑定 app.itools.mac 与证书哈希，已确认不再仅依赖二进制 cdhash。首次由临时签名迁移仍需用户重新授权；本地签名不是 Developer ID 公证。
- 本轮没有以单元测试或模拟授权代替真实跨应用粘贴、窗口调整的端到端验收，macOS 12 实机及其他 Intel 设备仍需对应环境。
- 最终完整 GUI 回归通过：授权窗口 visible/key/appActive 均为 true，层级为 8、主窗口为 0；7 个主页面及浅深色/窄窗口、144 条快捷命令、47 项 Finder 动作均通过既有原生自检。
- 0.13.0 / build 21 已安装到 `/Applications/iTools.app`，旧 0.12.3 已备份。四份 bundle 清单一致；五个可执行文件均为 x86_64、minos 12.0，构建与安装版本逐一 SHA-256 相同；严格递归签名校验、ZIP 完整性校验通过。
- 安装后只读诊断：辅助功能 false、事件发送 false、屏幕录制 false、麦克风 notDetermined。已向用户展示重新授权步骤；这些状态不能由程序代替用户开启，尚未据此声称真实跨应用粘贴/窗口布局验收通过。
- 日志：`.build/permissions-tests.log`、`permissions-timeout-tests.log`、`permissions-final-build.log`、`permissions-final-smoke.log`、`permissions-install.log`、`permissions-binaries.log`、`permissions-installed-status.json`、`permissions-package.log`。图片：`docs/screenshots/permission-guide.png`（模拟未授权的开发路径说明）。
- 默认沙盒内的 codesign 校验无法读取当前用户本地代码签名信任，返回 CSSMERR_TP_NOT_TRUSTED；在正常用户信任环境重跑后通过。未修改隐私授权来使验证通过。

## 0.13.1 单击复制、双击粘贴（2026-09-10）

- 主窗口历史与短语、横向卡片及竖向列表统一鼠标语义，系统悬停提示与面板底栏/设置/指南一致。鼠标单击复制保持浮层，双击通过原有权限与目标应用流程粘贴；数字/回车仍按原偏好执行。
- 独立原生测试窗口复用实际 `clipboardRecordActions`，向该窗口事件队列投递带递增 eventNumber 的鼠标按下/抬起：单击仅复制一次、双击仅粘贴一次、独立按钮执行且不触发记录复制均通过。初检发现父级手势与按钮联动，已将按钮从记录手势区域分离；测试事件未写系统剪贴板、未发全局输入。原始检查脚本和日志在 `.build/clipboard-click-probe/`、`.build/clipboard-click-pointer.log`。
- 完整原生 GUI 回归通过：7 个主页面、浅深色/窄布局、横竖剪贴板、快捷短语、144 个命令、47 个 Finder 动作、授权窗口层级和拒绝粘贴队列保护。人工查看主窗口与横向卡片导出，提示文字未截断。
- 已安装 `/Applications/iTools.app` 0.13.1 / build 22，旧 0.13.0 备份位于 `.build/install-backups/`。严格签名、四份清单版本、五个 Intel 可执行文件的 macOS 12.0 目标及构建/安装哈希一致性、ZIP 完整性校验均通过。沿用上一版的本地签名身份，没有重置隐私权限或覆盖用户偏好。
- 日志：`.build/clipboard-click-build.log`、`clipboard-click-smoke.log`、`clipboard-click-install.log`、`clipboard-click-binaries.log`、`clipboard-click-package.log`。本轮未实际向其他应用粘贴内容，实际插入仍取决于用户授权及目标输入框。

## 0.13.2 深色分块、窗口布局图标与菜单栏管理（2026-09-10）

- 提亮共用深色卡片、按钮底色、辅助文字与边框，使用轻微高光保持毛玻璃层次；浅色配色及「减少透明度」适配保留。顶部指标面板也使用新的卡片色值。
- 窗口布局的 11 种排列与还原操作均增加图形标识。位置示意复用实际布局几何，左 / 右半屏、四角、三分屏、最大化、居中与还原均已目视检查；操作仍调用原来的窗口服务。
- 「菜单栏显示」完整区块从设置移到系统状态页面首位，沿用同一 MenuBarPreferences 对象及原有持久化；七个指标开关、实时预览和监控提示保持完整，不重置用户配置。
- 构建及完整原生 GUI 回归通过，覆盖 7 个主页面和 8 个补充外观 / 窄窗口预览、144 个快捷命令、47 个 Finder 动作、剪贴板面板与授权窗口检查。重点查看深色窗口布局、深色系统状态、顶部面板，以及最低窗口宽度下的系统状态和窗口布局，未发现标签截断或控件重叠。文档图片已同步。
- 已安装并重新打开 `/Applications/iTools.app` 0.13.2 / build 23。四份清单版本一致，五个可执行文件均为 x86_64、minos 12.0，构建与安装 SHA256 逐一相同，严格签名验证通过。保留此前的固定本地签名身份。旧版备份：`.build/install-backups/iTools-0.13.1-59c239bf-d3c8-40e4-9d30-0a97f0840d28.zip`。
- 安装包 `dist/iTools-0.13.2-intel.zip` 完整性通过，SHA256 为 `f701167d51b36f8c3408b178528970adcb21d5f68ab77f86c13438206c646c74`。首次打包的自动审核超时，重试成功；安装和签名检查均已完成。
- 日志：`.build/interface-refinement-build.log`、`interface-refinement-smoke.log`、`interface-refinement-install.log`、`interface-refinement-binaries.log`、`interface-refinement-package.log`。本轮调整表现层与设置入口，没有修改业务模型，未重复运行核心单元测试，也未向其他应用执行窗口调整或申请隐私权限。实机为 Intel / macOS 13.7.8；macOS 12 为编译部署目标。

## 0.13.3 多显示器指标浮框稳定性（2026-09-11）

- 去掉 NSPopover 对动态 NSStatusBarButton 的持续附着和打开时的 NSApp.activate，改为非激活 NSPanel。点击时根据全局鼠标位置确定屏幕，保存位置与尺寸；菜单栏按钮位于另一屏的副本坐标不参与定位。指标刷新只更新内容，各菜单栏指标使用固定宽度。
- 12 项相关单元测试通过（6 项定位、6 项指标 / 设置）：副屏在左 / 右 / 上 / 下、主屏按钮副本与真实点击屏不同、边缘和小尺寸可用区、快捷键定位、空屏幕列表、设置持久化与指标格式。初次测试因沙盒外默认模块缓存不可写而中止；指定项目内模块缓存后通过。
- 本机实际连接两块显示器：主屏逻辑尺寸 1680×1050，扩展屏逻辑尺寸 1920×1080，扩展屏原点为 (-1920, -30)。在两屏分别显示真实原生面板，每屏执行 36 次间隔 0.1 秒的检查，同时持续改变 CPU / 网络内容并保留正常系统采样；面板位置、屏幕 ID、key 状态、主窗口 frame、前台应用 ID 均保持稳定。只展示 / 检查本应用窗口，没有模拟对其他应用的输入。
- 完整原生 GUI 回归通过：菜单栏创建 / 删除及宽度稳定性、浮框开关与浅深色、144 个快捷命令、47 个 Finder 动作、剪贴板面板、权限提示层级、7 个主页面和浅深色 / 窄布局。已查看扩展屏面板导出，箭头、圆角、毛玻璃及快捷入口布局正常。
- 已安装并打开 `/Applications/iTools.app` 0.13.3 / build 24。4 份 bundle 清单一致，5 个二进制均为 x86_64 / minos 12.0，构建与安装 SHA256 相同，严格递归签名校验通过并沿用同一本地签名身份。旧版备份 `.build/install-backups/iTools-0.13.2-b880f2d1-059b-431e-8eea-4fbef220047b.zip`。
- 分发包 `dist/iTools-0.13.3-intel.zip` 完整性通过，SHA256：`3f87ca92f0bd9b848dab58b3091527d0b36def827f839f8d4a013355670ca8ce`。日志 `.build/multiscreen-tests.log`、`multiscreen-build.log`、`multiscreen-smoke.log`、`multiscreen-install.log`、`multiscreen-binaries.log`、`multiscreen-package.log`。
- 实际原生回归覆盖当前左右双屏环境；上下排列与小屏场景由几何单元测试覆盖。没有更改用户的显示器排列、桌面 / Space 或隐私权限；macOS 12 及其他全屏应用组合仍需对应环境验收。

## 0.13.4 快捷剪贴板毛玻璃、分类颜色与自动搜索（2026-09-11）

- 横向与竖向面板统一原生 behind-window 毛玻璃背景；分类按钮使用粉、绿、金、蓝、紫背景，历史卡片标题区使用明亮类型色，选中边框跟随类型色。浅深色分别适配文字和正文底色，图片预览保持原图颜色。两种排列均使用透明轨道和 5 pt 淡色滑块。
- 打开面板前设置搜索状态，原生 NSTextField 在真实 key window 中取得 field editor 焦点，直接键入即可过滤。↓ / Esc 返回记录选择，数字键仍可按原偏好使用内容；输入搜索数字和中文组词不会误触发选择或粘贴。单击复制、双击粘贴保持原有流程。
- 初次验证发现 SwiftUI 焦点状态与实际第一响应者不一致；改用原生输入框后定位到旧的 makeFirstResponder(nil) 清除了刚获得的焦点。移除这处冲突，并检查实际 field editor 身份后通过。保留失败日志 `.build/clipboard-glass-smoke.log`、`clipboard-glass-smoke-final.log`、`clipboard-glass-smoke-verified.log`，没有降低焦点断言。
- Debug 和最终 Release 原生 GUI 回归均通过。新增异步检查覆盖竖向、横向、快捷短语三种模式：窗口 visible/key/focused 均为 true，实际第一响应者为 NSTextView；向该编辑器输入 42 后正确过滤一条结果且未触发选择，中文 marked text 期间回车和方向键交给输入法。测试使用合成记录与选择回调，没有向其他应用粘贴或修改用户历史。
- 原有回归继续通过：144 个快捷命令、47 项 Finder 动作、图片预览 OCR、剪贴板导航和私有粘贴板类型、权限提示层级、7 个主页面及浅深色 / 窄窗口。已查看浅色、深色、窄屏横向面板和深色竖向面板；文档预览同步最终 Release 导出。原生毛玻璃配置已验证；单窗口导出用于布局与对比度检查，不代表桌面实时模糊的像素验收。
- 已安装并打开 `/Applications/iTools.app` **0.13.4 / build 25**。4 份 bundle 清单一致，5 个可执行文件均为 x86_64 / minos 12.0，构建与安装 SHA256 相同，严格递归签名通过，沿用原固定签名身份。旧版备份：`.build/install-backups/iTools-0.13.3-f6cded49-cadc-45d2-8415-b80c9d936e4b.zip`。
- 分发包 `dist/iTools-0.13.4-intel.zip` 完整性通过，SHA256：`e107eeff7fe3c5c6aabf8516108ea083f8499067493fb072f964b57054b32c6f`。最终日志：`.build/clipboard-glass-release-build.log`、`clipboard-glass-release-smoke.log`、`clipboard-glass-install.log`、`clipboard-glass-binaries.log`、`clipboard-glass-package.log`；图片位于 `.build/smoke-clipboard-glass-release`。
- 实机系统 Intel / macOS 13.7.8；macOS 12 为编译部署目标。本轮未修改核心业务模型，未重复核心单元测试，也未改变隐私权限、系统外观或滚动条偏好。

## 0.13.5 剪贴板恢复数字操作优先（2026-09-11）

- 打开历史或短语面板时恢复记录选择状态，移除自动请求搜索焦点的任务；搜索改由点击输入框或 ⌘F 进入。数字 / 回车的复制或粘贴行为继续遵循用户原有偏好，单击复制、双击粘贴以及 0.13.4 毛玻璃和彩色卡片保留。设置、指南及搜索占位提示同步更新。
- 更新已有异步原生焦点检查：横向、竖向、短语面板打开时无编辑器抢占，裸数字直接路由对应记录的复制；⌘F 使实际 NSTextView field editor 获得焦点，输入 42 正确过滤且不执行内容；输入法组词受保护，↓ / Esc 后数字选择恢复。测试使用合成记录和复制回调，不写用户剪贴板或向其他应用粘贴。
- Debug 完整原生 GUI 回归通过。首轮 Release 的本次剪贴板流程通过，后续快捷键工作台出现一次录入焦点断言失败；另两次完整流程分别在浮层失焦关闭、搜索结果断言处中止。相关日志完整保留，不能据此宣称完整 Release 回归全部通过。未降低原检查标准；增加仅运行剪贴板流程的诊断入口，在启动事务结束后执行，以便独立复核真实焦点和按键行为。
- 上述日志：`.build/clipboard-record-focus-debug-smoke.log`、`clipboard-record-focus-release-smoke.log`、`clipboard-record-focus-release-smoke-verified.log`、`clipboard-record-focus-release-smoke-final.log`。一次测试启动遭遇自动审批超时，重试后启动成功。
- 最终 Release 构建的独立原生验证通过：三种面板的初始焦点均为 FloatingToolPanel，进入搜索后实际 field editor 保持当前响应者、查询为 42、结果一条且额外执行次数为零；数字复制、输入法保护及退出搜索恢复数字选择全部通过。日志 `.build/clipboard-record-focus-isolated.log`，构建 `.build/clipboard-record-focus-final-build.log`。布局和提示预览来自本轮通过的 Debug 完整回归，已同步文档。
- 已安装并打开 `/Applications/iTools.app` **0.13.5 / build 26**。4 份清单与 5 个 Intel 二进制的 macOS 12 部署目标一致，构建与安装哈希相同；严格签名及固定本地签名身份校验通过。备份：`.build/install-backups/iTools-0.13.4-ee1c4412-e07b-4199-9dcf-2e6e9e891143.zip`。
- `dist/iTools-0.13.5-intel.zip` 完整性通过，SHA256：`455b06deb1e88d4f3e0662547832761d35d9a7ee4a86e148902281de3fa7f274`。日志 `.build/clipboard-record-focus-install.log`、`clipboard-record-focus-binaries.log`、`clipboard-record-focus-package.log`。实机 Intel / macOS 13.7.8；未改动隐私权限、用户偏好或实际剪贴板内容。

## 0.13.6 快捷剪贴板滚轮与悬停分类（2026-09-11）

- 横向历史 / 短语列表将记录区域内的普通竖向滚轮输入映射为左右移动，保持系统方向和滚动增量；局部监听仅处理所属可见窗口和滚动区域。原生横向手势、Shift 滚轮、其他页面和窗口保持原行为。
- 搜索右侧五种类型按钮在 onHover 进入时立即筛选，点击保留；按钮使用固定尺寸。分类切换共用状态方法，保留查询和自定义分组，选中首条匹配记录，并滚回分类开头；悬停已选类型不会重复重置。
- 首次检查发现直接转发重建的横向 NSEvent 后真实 NSScrollView 未移动，已改为依据原始滚动增量移动 NSClipView，使用原生边界约束、滑块刷新与显示。保留失败日志 `.build/clipboard-pointer-debug-smoke.log`；修正后的 Debug 专项检查通过，真实横向原点从 (0, 0) 移至 (30, 0)，反向 / 左边缘、精确像素距离及不改写横向事件均通过。
- 同一专项检查覆盖竖向、横向、短语面板打开后的数字复制、⌘F 实际编辑焦点、搜索数字和输入法保护、↓ / Esc 返回数字选择。日志 `.build/clipboard-pointer-debug-smoke-final.log`。这些是本应用合成记录和原生窗口检查，未操控其他应用或系统剪贴板；悬停入口通过 SwiftUI 标准 onHover 连接，没有将状态方法调用宣称为真实鼠标移动验收。
- 最终 Release 构建及同一剪贴板专项检查通过，日志 `.build/clipboard-pointer-release-build.log`、`clipboard-pointer-release-smoke.log`。本轮未更改核心业务模型，未重复完整界面回归或核心单元测试。
- 已安装并打开 `/Applications/iTools.app` **0.13.6 / build 27**。4 份清单、5 个 x86_64 可执行文件的 macOS 12 部署目标及构建 / 安装哈希一致；严格签名、原固定签名身份、ZIP 完整性校验通过。旧版备份 `.build/install-backups/iTools-0.13.5-168cd7c2-eb15-4de0-abaa-6e031abaeaf6.zip`。
- 分发包 `dist/iTools-0.13.6-intel.zip`，SHA256：`211b406d92cc278dfd1b9ae2b87c42db804865aedd62d35f1425bd05d8160f68`。安装 / 校验日志 `.build/clipboard-pointer-install.log`、`clipboard-pointer-binaries.log`、`clipboard-pointer-package.log`。实机 Intel / macOS 13.7.8；macOS 12 为编译部署目标。


## 0.13.7 深色卡片去描边与指南入口（2026-09-11）

- 主窗口深色页面通过共享 `InstrumentSurface` 移除分区与卡片的装饰描边，保留半透明底色和原有亮度。浅色页面、输入控件与功能图形保持各自样式。
- 顶部信息框的固定底栏增加键盘图标与完整「快捷键与操作指南」按钮，复用已有指南查看 / 编辑回调，并先关闭信息框；原顶部无文字的键盘按钮移除。
- Release 构建、严格签名与专项原生界面导出通过，包含 7 个页面的浅 / 深色、4 个窄窗口页面，以及信息框浅 / 深色和紧凑尺寸。已目视检查深色剪贴板、总览、设置、窗口布局，以及深色 / 紧凑信息框：卡片无亮色描边，指南按钮未截断或重叠。
- 保留原有透明标题栏、窗口按钮命中、behind-window glass 和淡色透明滚动条检查，全部通过。单窗口图像用于布局验收，不能代替桌面实时模糊效果的像素验收。
- 日志：`.build/dark-border-guide-build.log`、`dark-border-guide-preview.log`；预览位于 `.build/preview-dark-border-guide`。本轮为样式和入口调整，未重复完整功能 / 核心测试，未执行真实粘贴或修改用户权限与剪贴板历史；样例记录仅在内存中生成。
- 已安装并打开 `/Applications/iTools.app` **0.13.7 / build 28**，四份清单与五个 x86_64 二进制的 macOS 12 部署目标、构建 / 安装哈希均一致，沿用原固定本地签名身份。旧版备份：`.build/install-backups/iTools-0.13.6-94a7fabf-84b0-4681-8292-e2f4dd5564a8.zip`。
- ZIP 完整性通过：`dist/iTools-0.13.7-intel.zip`，SHA256 `71dc07540c31bac7ebf2e8a34493488f21c7891218affa87b75d343716bf12b5`。安装、二进制和打包日志：`.build/dark-border-guide-install.log`、`dark-border-guide-binaries.log`、`dark-border-guide-package.log`。实机 Intel / macOS 13.7.8，macOS 12 为编译部署目标。

## 可调整选区的区域截图工作区（2026-10-08）

- 区域截图使用所有显示器的冻结画面及灰色透明蒙层，框选后留在原界面调整边界、移动选区或标注。八个调整点、原位编辑工具栏、颜色与大小、共同撤销/重做、重新框选、完成保存复制及 Esc 取消均已接入；一个选区位于一个显示器内。
- .build/region-workspace-final-check.log：最终通用发行版的 25 项截图专项检查全部通过。新检查使用三个合成显示器、生产窗口/画布的原生事件、NSTextView 和独立命名剪贴板，覆盖多屏与窗口选择、边界限制、调整撤销、标注坐标、中文输入法组词提交以及最终输出不含蒙层/工具栏。不会读取桌面或修改系统剪贴板。
- .build/region-workspace-core-tests.log：126 项核心测试通过。.build/region-workspace-final-build.log：Intel + Apple Silicon 构建及深度严格签名通过，macOS 12 为部署目标。
- 已检查工作区蒙层及浅深色自身控件渲染并保存预览。CUA 启动隔离鼠标预览超时，真实桌面截图流程未完成人工验证；没有残留预览进程。当前编辑实例保留，最终应用位于 dist/iTools.app，退出重开后生效。此记录不代表其他模块完整回归通过。

## 主显示器菜单栏与标注交互（2026-10-08）

- 当时尝试依据 `NSScreen.screens.first` 处理本应用原生状态项副本的透明度和鼠标穿透，监听显示器、窗口、桌面变化。未修改系统显示器或 Spaces 设置。此方式仍会为副屏副本保留布局宽度，不能满足副屏完全不占位的要求。
- `.build/menu-bar-primary-delivery-check.log`：当时检查确认主屏 ID 1 的 alpha 为 1、副屏 ID 2 为 0、`ignoresMouseEvents` 标记为 true；并没有验证实际鼠标命中。2026-10-10 用户反馈副屏仍可悬停查看信息，证明这些标记不能作为完成验收。指标独立开关、暂停状态、固定宽度及模拟显示目标恢复检查通过；未截取屏幕或改写用户指标偏好。
- 悬停对象可直接移动/缩放；文字工具为 T，双击图片内文字原位编辑，点击处定位光标，失焦提交。实际鼠标事件及原生 NSTextView 焦点、撤销、重做、删除、取消和导出检查通过。详情及自身控件预览见 `docs/CAPTURE-WORKFLOW.md`。
- `.build/annotation-hover-core-tests.log`：126 项核心测试通过。`.build/annotation-primary-delivery-check.log`：19 项截图专项检查通过。`.build/annotation-primary-delivery-build.log`：Intel + Apple Silicon 通用发行版构建及深度严格签名通过；macOS 12 为部署目标，实机为 Apple Silicon / macOS 15.8.1。
- CUA 只读观察确认当前运行的旧编辑器有尚未保存的「测试文字」标注，未强制重启或替换图片。新版本位于 `dist/iTools.app`，保存当前编辑后退出重开即可生效。本次未重复其他模块的完整界面回归，先前剪贴板浮窗焦点检查的失败记录保持有效。

## 菜单栏副屏零占位修复（2026-10-10）

- 验收目标：工具箱和全部指标仍采用两行原生样式，只在 macOS 主显示器显示；扩展屏没有空白槽位、悬停信息或点击入口。使用公开状态项工厂保留 KVO 和位置保存，限定原始合成器项目的显示器并原生卸载副本；覆盖 metrics 更新及异步副本重建。恢复隐藏状态时处理原生 `FLT_MAX` 位置，停止观察不写入隐藏偏好。快捷面板和右键菜单从本应用实际合成器窗口取得锚点。
- `.build/menu-bar-primary-only-final-build.log`：Intel + Apple Silicon 通用发行版构建及严格深度签名通过。最低部署目标 macOS 12；实际运行验证仅为 Apple Silicon / macOS 15.8.1 / Xcode 16.4。
- `.build/menu-bar-primary-only-final-check.log`：发行版菜单栏专项通过。实际两屏为主屏 ID 1、1728×1117 点，副屏 ID 2、(-1920, 0)、1920×1080 点，原生菜单栏高度分别 37 / 24 点。WindowServer 只保留一个主屏可见原始窗口；副屏邻近原生项目与 iTools 完全移除时的位置相同。检查实际窗口位置、宽度、原生高度、切换限定目标、无显示目标和恢复，保留独立指标开关、暂停读数及固定宽度。随后 30 次正常系统采样期间检查仍只有主屏项目和正确按钮锚点。不再把 alpha / ignoresMouseEvents 标记本身当作副屏验收。
- `.build/menu-bar-primary-only-panel-check.log` 与 `.build/menu-bar-primary-only-panel-recheck.log`：主副屏快捷面板分别 36 次实时内容刷新检查通过，位置、焦点和主窗口不移动。该命令随后串联的全量检查两次在长截屏控制器四秒等待中失败（`scrolling controller did not advance in time`），因此不能声称全量 GUI 回归全部通过。原因及实际截图流程影响尚未确认，未将该结果标记为已修复或既有独立问题。
- `.build/menu-bar-primary-only-capture-check.log`：同一发行版单独运行截图专项，25 项全部通过，包括手动长图追加、自动转手动恢复、进行中结束后取最后帧，以及多屏选区、原位编辑、标注移动缩放、文字编辑、撤销和独立剪贴板输出。
- 没有修改系统显示器/Spaces 设置、人工插拔显示器或拍摄用户桌面。验收使用本应用窗口元数据、真实原生布局及自身控件；真实用户鼠标点击/悬停尚未另行手工验证。内部 AppKit 入口有运行时检查，其他 macOS 版本未实机验证。
- 重启前确认当前截图编辑区没有待保存内容，正常退出旧实例。最终尝试打开新版时 CUA 返回 Mac 已锁屏，等待用户手动解锁后完成正常运行的重新打开和观察。


## 0.13.8：Finder 右键可见但不执行（2026-10-11）

- 验收目标：启动 iTools 后，从 Finder 右键菜单直接执行所选文件或目录的操作；连续点击正确复用后台组件，保留既有确认、重名保护和功能开关；启动失败时给出可见错误。
- 实机复现：开发目录中的 0.13.7 已启用扩展。点击测试目录中的「新建 TXT」没有生成文件；`IToolsFinder` 日志显示「找不到 iTools 主程序」，随后 FinderSync 捕获提示窗口异常。真实沙盒发送器确认主程序和 worker 的旧 filesystem/Bundle 预检均返回 false，Launch Services 却能成功打开同一组件。这是错误的存在性预检，不能据此认定组件未安装。
- 修复：从系统已加载的扩展位置推导所属应用及组件，交给 Launch Services 验证启动。备用路径仅来自系统对准确 bundle ID 的查询；文件操作只在明确的缺失应用/可执行文件错误时尝试备用路径，超时或结果未知不重放。扩展不再创建 modal alert，严格解析的 `itools://finder-error` 只显示信息，由明确指定的所属主程序接收。
- 额外发现并处理：系统将 `itools` scheme 关联到本仓库旧 `RegionCapturePreview.app`。已移除这条预览注册；生产错误通道显式指定应用路径，避免依赖此默认关联。未改动其他软件的默认打开方式、扩展或授权。
- Finder 核心回归 **24 项通过**，覆盖沙盒不能预检时的路径发现、路径顺序/去重、错误链接解析、请求身份、特殊字符、菜单布局及 Apple Event 校验。日志 `.build/finder-click-core-check.log`。
- 最终通用包通过真实沙盒冷/热启动及 **29 项直接操作回归**：原生 TXT 新建与 Finder reveal、重名保护、实际测试文件的多格式新建、隐藏/显示、剪切粘贴、散列/扫描、ZIP/7z、写权限、排队与重复请求等。测试目录独立；完整回归中的 clipboard/app/Terminal/recycle 使用既有隔离钩子，不操作用户剪贴板、终端或废纸篓。日志 `.build/finder-click-sandbox-final-check.log`。新发送器调用生产的路径发现逻辑，并记录旧预检结果，覆盖此前测试绕过的故障位置。
- 真实 UI 验证：通过 Finder 鼠标右键新建 TXT 和 Markdown；最终更新后再次右键新建 TXT 得到「未命名 2.txt」。界面与文件系统都确认原 TXT、Markdown 保留，新 TXT 为空。记录 `.build/finder-click-actual-result.json`。从真实沙盒发送 display-only 错误链接，冷启动正确主程序并在界面出现测试提示，已关闭；日志 `.build/finder-click-error-cold-check.log`。
- 主程序、Finder 扩展、操作组件及登录组件统一为 **0.13.8 / build 29**；Intel + Apple Silicon 通用构建、递归严格签名、`git diff --check` 通过。构建日志 `.build/finder-click-final-build.log`。已刷新本应用的 Finder 注册并恢复启用，保留新版主程序运行。
- 验证范围：本机 macOS 15.8.1 / Apple Silicon。未自动向 AirDrop 接收者发送文件、操作用户文件、执行彻底删除，或新增系统权限；这些独立功能不因启动链路回归而视为本轮逐项实机验收。


## 0.13.9：刘海屏拖动后指标隐藏（2026-10-12）

- 验收目标：主屏指标完整避开刘海；错误拖动松手后恢复，旧遮挡位置不能导致重启后继续隐藏；保留正常位置与指标开关，扩展屏仍无占位或点击入口。
- 真实故障证据：保存的 `NSStatusItem Preferred Position iTools.metrics` 为 835；本机主屏为 1728×1117，刘海右侧辅助区域 x=956、宽 772。运行中 iTools 原窗口 x=677、宽 272，与刘海相交且不在 on-screen 列表。首次通过现有「恢复可见位置」入口恢复，实际窗口 x=1265、宽 272，进入 on-screen 列表。
- 修复：启动按真实主屏的 `auxiliaryTopRightArea` 修正越界、负数及非有限的本应用保存位置；运行时检查实际 WindowServer 按钮坐标，鼠标按下不干预，持续遮挡至少 0.8 秒后通过 AppKit 隐藏/重新安装更新原状态项，同时恢复保存位置及兼容层缓存。有效的可见位置继续保存；不新增权限或改变主显示器设置。原有两行读数、指标开关、手动恢复入口和主屏独占保留。
- 位置规则 **3 项测试通过**：用户故障值 835、有效值、无效数值、完整避开刘海、原生窗口与辅助区域高度差异、无刘海屏及负坐标屏。日志 `.build/notch-placement-core-check.log`。
- 最终通用包原生回归通过：首启遮挡偏好修正；测试进程的真实状态窗口被放到刘海相交位置后自动恢复；有效偏好 60 保留；隐藏/重新安装仍正常；扩展屏 WindowServer 项与原生布局占位检查、宽度变化、显示器切换、缺失屏幕恢复、7 项指标独立开关与固定宽度，以及 **30 次正常刷新**全部通过。日志 `.build/notch-placement-native-final-check.log`；实际按钮从 x=790、宽 332 恢复到 x=1197、宽 332，记录 `.build/notch-placement-native-final/menu-bar-notch-check.txt`。测试只操作自身窗口、偏好与原生布局，没有向其他应用合成鼠标或键盘事件；原生 registry 偏好单独修改不会移动 WindowServer 槽位，回归用真实窗口位置复现碰撞，不能把偏好写入当作已复现隐藏。
- 正常启动复核：确认应用退出后，重新写入用户原故障值 835，再从实际 `dist/iTools.app` 启动最终版。保存值自动变为 0；WindowServer 仅有 **1 个可见** iTools 状态窗口，位置 `(1265, 0, 272, 37)`，完整位于刘海右侧，alpha=1，扩展屏无可见副本。记录 `.build/notch-placement-restart-seed.log`、`.build/notch-placement-restart-result.json`。新版保持运行。
- **0.13.9 / build 30** 的 Intel + Apple Silicon 通用构建和递归严格签名通过，Finder 扩展登记为已启用的 0.13.9。日志 `.build/notch-placement-final-build.log`。`git diff --check` 通过。实机范围为当前 macOS 15.8.1、Apple Silicon、刘海主屏加扩展屏；未以静态几何测试宣称其他 macOS 或机型已逐一实测。

## 0.13.10：紧凑菜单栏与 M2 温度 / 风扇（2026-10-12）

- 验收目标：保留原来的两行样式，缩小菜单栏占用、各列间距一致、网速始终左对齐；当前 M2 Pro 的温度与风扇显示真实采样，合法的 0 RPM 不视为缺失；保留主屏独占、刘海恢复及用户指标偏好。
- 根因：`it_sensor_sample` 的整个 SMC 路径仅编译进 x86_64，arm64 返回四个 NaN；实际 M2 Pro 上 AppleSMC 只读连接成功，CPU 核心键及两只风扇均可读。移除架构门禁，沿用只读命令 9 / 5；增加 M2 CPU 核心键，取已成功读取核心的最高温度并显示来源。通用解码验证格式、长度、有限值和 RPM 范围，真实 0 RPM 保留。不写 SMC、不控制风扇、不增加权限或特权组件。
- 解码与菜单栏偏好 **9 项单元测试通过**，覆盖 Intel 固定点、Apple Silicon 浮点、零转速、损坏 / 未知 / 非有限输入及既有指标开关与格式。日志 `.build/compact-sensors-core-check.log`。真实只读采样记录 `.build/compact-sensors-live-reading.log`：CPU 62.11°C、核心最高标记为 1，两只风扇各 0 RPM；采样时温度随负载变化，未为测试主动压测或调节风扇。
- 绘制使用普通列 28 点、网速列 58 点、统一 4 点间距及 8 点状态项内边距；设置预览复用相同图像和尺寸。原生像素检查覆盖长短上传 / 下载值，要求两行的首个墨迹 x 相差不超过 1 像素，且居中对照必须产生不同起点，避免无效像素测试。导出 `.build/compact-sensors-native-debug/menu-bar-compact.png`、`network-left-aligned.png` 及真实七项读数 `menu-bar.png` 已目视检查。
- Debug 原生专项通过：各指标独立开关、暂停读数、数字 / 单位变化时固定宽度，副屏 WindowServer 项与布局零占位，主屏切换与缺失恢复、刘海相交的真实窗口恢复，以及 30 次正常系统采样检查。日志 `.build/compact-sensors-native-debug-check.log`。硬件为 Apple M2 Pro / macOS 15.8.1 / 刘海主屏加左侧扩展屏；其他芯片的 CPU 温度映射及其他 macOS 版本未因此视为已实测。
- 最终 **0.13.10 / build 31** 的 Intel + Apple Silicon 通用构建与递归严格签名通过，Finder 扩展保留启用并登记为 0.13.10。最终发行版重复菜单栏专项全部通过，实时读数为 CPU 温度 52°、两只风扇各 0 RPM。日志 `.build/compact-sensors-final-build.log`、`.build/compact-sensors-native-final-check.log`，读数 `.build/compact-sensors-native-final/menu-bar-live.txt`。`git diff --check` 通过。
- 正常重新打开时，电脑已锁屏，CUA 无法完成启动后的实际界面复核。已请求用户手动解锁；本轮暂不将正常运行界面与当前五项指标的实际 230 点宽度标记为实机通过。上述传感器实测与最终原生专项已完成，解锁后继续核对正常运行状态。
- 后续解锁后的界面复核（2026-10-12）：实际 0.13.10 系统状态页显示 CPU 温度 48.9°C、第一风扇 0 RPM / 第二风扇 0 RPM。用户当前菜单栏选择为 CPU / 内存 / GPU / 磁盘 / 网速，温度和风扇开关关闭；保留当前用户选择，未为检查改动开关。

## 0.13.11：默认位置改为靠左（2026-10-12）

- 验收目标：首次显示、旧版最右侧默认位置和手动恢复入口使用状态图标区最左侧的可见位置；完整避开刘海，保留有效手动拖动位置、主屏独占及当前指标配置。
- 实际原生测试确认 preferred position 影响插入顺序，并非精确 x。直接使用很大的值会把本应用测试项放到刘海后面；隐藏 / 重新安装后的窗口坐标异步更新，不能马上把旧窗口坐标视为新位置已完成。沿用已有安装入口，分次等待布局完成，仅读取本项的 WindowServer 窗口完整范围，必要时在有限候选中选择最靠左可见的位置。旧值 0 初始化靠左，有效的非零拖动位置继续保留。
- Debug 专项通过：七指标默认按钮由右侧 x=1251 移到 x=972；真实刘海碰撞、隐藏 / 重新安装、有效偏好 60 保留、副屏布局零占位、指标固定宽度及 30 次正常刷新通过。记录 `.build/menu-bar-left-native-debug/menu-bar-notch-check.txt`，日志 `.build/menu-bar-left-native-debug-check.log`。没有向其他应用合成输入、改动主屏或 Spaces 设置。
- 补充完整窗口边缘检查时，正常刷新回归暴露原生异步移动的边界；随后将候选等待时间调整为至少 0.3 秒，并将运行时恢复判断也从按钮改为完整 WindowServer 窗口。修正后 Debug 专项与 30 次正常刷新全部通过；候选日志记录真实窗口坐标，不以偏好写入成功替代实际位置验收。
- 实际主程序最初点击恢复后仍为 x=1307，并出现一个不可见旧窗口记录。将恢复操作改为复用当前状态项；初始化意图在 `prepareAutosave` 中读取并传入监控器，不再在 AppKit 加载槽位后重新判断。最终 **0.13.11 / build 32** 的 Intel + Apple Silicon 通用构建、递归严格签名及全部菜单栏专项通过。日志 `.build/menu-bar-left-final-build.log`、`.build/menu-bar-left-native-final-check.log`。
- 正常运行实测：当前五项指标的原生可见窗口为 `(1028, 0, 230, 37)`，完整位于刘海右側 x≥956 的可见区域；对比原最右側 x=1307 明显靠左。正常启动与点击「恢复可见位置」均保持这一位置、同一进程及一个主屏可见入口，记录 `.build/menu-bar-left-startup-result.json`、`.build/menu-bar-left-restore-result.json`。WindowServer 保留的不可见缓存窗口不计为可见入口；副屏是否占位仍由真实原生布局见证检查验收。实际页面显示新版及真实温度 / 风扇读数，未改动指标开关。
- 计划再次正常退出 / 打开时，CUA 检测到用户正在操作应用；重新读取状态确认用户已关闭 GPU 指标，因此停止界面控制并保留最新选择及应用运行。本轮第二次正常重启未完成，不将其标记为已实测；上述正常首次启动、真实恢复操作及原生启动 / 重新安装专项已完成。

## 0.13.12：菜单栏数值与名称字体层级（2026-10-12）

- 上方数值由 9 点中等字重改为 11 点半粗等宽数字，下方名称缩为 7.5 点中等字重。网速上下两行均为数值，统一为 10 点并保持左对齐；暂停时的 NET 名称仍用较小字号。沿用普通列 28 点、网速列 58 点、4 点间距与 22 点图像高度，设置预览继续复用同一绘制函数。
- 生产绘制函数的独立示意渲染 `.build/menu-typography-preview.png` 和实际七指标导出 `.build/menu-typography-native-final/menu-bar.png` 已目视检查，数值与名称层次清楚、两行不重叠。长短网速像素左对齐、各项开关 / 暂停读数、数值与单位变化的固定宽度、主副屏原生布局与零占位以及 30 次正常刷新检查均在修正后的 Debug 版本通过。日志 `.build/menu-typography-diagnostic-check.log`。
- 原生回归曾记录坐标 `(964, 0, 294, 37)` 位于安全区域，状态项 installed=1、窗口 visible=true，但 WindowServer on-screen 列表为空。位置校准和自动恢复补充读取本项的真实 on-screen 标志；任意鼠标按下不再一律取消校准，仅 ⌘ 按下且指针位于本项范围的拖动接管。系统报告菜单栏隐藏时暂停校准。自检切换显示器及临时 autosave 名称后恢复靠左可见位置并等待完成，不以坐标正确或偏好写入作为显示成功。没有为验证修改系统菜单栏隐藏或全屏设置，相关主动隐藏行为未另行人工切换实测。
- 最终 **0.13.12 / build 33** 的 Intel + Apple Silicon 通用构建及递归严格签名通过；发行版字体 / 网速像素、固定宽度、主副屏布局和 30 次实时可见性专项全部通过。日志 `.build/menu-typography-final-build.log`、`.build/menu-typography-native-final-check.log`。未重复与本次字体改动无关的核心单元测试。
- 正常打开新版并核对实际页面，用户当前 CPU / 内存 / 磁盘 / 网速开启，GPU / 温度 / 风扇关闭，选择保持原样。主屏仅一个可见状态窗口，坐标 `(1060, 0, 198, 37)`，完整避开刘海，四项指标仍为原有 198 点宽度；记录 `.build/menu-typography-running-result.json`。应用保持运行，`git diff --check` 通过。


## 0.13.13：主图标及指标独立 ⌘ 拖动（2026-10-12）

- 验收目标：主图标及七类指标各自成为真实 NSStatusItem，由 macOS 提供 ⌘ 拖动及位置保存；开关、刷新、重启保持用户排列，主屏限定和刘海恢复继续有效。主图标沿用 iTools.metrics，指标使用追加枚举值的独立 autosave 名称。没有新增永久排序模型。
- 保留普通内容列 28 点、网速 58 点及 22 点高度、11 / 7.5 点字体和网速左对齐。独立原生窗口各有两侧 8 点系统留白，不额外增加内边距；当前四指标加主图标的原生窗口宽度合计为 238 点。示意渲染使用同样的原生留白，五指标示例 282 点，已目视检查。
- 专项复现 AppKit 移除项目后删除位置键：`.build/status-autosave-probe.log` 记录 120 → nil。移除前保留同一原生键，重新创建后安装到保存的槽位；实际移位后关闭 / 开启内存指标的顺序恢复检查通过。
- 同时恢复多项时曾出现过期布局将窗口移到副屏坐标。改为统一卸载、设置原生位置后统一安装，并等待实际 WindowServer 可见性；恢复请求被正在进行的整组放置推迟时不消耗单项恢复机会。批量版本原生回归通过，日志 `.build/menu-independent-native-atomic-check.log`。
- 最终 **0.13.13 / build 34** 的 Intel + Apple Silicon 通用构建及递归严格签名通过：`.build/menu-independent-final-build.log`。发行包专项 `.build/menu-independent-native-final-check.log` 通过八个独立项目与唯一名称、主图标 / 网速实际换位、内存指标重新开启保留顺序、采样时对象与宽度不变、网速像素左对齐、暂停读数、刘海碰撞恢复及有效原生位置保留。整体与单项原生布局见证均验证副屏零占位，随后 30 次实际可见性 / 按钮锚点检查通过。
- 原生换位测试使用本测试进程的已检查安装入口与实际窗口坐标，未把写入偏好当作已经移动。没有自动合成真实 ⌘ 鼠标拖动手势；拖动本身由保留的公开 NSStatusItem 工厂及原生按钮提供。
- 正常启动和一次正常退出 / 重开实测通过：进程由 91106 变为 91186，五个主屏窗口的位置、原生保存值和 CPU / 内存 / 磁盘 / 网速选择完全相同。总窗口宽度 238 点，全部避开刘海，记录 `.build/menu-independent-startup-result.json`、`.build/menu-independent-restart-result.json`。真实界面确认版本与独立拖动说明；GPU / 温度 / 风扇保持关闭，未改变用户开关。
- 本轮仅验证菜单栏相关路径，没有重复无关功能的整套测试或宣称其他平台已实测。没有修改系统主屏、Spaces、菜单栏自动隐藏设置或其他应用偏好。


## 0.13.14：连续指标区、内部排序与条件主图标（2026-10-13）

- 用户修正需求：有统计指标时隐藏主图标，全部关闭时显示主图标；指标保持相邻，只在内部调序。后续文字澄清按紧凑可变宽度实现，邻近应用图标可以随宽度平移，但排列顺序不变，没有固定空白占位。
- 七个读数合并到唯一 NSStatusItem；普通内容宽 28 点、网速 58 点、间距 4 点，保留 11 / 7.5 点字号及网速 10 点左对齐。内部顺序唯一保存到 menuBar.metricOrder，包含关闭项目；开关不重写顺序，预览复用同一来源。删除不再使用的逐项原生放置协调器。
- 菜单栏核心 **9 项测试通过**，新增调序后反复开关 / 全关 / 重启、未知与重复顺序项及补全、关闭指标保留位置、内部顺序不改原生槽位和监控设置。日志 `.build/menu-group-core-check.log`。
- 本进程局部鼠标监视器消费左右按下 / 松开和拖动，采用三点启动阈值、来源高亮与目标插入线。原生专项在自己的状态窗口上向同一处理器馈送普通与 Command 鼠标事件，验证内部调序及点击分流，调序不打开浮框；源元素命中使用原生图像矩形。未向其他应用合成全局输入。
- 临时 autosave / 目标显示器切换的测试改为显式安装测试原生槽位，仅读偏好不视为实际移动；原生邻居测试结束后隐藏并移除测试项、等待布局清理，恢复真实区域后再验收。
- 实际快速全关再全开曾出现内部顺序正确、installed=1、NSWindow visible=true，但 WindowServer on-screen 为空。开关更新合并 100 毫秒，宽度变化后复用原生插入点安装，主屏安全窗口仍被合成器隐藏时重排该原始窗口。修复后的原生专项与 30 次实际可见性检查全部通过；日志 `.build/menu-group-native-resize-check.log`、`.build/menu-group-native-final-check.log`。测试继续检查副屏原生布局零占位、缺失 / 目标屏切换、刘海恢复、固定读数宽度与网速像素。
- 最终 **0.13.14 / build 35** Intel + Apple Silicon 通用包与递归严格签名通过，日志 `.build/menu-group-final-build.log`。普通五指标示例无主图标、202 点，已目视查看 `.build/menu-group-native-final/menu-bar-compact.png`，文档截图同步。
- 修复后真实界面快速关闭六项再恢复六项均通过：全关仅一个 32 点主图标窗口，六项仅一个 234 点指标窗口，恢复前后顺序、插入点、进程及可见窗口范围一致。记录 `.build/menu-group-recovery-startup-result.json`、`menu-group-recovery-all-off-result.json`、`menu-group-recovery-restored-result.json`。随后正常退出 / 重新打开，进程 96298 → 97064，选择、内部顺序、插入点和原生窗口范围保持一致，记录 `.build/menu-group-recovery-restart-result.json`。恢复用户 CPU / 内存 / 磁盘 / 网速 / 温度 / 风扇开启、GPU 关闭。
- 两次直接用计算坐标进行 CUA 菜单栏拖动没有完成真实手势：第一次未改变顺序，第二次报告 windowNotFoundAtPosition。不能据此声称实际 OS Command 拖动已人工通过；内部鼠标处理器、调序持久化、真实开关、正常重启和原生布局已分别验证。未捕获整个桌面、改变系统主屏 / Spaces / 自动隐藏设置或保存其他应用偏好。


## 0.13.15：菜单栏多屏显示范围（2026-10-16）

- 完整交付「系统状态 → 菜单栏显示」的「所有屏幕 / 仅一个屏幕」及具体显示器选择。旧设置默认继续跟随系统主屏；目标以显示器 UUID 保存，未连接时临时回退主屏，不覆盖原目标。模式切换和屏幕变化按当前拓扑增删副屏原生项，所有项共用同一监控服务、指标开关和排序，根项保持同一对象。实现、限制和回退见 MENU_BAR_DISPLAYS.md。
- 核心 **146 项测试全部通过**，含新增 9 项显示范围测试：默认兼容、热插拔拓扑、断开重接、主屏变化与合盖、重启持久化、模式切换保留目标、不污染指标及原生位置、测试不保存真实设置、损坏值回退。日志 `.build/menu-display-tests.log`。
- 本机双屏（内置 Retina + 左侧 U2701B）原生 Debug 检查通过。直接解除已限定项的复制限制不能可靠恢复可见副本，公开工厂产生的副本也未满足两屏可见验收，因此最终复用既有的逐屏限定实现；不将尝试过的普通复制方案作为交付能力。
- 发行包原生专项最终通过：所有 / 每块单屏 / 未连接目标回退反复切换，配置通知刷新幂等，根项身份不变，15 个多屏场景记录在 `.build/menu-display-native-release/menu-bar-display-modes.txt`。全关指标时两屏各有一个 32 点工具箱窗口，恢复后各有一个 266 点指标窗口，无重复项。原有固定读数宽度、内部普通 / Command 拖动处理、相邻项顺序、字体和网速绘制，以及 30 次正常采样可见性检查通过。日志 `.build/menu-display-native-release.log`。
- 回归中确认原有拖动自检硬编码目标为第 3 项，依赖默认排序，用户的已保存顺序会导致误报。改为按拖动前的目标位置断言，并检查其他项目相对顺序、偏好与交互视图一致；没有为测试改写用户排序。显示器自检等待真实窗口到达目标屏的顶部，最多 3 秒，避免以固定 0.4 秒延时当作原生重排完成。
- 最终 **0.13.15 / build 36** Intel + Apple Silicon 通用包及递归严格签名通过，日志 `.build/menu-display-release-build.log`，产物 `dist/iTools.app`。正常退出旧版并运行新版，界面验证了两种范围及 U2701B 选择，CPU / GPU / 内存 / 网速的原有选择和顺序保留。随后检测到用户在操作界面，停止自动点击；当时保留的当前目标为 U2701B。截图保存在当前聊天的 `itools-display-settings.jpg`。
- **未现场完成物理拔插、合盖和主屏设置变更测试**；这些拓扑分支由核心测试覆盖，原生缺失目标回退使用不可用 UUID 验证，不将它等同于真实拔线验收。未更改系统主显示器、Spaces、菜单栏自动隐藏或系统权限。旧 macOS 的公开工厂回退未实测。

## 0.13.16：访达显示隐藏文件（2026-10-16）

- 新增「显示隐藏文件 / 不显示隐藏文件」两项全局操作，原「隐藏已选文件 / 取消隐藏已选文件」保留。未选文件也可使用显示开关，菜单可提升至一级，读取 Finder 原始设置显示当前勾选状态。
- 26 项 Finder 相关测试通过：全动作请求解析、标签路由、启动事件、布局及两项新增测试。偏好测试使用随机独立域，验证幂等和其他键不变；首次在执行沙盒内运行因偏好同步权限失败，改在正常本机权限下重跑通过。日志 `.build/finder-visibility-core-check.log`。
- 使用生产 `FinderVisibilityController` 和实际 Finder 验证显示、重复显示、不显示：点号文件和 hidden 属性文件实际出现 / 消失，重复显示保持同一 Finder PID；普通状态切换正常退出、重新打开 Finder 和测试目录，约 0.3 秒完成。文件名、内容及 hidden 属性保留。日志 `.build/finder-visibility-native-show.log`、`.build/finder-visibility-native-hide.log`。
- 原生 NSMenu 检查覆盖 49 项操作、一级 / 子菜单布局、显示状态、无选择时仅启用两项全局操作，以及现有文件 / 目录参数路由。使用生产扩展同一沙盒权限的探针能读取 Finder 显示设置。
- Intel + Apple Silicon 通用包及递归严格签名通过，日志 `.build/finder-visibility-release-build.log`；已启动 `dist/iTools.app`，界面版本 0.13.16 / build 37，新版 Finder 扩展已注册并启用。
- 当时的真实 Finder 右键验证因用户正在访达路径框中输入而暂停；用户随后授权继续，并要求改为原地快捷键切换，后续结果见下方 0.13.18 记录。0.13.16 的退出 / 重开方案已被替换。

## 0.13.18：原地切换隐藏文件、简化彻底删除（2026-10-16）

- 入口合并为一个「显示/不显示隐藏文件」，已有两项一级菜单配置迁移为单项；未选择文件也能使用。原有「隐藏已选文件 / 取消隐藏已选文件」仍只修改文件属性，其他文件操作继续通过原后台组件执行。
- 原生快捷键切换由已有辅助功能授权的主程序接收；请求携带 UUID 并去重，冷启动不主动显示主窗口。确认 Finder 位于前台后发送一次 ⌘⇧.，不写生产偏好、不退出 / 重开 Finder、不重放已发送的非幂等操作。PID 定向投递在实际右键场景中出现未刷新，已改用正常前台键盘事件流并增加真实前台检查。
- Finder 的实时窗口状态与保存的 AppleShowAllFiles 不能等同；早期用保存偏好校验出现误报，现已移除相关确认与菜单勾选。派发成功提示「已向访达发送隐藏文件显示切换」，不将事件发送完成等同于独立的窗口状态确认。
- Finder 核心 **27 项通过**，覆盖全局空选择路由、普通操作路径校验、菜单配置迁移、内部启动事件及公开链接校验；原生菜单检查覆盖 **48 项操作**、单一中性开关、一级 / 子菜单和普通路径保持。原文件操作保护 **18 项通过**。日志 `.build/finder-actions-018-core-final.log`、`.build/finder-actions-018-menu-final.log`、`.build/finder-actions-018-file-guards.log`。
- 彻底删除保留一个原生 macOS 确认框，列出文件和不可恢复说明，按钮为「彻底删除 / 取消」，无文本输入。使用实际确认类的隔离原生测试验证无输入框、按钮可用且删除按钮为破坏性样式、确认返回 true / 取消返回 false；测试只运行确认框，不调用真实删除。日志 `.build/finder-delete-confirmation-check.log`。原根目录 / 用户主目录保护、文件校验及失败反馈未改。
- 最终 **0.13.18 / build 39** 的 Intel + Apple Silicon 通用包和递归严格签名通过，日志 `.build/finder-actions-018-cooperative-release.log`；新增 macOS 14+ 的 `yieldActivation` / `activate(from:)` 协作交接，等待实际前台至多一秒。旧系统沿用原激活 API，未实机验证旧 macOS。
- 最终安装包真实 UI 验证通过：主程序未选文件时，仅全局显示开关可用；从主程序触发后，测试夹中的点号文件和 hidden 属性文件原地消失。实际 Finder 右键只显示一个中性「显示/不显示隐藏文件」，已有一级菜单配置保留；再次点击后两类隐藏文件重新显示。
- 正常退出主程序后，实际右键再次调用，主程序在后台冷启动，隐藏项目原地消失，当前 Finder 窗口与选中的 visible.txt 保留。最终 Finder PID **18419** 与测试前一致，主程序 PID **33855**、Accessory 模式、没有可见主窗口，保存的隐藏文件显示设置为 false。只读元数据记录 `.build/finder-actions-018-installed-result.json`；未将事件派发提示当作实际列表验收。测试期间额外打开的「最近使用」窗口已关闭，原测试文件夹窗口保留。
- 最终安装包的真实 Finder「彻底删除…」打开新后台组件，确认框中仅「彻底删除 / 取消」两个可用按钮，无输入框；实际选择「取消」，测试文件保留。更新过程中曾发现旧后台组件仍驻留，已取消其对话框并正常退出后加载新版，没有强退文件任务。该 UI 验证没有执行真实彻底删除。
- 本轮没有重启 Finder、更改系统权限或其他扩展，也没有操作用户文件；`git diff --check` 通过。源码与现有其他菜单栏工作一同保持未提交状态，未创建提交或推送。

## 0.13.19：统一轻透毛玻璃界面（2026-10-16）

- 目标：主窗口、指标展开面板、快捷键指南与自定义弹窗恢复通透的原生 macOS 材质，保持文字清晰、原生窗口按钮与现有操作可用。复用既有 FrostedBackground / InstrumentSurface，不增加外观开关或更改用户主题偏好。
- 根因与调整：主背景原有 86% 实色遮罩，侧栏 75%、卡片约 78% / 82%，多层叠加掩盖了原生材质；现减轻遮罩和卡片底色，统一轻微渐变、圆角、边缘和按钮悬停反馈。背景延伸至标题栏，权限窗口使用透明完整内容区，保留系统关闭按钮；材质视图不参与命中，文字与图片没有使用整窗透明度。
- 右键菜单设置、权限说明与快捷键指南采用同款 behind-window HUD 材质。首轮发现 sheet 材质偏实白，运行复核又发现权限窗口独立标题栏色带，均已调整后重新构建与检查。文件选择与确认沿用系统对话框；后台文件组件每次接收任务时读取主程序外观设置，预览 / 结果滚动区和进度窗口去除实色底。
- 最终 **0.13.19 / build 40** Intel + Apple Silicon 通用包及递归严格签名通过，构建日志 `.build/glass-refresh-unified-chrome-build.log`。本轮使用已有固定签名身份，Finder 扩展登记并保留启用，记录 `.build/glass-refresh-delivery-registration.log`。安装包为 `dist/iTools.app`。
- 最终安装包通过正常 Launch Services 启动隔离的界面检查，全部通过：7 个主页面的浅深色与窄窗口组合共 18 张、9 个快捷键指南场景、右键菜单设置浅深色、指标面板浅深色 / 紧凑 / 自定义预览；原生完整标题栏、三枚窗口按钮命中、透明滚动条检查通过。原菜单栏连续指标区、内部排序、开关与相邻顺序、网速左对齐和固定读数宽度检查继续通过。日志 `.build/glass-refresh-delivery-interface.log`，导出 `.build/glass-refresh-delivery-native/`。
- 自定义弹窗检查验证原生材质存在、窗口背景透明；48 项 Finder 菜单操作路由保留，布局预览使用不持久化偏好，原菜单布局不变。界面测试使用隔离样例和 State 目录，不启动用户剪贴板记录，不执行真实文件操作或系统脚本。
- 辅助功能检查读取当前「减少透明度」为 false，浅深色材质与当前系统状态一致；原有实色回退分支保留，未切换系统开关实测。原生单窗口导出用于布局和文字验收，不能据固定底色导出声称已完成实时桌面模糊的像素测量。
- 最终正常启动与实际 UI 复核通过：版本 0.13.19，剪贴板历史和「跟随系统」设置保留；权限说明显示现有辅助功能 / 模拟输入授权有效，顶部独立色带已去除，点击系统关闭按钮返回主窗口，未申请或修改权限。主窗口保留运行。本机为 Apple Silicon / macOS 15.8.1，Intel 与旧 macOS 未实机验收。未重复无关核心功能整套测试，未提交或推送代码。


## 0.13.20：更轻透背景与白色侧栏导航（2026-10-16）

- 继续降低共享背景、卡片、按钮和主窗口底部提示栏的实色覆盖；保留原生 `NSVisualEffectView` 模糊材质。主侧栏使用独立深色原生材质，图标 25 → 32 点、文字 13 → 15 点、行高 41 → 52 点、行间距 4 → 7 点；亮白文字与 16% 白色选中底色，向辅助功能暴露选中状态。系统「减少透明度」仍保留实色回退。
- 调试编译通过，Intel + Apple Silicon 通用构建与递归严格签名通过。版本 **0.13.20 / build 41**，日志 `.build/glass-sidebar-debug-build.log`、`.build/glass-sidebar-universal-build.log`。使用既有固定签名，Finder 扩展保持启用，记录 `.build/glass-sidebar-registration.log`；未重启 Finder。
- 原生界面预览通过，覆盖七个页面的浅深色、最小窗口、原生窗口按钮命中、透明滚动区、指标展开面板、快捷键指南及右键菜单设置；日志 `.build/glass-sidebar-interface.log` 与 `.build/glass-sidebar-native/smoke-result.txt`，错误日志为空。人工查看 `window-frame-0.png`、`window-frame-7.png`、`window-frame-10.png`，七个侧栏入口和底部指南入口均完整，白色选中样式清晰。窗口单独导出的位图不作为真实桌面透色强度的证据。
- 正常启动新版，实际点击「系统状态」确认页面切换和选中标记同步、监控读数持续更新。既有指标开关、内部排序、显示屏选择及剪贴板历史保留；未修改系统外观与辅助功能设置。本机 Apple Silicon / macOS 15.8.1，Intel 和旧 macOS 仅完成编译兼容验证。
