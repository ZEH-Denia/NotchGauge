# NotchGauge 开发交接

NotchGauge 稳定版、回滚入口及 QuotaView 上游版本见[版本历史](VERSION_HISTORY.md#当前最新版本)。本页记录 macOS 开发分支、已启动的运行包和本机待验收项。

## NotchGauge 1.2.1（392）

2026-12-29 优化会话读取、空闲显示数据复用、记录筛选和波纹参数。86 项定向测试通过。正式身份的双架构包已在本机安装并启动。[性能对照与复测方法](docs/performance/392.md)记录了短时 RSS 增加和空看板 P95 变化。未验证长期耗电或内存走势。公开下载和自动更新渠道仍为 1.2.0。

## NotchGauge 1.2.0 正式版

2026-12-20 已同步发布至 GitHub Latest 和 Sparkle。回滚入口为 v1.1.11（8168fc8）。[发布证据](VERSION_HISTORY.md#notchgauge-120) · [界面改动](docs/specs/README.md#notchgauge-120-正式版)

## NotchGauge 1.1.11 正式版

2026-12-19 已同步发布至 GitHub Latest 和 Sparkle。保留独立开发身份及本地偏好。稳定版回滚入口为 `v1.1.7`（e4bd542）。[发布证据](VERSION_HISTORY.md#notchgauge-1111) · [菜单栏管理](docs/specs/menu-bar-management.md)

## NotchGauge 1.1.7 正式版

2026-12-14，DSH 和 Magpie 独立接入已发布至 GitHub Latest 与 Sparkle，并在本机安装正式版。正式版和开发版保留独立偏好。回滚入口为 `v1.1.6`。[发布资产与核验记录](VERSION_HISTORY.md#notchgauge-117)

## NotchGauge 1.1.6 正式版

2026-12-12 12:06（北京时间），[灵动岛工作流](docs/specs/island-1.1.6.md)随 1.1.6 发布至 GitHub Latest 与 Sparkle。本机已安装正式版，实测版保留独立身份。多显示器、辅助功能和实际交互体验由用户验收。回滚入口为 `v1.1.5`。[发布资产与核验记录](VERSION_HISTORY.md#notchgauge-116)

## NotchGauge 1.1.5 正式版

2026-12-11 20:47（北京时间），1.1.5（内部 362）发布为 GitHub Latest，并同步上线 Sparkle。首次点击菜单栏快捷键会按需启动目标并等待图标，中断和失败的轮次从灵动岛隐藏。发布 PR 与实际合并提交的 CI 通过，签名包完成隔离启动、草稿和公开回下载。隔离 Sparkle 客户端 357 与 361 均发现 362。整机重启后刚登录的首次点击仍待实机验证。回滚标签为 `v1.1.4`。[发布资产与核验记录](VERSION_HISTORY.md#notchgauge-115)

## NotchGauge 1.1.4 正式版

2026-12-07 20:40（北京时间），1.1.4（内部 357）已发布为 GitHub Latest 并同步上线 Sparkle。灵动岛两层边框在展开、收回及中途反向时共用过渡几何，开发版交互已由用户验收。完成 PR 和发布提交 CI、签名包隐私检查、隔离启动及公开回下载。回滚标签为 `v1.1.3`。[发布资产与核验记录](VERSION_HISTORY.md#notchgauge-114)

## 2026-12-07 推送和安装包隐私检查

- 15:08（北京时间），在 `fix/privacy-guards` 分支新增 `.githooks/pre-push` 和 `.github/workflows/privacy.yml`，接入 `scripts/privacy/guard.py`。更新贡献指南、双语 README 和发布规则，说明安装、手工复核及草稿回下载步骤。CI 参数模拟覆盖普通推送、新分支、基线不可达及手动运行。
- 15:15，首轮检查发现 2026-10-08 的清理记录和文档快照中仍有 240 处机器临时目录前缀。已用占位符替换并更新清单。111 个归档成员逐一与原文比对，除路径外内容一致，大小及 SHA-256 校验通过。字体及旧图像中的随机字节仅按已核对的文件和匹配内容指纹处理。
- 15:17，安装固定版本的 Gitleaks，确认本仓库使用 `.githooks`。暂存树和模拟推送检查通过。隔离仓库中的测试路径即使在下一笔提交删除，仍被拦截且未显示原值。
- 15:17，`scripts/build-app.sh` 在输出 DMG 前检查镜像和校验文件，`scripts/generate-appcast.sh` 在签署清单前复核。1.1.3（内部 356）本地临时签名 Universal DMG 的签名、SHA-256 和 100 项文件扫描通过。错误校验值在两种检查中均被拒绝，未生成更新清单。本轮没有安装、启动或发布应用。远端 CI 待提交后核对。

## 2026-12-07 隐私清理与本地复核

- 13:26（北京时间），在 `fix/privacy-release` 分支将交接记录、历史版本说明、界面规范、玻璃效果规格及两份清理记录里的个人主目录改为 `~`，隐去开发者邮箱。同步处理 2026-10-08 的 Markdown 快照，去除归档属主信息并更新清单，111 份文档逐项核对字节数和 SHA-256 通过。
- 13:26，移除 `docs/media/readme/` 中含个人路径的中英审批截图共四张及旧演示视频两段，更新 0.9.1 素材清单。当前双语 README 无相关引用。保留的 36 张位图经本地 OCR 扫描未发现相关信息，11 项素材校验通过。
- 13:28，`scripts/build-app.sh` 在签名后检查整个应用包中的源码目录、构建目录和个人主目录。三类路径拦截和无害对照测试通过。使用本机 CMake 完成临时签名的 1.1.3（内部 356）离线重打包。DMG 校验、只读挂载和深度签名验证通过，100 个普通文件未检出个人目录或开发者邮箱，10 个 Mach-O 均含两种目标架构。保留 Sparkle 许可证中的上游署名。未替换运行包、发布或改写历史，历史资产需单独处理。

## NotchGauge 1.1.3 正式版

2026-12-06 19:27（北京时间），1.1.3 已发布为 GitHub Latest 并同步上线应用内更新。发布前，本机已用同一份 DMG 更新 `/Applications/NotchGauge.app` 并验证启动。用户已验收辅助功能权限提示的响应与设计。回滚基线为 `v1.1.2`。[发布资产和核验记录](VERSION_HISTORY.md#notchgauge-113)

## 辅助功能权限请求卡顿

2026-12-06 18:54（北京时间），本地分支 `fix/notchgauge-accessibility` 基于 `f6ad9e1`。本机 1.1.2 的系统日志显示授权请求和打开系统设置紧接发生，源码确认权限查询在主线程调用。原流程的隔离探针复现了这条调用路径。实际弹窗无响应时尚未采集线程堆栈。

- `Sources/QuotaView/Settings/AgentIntegrationSettings.swift` 将权限检查和请求移到后台执行，以异步方式打开系统设置。已有权限仍可直接进入设置管理。
- `Sources/QuotaView/Settings/SettingsIslandPage.swift` 与 `Sources/QuotaView/Island/Core/IslandMenuBarController.swift` 的请求入口共用该流程。
- `Tests/QuotaViewCoreTests/MenuBarManagementTests.swift` 增加两项回归检查，覆盖权限请求的执行线程、设置打开顺序及仅打开设置。18 项定向测试全部通过。独立探针验证权限检查等待时主线程能继续处理任务。
- `.build/DevelopmentRuntime/NotchGauge.app` 已完成 arm64 Debug 构建、开发签名和后台启动检查。测试实例已退出，原 1.1.2 正式进程仍在运行。实际弹窗响应由用户验收，修复待发布。

2026-12-06 18:58 后续修复。用户复测确认，未授权时点击应用内快捷键，NotchGauge 显示「需要辅助功能权限」后即无法操作。该路径在调用系统授权之前用 `NSAlert.runModal()` 进入应用级模态会话。

- `IslandMenuBarController.swift` 将快捷键的权限说明改为非模态面板。显示面板后立即结束菜单栏操作的忙碌状态，重复点击复用同一个可见面板。「取消」或关闭窗口可直接退出，「前往授权」进入此前验证的异步流程。
- `MenuBarManagementTests.swift` 的快捷键提示回归检查在旧代码上失败，更新后通过。19 项定向测试全部通过。开发包已重新构建、通过开发签名验证并后台启动；测试实例已关闭。待在未授权时点击快捷键并确认提示显示期间其他窗口仍能操作。

2026-12-06 19:05，用户确认非模态提示已解决卡顿，要求沿用旧提示的界面。参照原生提示恢复 260 pt 宽度、应用图标、标题与说明层级和按钮顺序。渲染继续使用非模态窗口。离屏量测中英文宽度和换行，窗口高度与旧提示均相差 1 pt。19 项定向测试通过；签名开发版已重建并正常重启。用户随后确认外观，授权将该修复作为 1.1.3（内部 356）更新本机并发布。回滚基线为 `v1.1.2`。

## NotchGauge 1.1.2 正式版

2026-12-06 18:43（北京时间），1.1.2（内部 355）已发布为 GitHub Latest，并同步上线应用内更新。最低 Codex Pro 档显示 Pro 10×，Pro 显示实际周额度，Plus 按实际窗口显示。回滚基线为 `v1.1.1`。已验收的本机内部 354 可以通过 Sparkle 更新到 355。[发布资产与验证](VERSION_HISTORY.md#notchgauge-112)

## NotchGauge 1.1.1 正式版

2026-12-06 13:01（北京时间），1.1.1 已发布为 GitHub Latest，并同步上线应用内更新。正式版缺少隐藏图标列表时，从同一用户的开发版偏好恢复持久记录。正式版已有列表或主动清空的状态继续有效。回滚基线为 `v1.1.0`。[发布资产和验证](VERSION_HISTORY.md#notchgauge-111)

## NotchGauge 1.1.0 正式版

2026-12-06 12:13（北京时间），1.1.0（内部 352）已发布为 GitHub Latest。当前稳定版回滚入口为 `v1.0.2-build.2`。本机隔离启动验证使用临时签名的 Universal DMG，开发用 Build 58 独立保留。[发布资产、提交与验证](VERSION_HISTORY.md#notchgauge-110)

- 发布分支合入用量页切换、灵动岛与用量页共用的快中慢线性动画、系统媒体通知驱动的封面更新，以及用户可选的更新检查与自动安装设置。正式分发身份为 `com.zeh.notchgauge`。
- 发布预检删除了旧的固定检查间隔。OpenCode 退出时使用安装器解析的助手路径，测试夹具同步补齐该路径。Claude 发布路径检查剔除了依赖本机旧目录的断言，独立夹具继续覆盖新旧开发路径。定向测试、963 项 Swift 全量测试与双架构打包通过。
- 1.1.0 于 2026-12-06 上线经过 EdDSA 验签的应用内更新清单。[发布记录](VERSION_HISTORY.md#notchgauge-110)

## NotchGauge 1.1.0 应用内更新开发记录

2026-12-06，分支 `feature/notchgauge-auto-update` 基于 `139ec48`。当前策略为用户自行选择检查时间和安装方式，首次使用仅手动检查。沿用同一未发布的 1.1.0 候选。

- 10:16–10:19，在本机钥匙串配置 NotchGauge 专属 Sparkle 签名密钥。修改 `Sources/QuotaView/App/AppUpdateController.swift` 和 `Support/Info.plist`，核对应用签名、发行身份、更新地址与公钥，开启 24 小时检查及签名清单和归档校验。扩展 `Tests/QuotaViewCoreTests/AppBehaviorTests.swift`，先复现原配置的四处断言失败。
- 10:19–10:24，更新 `scripts/build-app.sh` 及 `scripts/generate-appcast.sh`。临时签名正式包使用 `--adhoc`，预览包剔除更新配置。脚本核验 App 和 Widget、分发身份及版本，生成签名清单，并校验对应版本的下载地址和归档签名。中英文 README 记录首次安装和分发流程。
- 10:24–10:27，按用户要求将版本定为 1.1.0，更新 `AGENTS.md`、`Configs/App.xcconfig`、`Configs/Widget.xcconfig`、主程序与 Widget 的 plist、`SettingsAboutPage.swift`、`AppTranslations.json` 及发布脚本。用户可见版本采用三段式，移除独立构建号。内部 `CFBundleVersion` 为 348。验证了 1.1.0、1.1.1、1.1.2 的标签规则。
- 10:28，4 项定向测试、837 条本地化模板、arm64 Release 编译通过。隔离测试包的 App 和 Widget 均为 1.1.0。核对了自动检查开关、手动入口可用性和预览隔离。通过本机回环服务验证 DMG 和 ZIP 的签名清单。模拟 347 客户端选中 348，同版跳过，篡改清单和安装包均被拒绝。证据见 `.build/final110.log`。
- 10:30–10:33，按用户要求取消固定的 24 小时检查。修改 `AppUpdateController.swift`、`SettingsAboutPage.swift` 和 `AppTranslations.json`，检查方式可选仅手动、每次启动、每天或每周。定时检查按本地星期和时间执行，切换设置、系统时钟或时区时重排。选择自动检查后可独立开启 Sparkle 自动下载和安装。默认关闭。
- 10:33–10:34，调整 `Support/Info.plist`、`scripts/build-app.sh`、`scripts/generate-appcast.sh` 和中英文 README。更新 `AppBehaviorTests.swift` 后先复现 3 处配置断言失败，修改后 6 项定向测试和 841 条本地化模板检查通过。arm64 Release 编译通过，重新验证了 DMG、ZIP、预览隔离和签名拒绝。证据见 `.build/choiceFinal.log`。
- 10:35，隔离更新控制器连接本地回环服务。初始手动模式、取消旧计划及预览包均未发出请求。触发定时器和启动检查各请求 1 次，跨进程恢复了星期、时间和安装选择。证据见 `.build/probeChoices.log`。实际自动安装与重启待线上验收。

开发候选验证使用隔离的 Apple 芯片测试副本。正式包由 GitHub Releases 提供手动升级。线上查询、安装和重启需待公开清单通过准入与公证后验证。

## NotchGauge 1.0.2 Build 2 正式版

2026-12-06，1.0.2 Build 2（内部 347）已在 GitHub Releases 发布为 Latest。展开底栏文字及刷新、设置按钮随玻璃背景调整前景色。正式包使用 `com.zeh.notchgauge`。上一正式版 1.0.2 Build 1 仍可用于回滚。[发布资产和验证记录](VERSION_HISTORY.md#notchgauge-102-build-2)

## NotchGauge 1.0.2 Build 2 本地候选

2026-12-06，基于 1.0.2 正式版制作 Build 2（内部 347）。macOS 26 及以上的展开底栏文字、刷新和设置图标接入原生自适应玻璃，设置预览复用底栏样式。经典模式、减少透明度和旧系统沿用原底栏文字间距。

86 项定向测试通过。回归测试覆盖了经典样式中状态文字额外占用 16 pt 的问题。临时签名的双架构预览 DMG 位于 `dist/NotchGauge-v1.0.2-build.2-preview.dmg`，附 SHA-256 校验文件。已验证 DMG、包内 App 与 Widget 版本、签名、六个可执行文件的架构和本机路径。实际明暗背景切换待用户验收。

## NotchGauge 1.0.2 正式版

1.0.2 Build 1 已通过 GitHub Releases 公开发布。正式包使用 `com.zeh.notchgauge`。本机开发运行包为 0.9.9 Build 49。上一正式版 `v1.0.1` 保留为回滚入口。[发布资产和核验记录](VERSION_HISTORY.md#notchgauge-102-build-1)

## NotchGauge 1.0.1 正式版

1.0.1 Build 1 已公开发布。正式包使用 `com.zeh.notchgauge`。本机开发运行包为 0.9.9 Build 47。上一正式版 `v1.0.0`（提交 `4c3e6dd`）保留为回滚入口。发布资产和核验记录见[版本历史](VERSION_HISTORY.md#notchgauge-101-build-1)。

## NotchGauge 1.0.0 正式版

1.0.0 Build 1 已公开发布，采用临时签名，安装和首次打开步骤见[中文 README](README.zh-CN.md#安装)。正式包使用独立 Bundle ID `com.zeh.notchgauge`。本机开发运行包仍使用 0.9.9 Build 41。发布资产与验证记录见[版本历史](VERSION_HISTORY.md#notchgauge-100-build-1)。

## NotchGauge 本地开发版 Build 41

收起态媒体封面与波形沿轮廓等距移动，使用相同的 0.38 秒动画与轮廓裁切。暂停时媒体内容随轮廓向中心收回并淡出。减少动态效果时直接更新。

2026-12-05，`../NotchGauge.app` 已更新为 0.9.9 Build 41（内部 333）并重启。Debug 构建及 78 项定向 Swift 测试通过。无 AI 任务时，用本机实际音源在液态玻璃和经典纯色两种模式验证了播放、暂停、恢复及原生全屏往返。逐帧检查 215 帧桌面宽度过渡，未发现媒体越出轮廓。在全屏里暂停后退出直接恢复窄态，持续播放时退出可恢复媒体区及波形。证据见 `.build/notchgauge-media-motion/`。

## NotchGauge 本地开发版 Build 40

收起态两侧文字隐藏且岛内没有图标、媒体或系统调节提示时，轮廓沿用现有动效，左右等距向中心收窄。实体刘海保持完整覆盖，无刘海屏幕保留可点击的窄胶囊。岛内内容出现时恢复所需宽度。

2026-12-05，`../NotchGauge.app` 已更新为 0.9.9 Build 40（内部 332）并重启。Debug 构建及 75 项定向 Swift 测试通过，回归覆盖实体刘海、模拟刘海和无刘海布局。

## NotchGauge 本地开发版 Build 39

「灵动岛」的「布局与显示」新增「收起态同步显示文字」和「完成后保留时间」。同步开关默认开启。任一任务进行中或等待处理时，两侧文字同步显示。任务完成后按完成时间计算停留，时长可选 5 至 120 秒，每 5 秒一档，默认 100 秒。没有运行中或仍在停留期的任务时两侧文字同步隐藏。开关关闭时两侧文字始终隐藏，岛内展开展示仍可查看任务。

2026-12-05，`../NotchGauge.app` 已更新为 0.9.9 Build 39（内部 331）并重启。Debug 构建、153 项定向 Swift 测试及本地化检查通过。

## NotchGauge 本地开发版 Build 38

「灵动岛」中的「布局与显示」提供「显示收起态右侧文字」。关闭时直接将右侧文字留空，保留原布局，左侧内容与媒体波形继续显示。沿用 Build 37 保存的开关选择。

2026-12-05，`../NotchGauge.app` 已更新为 0.9.9 Build 38（内部 330）并重启。Debug 构建、67 项定向 Swift 测试及本地化检查通过。

## NotchGauge 本地开发版 Build 37

「设置」中的「灵动岛」页面新增「收起时显示已完成」开关，位于「布局与显示」。默认开启并保存选择。关闭后，收起态文字立即显示当前活动或「空闲」，展开后仍可查看任务完成详情。

2026-12-05，`../NotchGauge.app` 已更新为 0.9.9 Build 37（内部 329）并重启。Debug 构建、67 项定向 Swift 测试及本地化检查通过。

## NotchGauge 本地开发版 Build 36

收起态的「已完成」按任务完成时间到期，沿用现有隐藏时间偏好，默认 100 秒。到期后显示当前活动或「空闲」。展开后仍可查看已完成任务，重新展开、收起及普通刷新不续期。

2026-12-05，`../NotchGauge.app` 已更新为 0.9.9 Build 36（内部 328）并重启。Debug 构建、76 项定向 Swift 测试、运行包签名和进程路径核验通过。

## NotchGauge 0.9.9 Build 35

发行版使用 `com.zeh.notchgauge`、独立 Widget 标识、App Group 和活动数据通道。Universal 打包脚本从固定源码构建 MediaRemoteAdapter 并随包附带其许可证。下载入口由 [NotchGauge Releases](https://github.com/ZEH-Denia/NotchGauge/releases) 提供。

修复 Build 32 和 Build 34 审查发现的 Gemini 换号、Codex 日志发现、Claude 刷新时间、静音音量阶梯、全屏媒体键、收起文案、媒体监听和菜单栏问题。共享 Xcode 测试方案已接通 App 测试宿主。真实媒体控制、菜单交互及其他设备的表现待验收。旧菜单记录中漏存的图标可在恢复后重新隐藏。

2026-12-05，`../NotchGauge.app` 已升级至 0.9.9 Build 35（内部 327）并重启。共享 Xcode Scheme 的 `build-for-testing` 通过。完整 Swift 测试 955 项中 942 项通过、13 项按条件跳过。候选 ZIP 的解压签名、双架构、打包内置媒体适配器的只读查询及 SHA-256 校验通过。

Build 35 已通过 GitHub 发布为预览版。公开下载、源代码标签、签名状态和回下载记录见[版本历史](VERSION_HISTORY.md#notchgauge-首个预发布)。

## NotchGauge 本地开发版 Build 34

2026-12-05，NotchGauge「关于」页的项目署名更新为「© 2026 ZEH-Denia」，中英文 README 的维护者名称同步为该 GitHub 用户名。QuotaView 的上游署名仍为 Duoasa。App 和 Widget 的 Debug 构建通过。`../NotchGauge.app` 已更新并重启，已核对进程路径、签名及包内署名，版本为 0.9.9 Build 34（内部 326）。

### Build 34 发布前审查

- 本地候选包位于 `dist/NotchGauge-0.9.9-build34-universal-local-review.zip`，大小 29,369,230 字节，SHA-256 为 `d5d9b2f2f35ac8c0e3ce1b5f8d0edde2c741d8dced698a5a644fbe251d43063a`。从当前工作树构建 Release，解压后核对了 App、Widget、活动钩子和框架的 arm64 与 x86_64 架构、版本、署名及许可证。候选包使用开发身份和临时签名。macOS 分发检查提示缺少 Apple 公证票据。候选包的实际启动和界面待验收。
- Swift 测试共 937 项，923 项通过、13 项跳过、1 项失败。标题布局测试在 Build 34 和上游基线 `7c54abd` 均未找到 `IslandScrollingTextHost`。44 项原生问题协议模拟用例及 829 个源码文案模板检查通过。日志位于 `.build/final-review-build34/`。
- [旧打包脚本](scripts/build-app.sh#L24)仍使用 QuotaView 发行身份，并依赖已移除的 Sparkle 更新源和公钥。Git 远端指向 `Duoasa/QuotaView`，GitHub 未找到 `ZEH-Denia/NotchGauge`，本机没有有效的 Developer ID 签名身份。正式发行需要独立分发身份、签名、公证和目标仓库。候选包尚未上传。
- [媒体适配器](Sources/QuotaView/Island/Views/IslandMediaControls.swift#L60)仅在现用开发包中手工加入。候选包可通过公开源码构建，曲目信息和播放控制仍需要适配器的可复现集成。Build 32 审查记录中的 Gemini 切换账号后显示旧额度、静音后调高音量丢失原增益等问题仍可在代码中定位。Claude Code 无额度窗口且用量未变时，成功扫描后仍会保留旧更新时间。

## NotchGauge 本地开发版 Build 33

2026-12-05，`../NotchGauge.app` 已更新并启动，为 0.9.9 Build 33（内部 325）。当前开发包保留原有 Bundle ID、用户数据、媒体适配器及无 Widget 基座。Xcode 的 App 和 Widget Debug 构建通过，21 项定向测试通过。Build 32 运行包备份位于 `.build/build33-appearance-8_czyz6w/Previous.app`。

设置窗口、正文和标题栏现在同步切换外观。修复了三张外观预览的底部裁切、浅色退出按钮失焦后的文字对比度和窗口底角透明细缝。八个设置一级页已分别核对深色、浅色和自动模式。[本次外观检查](design-qa.md#设置窗口外观build-332026-12-05)

## NotchGauge 本地开发版 Build 32

2026-12-05，`../NotchGauge.app` 已更新并启动。版本为 0.9.9 Build 32（内部 324），开发 Bundle ID 为 `com.quotaview.development073`。App 和 Widget 的 Xcode Debug 构建通过，均为 Build 32 / 324。当前运行包沿用本地无 Widget 基座与媒体适配器，签名、进程加载路径及主程序哈希已核对。Build 31 运行包备份位于 `.build/build32-audit/runtime-stage.Pyiom5/Build31.app`。

- 用量刷新按当前 Agent 路由。Claude Code 等待本地读取结束，外部来源仅在账户和额度来源一致时保留上次成功结果。[Agent 接入规格](docs/specs/agent-integrations.md#原生额度读取097-build-9)
- Codex 使用文件事件发现变化，合并同批通知，已跟踪日志继续增量读取。750 个历史会话、三轮成对基准的中位数显示，平均单核 CPU 占用由 11.91% 降到 4.09%，新会话 P95 由 1,924 ms 降到 221 ms，已跟踪会话更新的 P95 由 372 ms 降到 218 ms。基准日志见 `.build/build32-audit/compare-baseline.log` 和 `.build/build32-audit/verified.log`。
- 任务页优先呈现活跃和待确认任务，停播时收起媒体栏，顶栏显示用量入口。设置支持关闭悬停展开，取消固定保留页面和草稿，鼠标命中区域由轮廓动画完成回调更新。[视觉与交互验收](design-qa.md#notchgauge-本地开发版-build-32--2026-12-05)

217 项定向测试和本地化检查通过。视觉观感、实际操作手感及其他设备由用户验收。

### Build 32 代码审查（2026-12-05）

本次审查覆盖 macOS 工作树相对上游 `7c54abd` 的改动及新增 Swift 文件。Xcode 27.2 的 Debug 构建通过，包内主程序、Widget、活动钩子均存在且可执行。SwiftPM 选取会话发现、原生 Agent、灵动岛和菜单栏五组测试，共 76 项通过、6 项条件跳过、0 项失败。本地化检查覆盖 829 个源码模板。此次只更新审查记录，运行包仍为 Build 32。

**已用隔离数据、纯函数或构建命令复现**

| 项目问题 | 触发条件与结果 |
| --- | --- |
| #0008 · [Gemini 账户复核](Sources/QuotaView/Runtimes/NativeQuotaClient.swift#L186) | 云项目缺失时，在额度请求期间从 A 切换至 B，A 的 40% 仍作为当前额度返回。成功响应需要独立校验登录身份。 |
| #0009 · [隐藏目录中的 Codex 日志](Sources/QuotaViewCore/CodexLocalRolloutDiscovery.swift#L145) | 运行中写入 `sessions/.backup/copied.jsonl`，文件事件和下一次完整扫描均将其列为候选。同一目录冷启动会排除它。 |
| #0010 · [复用 Codex 会话路径](Sources/QuotaViewCore/CodexLocalRolloutDiscovery.swift#L126) | 状态库暂不可读时，用用户会话原子替换内部任务日志。旧路径仍在排除表中，增量和完整扫描都漏报；重建扫描器即可发现。 |
| #0011 · [静音后的硬件音量](Sources/QuotaView/Island/Core/IslandSystemControls.swift#L83) | 原音量 75% 时静音，接管后的加音量键从显示值零开始计算，普通加一档写回 6.25%，细调写回 1.5625%。减音量则直接吞键。已验证实际步进算法，未调节硬件。 |
| #0007 · [Xcode 测试目标依赖](QuotaView.xcodeproj/project.pbxproj#L863) | 共享 Scheme 指定单个 `CodexModelsTests` 用例也在编译阶段退出 65。测试目标无法导入 `QuotaView` 和 `QuotaViewFutureContracts`，用例尚未启动。 |

**由源码和本机 SDK 核对，实际界面及设备表现待验收**

| 项目问题 | 触发条件与影响 |
| --- | --- |
| #0012 · [全屏切换时接管调节键](Sources/QuotaView/Island/Core/IslandNotchWindow.swift#L736) | 切换空间后延迟 350 ms 更新可见性。SDK 约定缺少 `kCGWindowIsOnscreen` 表示窗口未显示，代码却回退到可能滞后的 AppKit 状态。此时按音量或亮度键可能看不到系统或岛内提示。 |
| #0013 · [同一应用多个菜单图标](Sources/QuotaView/Island/Core/IslandMenuBarController.swift#L149) | 应用的一个图标可见、另一个在溢出区时，只保存可见数量。系统按应用隐藏全部图标后，岛内少一个入口。 |
| #0014 · [临时显示的菜单图标](Sources/QuotaView/Island/Core/IslandMenuBarController.swift#L572) | 第三方菜单保持打开约 60 秒后监听结束，之后关闭菜单也不会自动收回图标。再次打开同一应用的另一个图标时，已开启的系统开关也可能导致监听未重新建立。 |
| #0015 · [系统设置的语言](Sources/QuotaView/Island/Core/IslandMenuBarController.swift#L62) | 菜单栏管理按中英文标题匹配系统设置控件。使用日文等其他本地化标题时，即使已授予辅助功能权限，仍无法隐藏或恢复图标。 |
| #0016 · [收起态任务文案](Sources/QuotaView/Island/State/IslandBoardState.swift#L459) | 用共用动画状态生成任务文字，排队显示为“思考中”，中断显示为“空闲”。VoiceOver 也读取该文案。 |
| #0017 · [全屏后台媒体轮询](Sources/QuotaView/Island/Views/IslandBoardView.swift#L56) | 功能已启用但原生全屏隐藏灵动岛时，仍会查询媒体。带适配器的运行包每轮都会启动 Perl 子进程，两轮间隔约 2 秒。 |
| #0018 · [波形首次采集失败](Sources/QuotaView/Island/Views/IslandMediaAudioTap.swift#L32) | 播放器上报播放时，若 Core Audio 尚未注册其输出进程，首次准备失败便退出。同一播放器继续播放时没有重试。 |
| #0019 · [悬停预览收起](Sources/QuotaView/Island/Core/IslandNotchWindow.swift#L631) | 指针停在未固定预览底栏时，从外部暂停播放可使面板缩短。轮廓回调只更新鼠标穿透，指针已经落在岛外也不会启动收起计时，直到下次鼠标事件。 |

另有一个视觉观察待确认。用量页打开重置票时立即移除顶部播放器及间距，未滚动时票据锚点会随布局上移 62 pt。飞行动画是否从移动后的锚点开始，取决于首帧布局时序。[用量页的播放器与动画锚点](Sources/QuotaView/Island/Views/IslandBoardView.swift#L229)

## NotchGauge 本地开发版 Build 31

`../NotchGauge.app` 已启动，版本为 0.9.9 Build 31（内部 323）。应用图标与可见名称已更新，关于页和[中英文 README](README.zh-CN.md)标注基于 Duoasa 的 QuotaView 二次开发，并保留 GPL-3.0-only 与历史 MIT 声明。开发 Bundle ID 沿用以读取原有偏好，构建不配置上游更新源。SwiftPM 主程序编译、运行路径、签名、图标尺寸、本地化和离线更新检查通过。本机开发包沿用无 Widget 的测试包基座。完整 Xcode 构建和 XCTest 需要安装 Xcode，实际观感待用户验收。

2026-12-05 体验审查记录。M4 Pro、macOS 27.3、本机 Codex 会话活动期间，Build 31 进程在 18.07 秒内累计使用 2.88 秒 CPU，平均占单核 15.9%。另一次 8 秒调用栈采样反复命中 [Codex 本地会话发现](Sources/QuotaViewCore/CodexLocalRolloutActivityClient.swift#L779)中的 SQLite 查询和文件属性读取。该读数为当前工作负载的短时基准。源码审查还发现 [Claude Code 用量页的刷新](Sources/QuotaView/Runtimes/CodexActivityRuntime.swift#L356)会调用 Codex 状态刷新。两项待修复，已记录为项目问题 #0005 和 #0006。展开动效帧率及视觉交互待实机验收。

## 本地合并测试版 Build 30

`QuotaView 合并测试版.app` 已更新并启动，版本为 0.9.9 Build 30（内部 322）。展开页顶栏左侧也显示音量、静音、屏幕亮度和键盘背光进度，保留导航按钮和原内容布局。展开与收起共用监听、按键接管与提示计时。用真实亮度变化验证展开态提示状态、收起延续、正常消退和面板几何。8 项灵动岛检查、9 项菜单栏检查、开发编译、签名与运行二进制核对通过。当前运行包等待辅助功能权限以替换系统提示，实际观感待用户验收。见[系统调节提示规格](docs/specs/island-system-controls.md)。

## 本地合并测试版 Build 29

`QuotaView 合并测试版.app` 已更新并启动，版本为 0.9.9 Build 29（内部 321）。音量、静音、屏幕亮度和键盘背光共用岛内提示及系统按键接管。单屏支持 Command 加屏幕亮度键调节键盘背光。实机隔离测试覆盖四类按键、静音长按、单屏组合键和交回系统，已恢复原水平和静音设置。8 项灵动岛检查、9 项菜单栏检查、开发编译、签名和运行二进制核对通过。当前测试版尚待重新授予辅助功能权限。见[系统调节提示规格](docs/specs/island-system-controls.md)。

## 本地合并测试版 Build 28

`QuotaView 合并测试版.app` 已更新并启动，版本为 0.9.9 Build 28（内部 320）。收起的灵动岛可见且取得辅助功能权限时，亮度键直接调节屏幕并在岛内显示进度条。设置可关闭替换。用户重新授权后，在正在运行的 Build 28 验证亮度键调节了内建屏、岛内显示亮度提示且事件被拦在系统处理前。隔离测试确认不可接管时按键透传，测试后已恢复原亮度。8 项灵动岛检查、9 项菜单栏检查、开发编译、签名和运行二进制核对通过。见[音量与亮度规格](docs/specs/island-system-controls.md)。

## 本地合并测试版 Build 27

`QuotaView 合并测试版.app` 已更新并启动，版本为 0.9.9 Build 27（内部 319）。系统音量或亮度变化时，收起的灵动岛内默认显示进度条，约 1.2 秒后恢复原状态。展开页移除了音量与亮度滑块。实机从 QuotaView 外调节默认输出音量和内建屏亮度，确认提示状态更新并恢复原硬件设置。7 项灵动岛检查、9 项菜单栏回归、开发编译、签名及运行二进制核对通过。实际观感待用户验收。见[音量与亮度规格](docs/specs/island-system-controls.md)。

## 本地合并测试版 Build 26

`QuotaView 合并测试版.app` 已更新并启动，版本为 0.9.9 Build 26（内部 318）。DSH 桌面版默认使用本机 Magpie 时，灵动岛用量页显示 Magpie 的上游账户额度。定向检查覆盖本机网关、离线、远程地址拒绝和 DeepSeek 直连回归。实机读取 WorkBuddy AI 与 Qoder CN 的额度。开发编译、签名及运行二进制均已核对，界面待用户验收。见[Agent 接入规格](docs/specs/agent-integrations.md#dsh-的-magpie-额度099-build-26)。

## 本地合并测试版 Build 25

`QuotaView 合并测试版.app` 已更新并启动，版本为 0.9.9 Build 25（内部 317）。展开任务页和用量页的媒体栏增加默认输出音量、当前屏幕亮度滑块。设置可关闭滑块，并可开启默认关闭的收起态按键提示。实机默认输出与内建屏已调节、读回并恢复原值。7 项灵动岛、9 项菜单栏定向检查通过，开发编译、签名和运行路径已核对。外接屏、实体按键提示和视觉待验收。见[音量与亮度规格](docs/specs/island-system-controls.md)。

## 本地合并测试版 Build 24

`QuotaView 合并测试版.app` 已更新并启动，版本为 0.9.9 Build 24（内部 316）。收回时固定展开宿主的现有尺寸，任务页保持媒体、隐藏图标和滚动行布局至淡出结束。媒体监听在展开与收回之间持续运行。5 项灵动岛冒烟覆盖正常淡出、禁用动画时清理与双向切换，9 项菜单栏回归通过。开发编译、签名和运行路径已核对，实际收回手感待用户验收。

## 本地合并测试版 Build 23

`QuotaView 合并测试版.app` 已更新并启动，版本为 0.9.9 Build 23（内部 315）。灵动岛展开和收回共用 380 ms 对称曲线，中段接近匀速，起止平缓。玻璃背景、经典外壳和确认高光共用同一曲线。正文位移和淡入淡出同步完成，反向切换沿用当前插值状态。5 项灵动岛冒烟、9 项菜单栏回归、开发编译、签名和运行路径检查通过。实际动效待用户验收。

## 本地合并测试版 Build 22

`QuotaView 合并测试版.app` 已更新并启动，版本为 0.9.9 Build 22（内部 314）。空闲与全部任务完成共用收起宽度，按当前语言中较宽的状态标签和最大额度显示测量。定向检查覆盖三类屏幕、所有支持语言、额度变化和双向切换。4 项灵动岛冒烟、9 项菜单栏回归、开发编译、签名和运行路径检查通过。视觉待用户验收。

## 本地合并测试版 Build 21

`QuotaView 合并测试版.app` 已更新并启动，版本为 0.9.9 Build 21（内部 313）。无任务或全部任务完成时，收起态按额度和状态文字收窄。刘海屏保留摄像头安全区，无刘海屏将额度和状态并排。运行中、待确认和媒体播放沿用各自的收起布局。4 项定向冒烟与 9 项菜单栏回归通过，开发编译、签名和运行路径已核对。视觉待用户验收。

## 本地合并测试版 Build 20

`QuotaView 合并测试版.app` 已更新并启动，版本为 0.9.9 Build 20（内部 312）。展开页底栏现在显示刷新和设置两个按钮。隐藏图标层复用 AI 任务卡片的宽度和左右边距，有任务滚动条时两层一起避让。原快捷菜单的「展开系统溢出区」移至「设置 → 菜单栏」。9 项定向检查覆盖有滚动条和无滚动条的对齐，开发编译、签名和运行路径已核对。视觉待用户验收。

## 本地合并测试版 Build 19

`QuotaView 合并测试版.app` 已更新并启动，版本为 0.9.9 Build 19（内部 311）。隐藏图标优先直接调用同一进程的原菜单，无需改变图标可见性。需要临时显示的项目通过后台系统设置切换可见性，保留前台应用。缺少辅助功能权限时先显示 QuotaView 内的授权提示，由用户主动打开授权页。用真实 WhatCable 核对弹窗归属、图标持续隐藏及系统设置未启动。另核对后台临时显示、重新隐藏和前台保持。8 项定向检查、开发编译、签名与运行路径通过。

## 本地合并测试版 Build 18

`QuotaView 合并测试版.app` 已更新并启动，版本为 0.9.9 Build 18（内部 310）。灵动岛任务展开页在媒体和 AI 任务下方增加隐藏菜单栏图标层。图标逐行居中、按宽度换行，内容超过可用高度时图标区独立滚动。点击图标按原有菜单栏控制器直接打开对应应用的原菜单。零隐藏项不占位，收起、隐私、用量与审批页面不显示此层。实际链接应用代码的 8 项菜单栏逻辑、布局与看板状态检查通过，开发编译、签名与运行路径已核对。视觉和新入口的真实点击待用户验收。

## 本地合并测试版 Build 17

`QuotaView 合并测试版.app` 已更新并启动，版本为 0.9.9 Build 17（内部 309）。设置侧栏新增「菜单栏」，提供图标隐藏、恢复常驻、左右排序和打开隐藏项原菜单。列表按可见、已隐藏和溢出分组，取设置窗口所在屏幕。设置页和灵动岛共用一个控制器，并沿用现有恢复记录。设置侧栏顺序、菜单栏逻辑定向检查、开发编译、签名和运行路径已核对。设置页交互和视觉待用户验收。

## 本地合并测试版 Build 16

`QuotaView 合并测试版.app` 已更新并启动，版本为 0.9.9 Build 16（内部 308）。菜单栏排序改为发送完整的 ⌘ 按下、拖动和释放事件。辅助功能授权无效时，「允许 QuotaView 管理菜单栏」会直接打开系统隐私设置。

用户重新授予辅助功能权限后，已从运行中的灵动岛入口完成真实图标冒烟。Macs Fan Control 与 WhatCable 的左右顺序交换并恢复。Macs Fan Control 隐藏后从顶部消失，点击灵动岛中的隐藏项打开了该应用进程的原生菜单，按 Esc 关闭后自动收回。随后用「恢复常驻」回到测试前可见状态，隐藏和临时显示记录都已清空。四项逻辑检查、开发编译和签名验证通过。

## 本地合并测试版 Build 15

`local/desktop-spaces` 的 `QuotaView 合并测试版.app` 已更新并启动，版本为 0.9.9 Build 15（内部 307）。macOS 27 的灵动岛展开页新增菜单栏入口。开发版提供按应用隐藏和恢复、相邻可见图标排序、选择隐藏图标时暂时显示并尝试打开原菜单。系统开关改动前保存恢复记录，遇到重名或不明确的图标位置时停止处理。实现不依赖 Thaw。

开发编译、签名、运行路径和 4 项独立逻辑检查通过。本机读到 macOS 的可见性开关和溢出区状态。隔离图标没有出现在系统可见性开关列表，也未取得排序或原菜单打开回执，三项真实操作仍待实机验收。测试实例已退出。见[顶部菜单栏管理规格](docs/specs/menu-bar-management.md)。

## 本地合并测试版 Build 14

`local/desktop-spaces` 的 `QuotaView 合并测试版.app` 已更新并启动，版本为 0.9.9 Build 14（内部 306）。收起态只在播放时显示封面和音频条，并在当前宽度设置基础上增加空间。暂停时回到原收起宽度，展开的播放器保留暂停曲目和播放按钮。宽度动画沿用灵动岛过渡，并遵循减少动态效果设置。播放、暂停、恢复、隐私过滤及三类屏幕的宽度逻辑检查通过。签名及运行路径已验证，视觉待用户验收。

## 本地合并测试版 Build 13

`local/desktop-spaces` 的 `QuotaView 合并测试版.app` 已更新并启动，版本为 0.9.9 Build 13（内部 305）。任务页和用量页的展开播放器在歌名左侧显示 36 pt 封面，收起态和展开态共用封面组件与媒体数据。换歌、暂停、缺失封面与停止播放的定向检查通过，签名及运行路径已验证，视觉待用户验收。

## 本地合并测试版 Build 12

`local/desktop-spaces` 的 `QuotaView 合并测试版.app` 已更新并启动，版本为 0.9.9 Build 12（内部 304）。设置侧栏移除「Bug 反馈」，并清理二维码和相关翻译。Agent 接入列表与二级页标题共享品牌图标，从资源子包读取失败时改用主应用的资源目录。已验证 7 个设置入口、11 个 Agent 图标、签名和运行路径，视觉待用户验收。

## 本地合并测试版 Build 11

`local/desktop-spaces` 构建的 `QuotaView 合并测试版.app` 已更新并启动，版本为 0.9.9 Build 11（内部 303）。普通和媒体收起态共用同一状态配色。运行中用青绿，思考中用浅紫，待确认用橙色。待确认同时优先决定文字和颜色。定向状态冒烟、签名及运行路径检查通过，视觉待用户验收。

## 工作区与版本定位

| 对象 | 当前状态 |
|---|---|
| 工作区 | `~/.codex/worktrees/quotaview-073/widget` |
| 重构分支 | `codex/macos-architecture`，Build 33/34 源码基线 `e49e139` |
| 开发版 | 0.9.9 Build 13（内部 294），`com.quotaview.development073` |
| 运行包 | `.build/DevelopmentRuntime/QuotaView.app`，本地未提交工作树构建，签名、版本、构建输入与实际加载路径见 `.build/macos-architecture/codex-question-hit-test/runtime-result.json` |
| Widget 试点保存点 | 本地分支 `spike/swift6-build35`，提交 `f841624`。Build 41 已恢复兼容夹具、验证 Swift 6 包模块及 App/Widget 的原生编译归属 |
| 工作进度 | Build 13 的前台单题已实测一次确认送达。审批与问答使用本机 560 pt 展开宽度，外观待用户验收。DSH 接单协议已完成对照复测 |

## macOS 0.9.9 Build 3 / 正式发布

0.9.9 Build 3（内部 295）已获准发布到 GitHub 和 Sparkle 全量更新通道。对应标签为 `v0.9.9-build.3`，资产为 `QuotaView-v0.9.9-build.3.zip`。回滚至公开的 0.9.9 Build 2（内部 284）。发布验证中。

## 0.9.9 Build 13 / 原题发送与审批宽度

月相题、茶题均在 Build 12 的命中检查中停止。茶题实测首次返回外层容器，80 毫秒后返回正确按钮。Build 13 短暂复查并要求连续命中。审批与问答按现有展开宽度排版，本机偏好为 560 pt。39 项定向测试通过，仅开发版运行。22:42 季节题实测，岛上选中后派发一次发送点击，原轮次收到了「春天」。运行证据见 `.build/macos-architecture/codex-question-hit-test/season-receipt.log`。树题截图时 macOS 前台应用为 QuotaView，Build 13 按规则显示跳转。隔离回放另确认实际分页的题卡也会只读。[树题诊断](docs/specs/codex-desktop-confirmation-sync.md#树题只读与多题分页) · [前台发送](docs/specs/codex-desktop-confirmation-sync.md#099-build-13-前台发送按钮命中) · [宽度契约](docs/specs/island-expanded-width.md#宽度契约)

## 0.9.9 Build 12 / Codex 前台确认并发送

25 项问答测试通过，覆盖后台切换、重复确认、回执超时以及迟到回执按原题结算。隔离接收进程的原生发送按钮收到一次点击，相邻按钮零次。开发运行包已重启并核对实际加载路径。[前台确认并发送](docs/specs/codex-desktop-confirmation-sync.md#099-build-12-前台确认并发送)

## 0.9.9 Build 11 / Codex 前台填入与后台跳转

默认启动的桌面版本与最近公开的 26.1120 桌面版本系列一致。旧桌面 IPC 拒绝连接，共享控制 socket 缺失。已验证同一共享服务的实际 QuotaView 客户端可回答隔离测试题，原轮次收到匹配回执。命令审批、原题路由、填入状态和手动结算共 37 项定向测试通过，仅开发版运行。[规格和核验范围](docs/specs/codex-desktop-confirmation-sync.md#099-build-11-前台填入与后台跳转)

## 0.9.9 Build 10 / Codex 原题选项点击

岛内改选只更新草稿，点「打开原题并发送」后才允许切换原聊天。开发版向核实过的前台 Codex 原题选项发送一次窗口内鼠标点击，随后等待原轮次回执。27 项定向冒烟已通过，开发运行包已重启。构建、签名、进程和测试记录位于 `.build/macos-architecture/codex-option-click/`。[原题选项点击](docs/specs/codex-desktop-confirmation-sync.md#099-build-10-原题选项点击)

## 0.9.9 Build 9 / Codex 选项读回

Build 8 已定位到原题单选控件缺少勾选值，导致发送前中止。Build 9 在可验证的条件下继续准备和发送，已通过 26 项问答冒烟并核对签名与运行路径。证据在 `.build/macos-architecture/codex-question-readback/`。[原题读回](docs/specs/codex-desktop-confirmation-sync.md#099-build-9-原题选项读回)

交通工具题的实际点击已确认可写入「飞机」草稿。macOS 返回发送动作成功后，Codex 原卡仍保留草稿和发送按钮，原会话没有对应回执。本机默认启动的 Codex Desktop 岛内单选直接发送验收未通过。记录在 `.build/macos-architecture/codex-question-readback/traffic-result.json`。

## 0.9.9 Build 8 / Codex 原题发送

用户确认 Build 7 的唯一原题回执来自 Codex 内手动回答。Build 8 在核实原题草稿后使用单一发送动作，覆盖 Codex 已将草稿转换为选中项的情况。25 项定向冒烟通过，开发版已重启并通过签名及进程校验，真实提交待验收。证据在 `.build/macos-architecture/codex-question-send/`。[原题验证与发送](docs/specs/codex-desktop-confirmation-sync.md#099-build-8-验证草稿后发送)

## 0.9.9 Build 7 / Codex 单题响应

Build 6 颜色题收到了故障反馈，选项没有送达。Build 7 将已知桌面会话的原题扫描移至确认时，移除重复扫描；已打开原题时直接使用匹配的单选控件。滚动遮罩的状态更新已移出 SwiftUI 布局回调。44 项问答与滚动冒烟通过，开发签名、App 与 Widget 构建、运行路径已核对，仅开发版主进程运行。证据在 `.build/macos-architecture/codex-question-latency/`。真实岛内确认到原轮次回执的验收仍待完成。[单题响应与排查](docs/specs/codex-desktop-confirmation-sync.md#099-build-7-单题响应与排查)

## 0.9.9 Build 6 / Codex 原生单选提交

用户反馈 Build 5 的「蓝莓」已填入原题，仍需在原窗口手动发送。Build 6 将岛内选项匹配到原生单选控件，确认后激活一次。18 项定向冒烟通过，原生选项处理函数在隔离环境触发一次完成回调。开发签名、版本和运行路径已校验，真实桌面单选提交待用户验收。[单选提交与回执](docs/specs/codex-desktop-confirmation-sync.md#099-build-6-原生单选提交)

## 0.9.9 Build 5 / Codex 后台会话问答

Codex 主窗口停在其他聊天时，支持的单题可以先在岛上选择或输入。点「打开原题并发送」后才打开对应线程，核验原问题卡后发送一次。不同原生草稿和核验失败都可在岛内查看原因。原卡已打开时沿用「确认」。[确认与回执](docs/specs/codex-desktop-confirmation-sync.md#099-build-5-后台会话单题)

30 项定向冒烟均已通过，其中共享运行时用例在独立临时 Codex 数据目录执行，原轮次收到回答回执。另以本机 DSH 审批与问答服务复核正式插件的允许、拒绝和交回。开发版已重启并核对加载路径，仅开发版主进程运行。证据在 `.build/macos-architecture/codex-background-question/`。后台会话实际切换、桌面原卡发送与按钮体验待用户验收。[DSH 接单对照](docs/specs/dsh-interactive-approvals.md#2026-11-29-接单协议复测)

## 0.9.9 Build 4 / 岛内审批与问答

已在隔离环境复现旧灵动岛开关导致 DSH 只能提醒。相同偏好组合在本机 DSH 官方审批与问答服务上通过，覆盖允许、拒绝、交回、隐私或审批关闭，以及错误路由的检测与修复。共 11 项定向冒烟通过，含跨 Agent 偏好、Claude Code 隐私交回、Devin 双端、Antigravity、OpenCode 和 Codex 卡片与权限 Hook；六种界面的文案检查通过。

0.9.9 Build 4（内部 285）的 App 和 Widget 已完成 Xcode 增量编译与开发签名校验，主进程已从 DevelopmentRuntime 加载。已按用户要求正常退出正式版，仅开发版运行。DSH Desktop 和 Web 配置都指向开发插件，开发进程持有对应套接字，通道为可交互。证据在 `.build/macos-architecture/dsh-legacy-approval/`。设置页排版、真实 DSH 会话按钮及点击由用户验收。[审批与问答排查规格](docs/specs/agent-integrations.md#099-build-4-审批与问答排查)

## macOS 0.9.9 Build 2 / 正式发布

正式版 Build 2（内部 284）包含 Antigravity 直接父子归组与 Claude Code 角色名修复。GitHub 与 Sparkle 均已发布。已用正式 Build 1 的 Sparkle 确认可以查询到 Build 2。上一稳定版为 `v0.9.9-build.1` / `b0afb04`。[发布证据及回滚入口](VERSION_HISTORY.md#当前最新版本)

## 0.9.9 Build 3 / Claude Code 并行子 Agent 名称

隔离回归在修复前复现名称丢失。修复后 4 项定向测试通过，涵盖三个并行子行的省略与空白角色字段、单个角色显式更新、各子任务结束及父轮次持续运行。开发签名、App 与 Widget 版本及主进程加载路径已核验，仅开发版运行。测试与部署证据位于 `.build/macos-architecture/cc-child-roles/`。

使用 Claude Code 2.1.292 和本地模拟模型实际派生 Explore、Plan 与 general-purpose。验收脚本在转发子任务读取文件的工具事件时省略角色字段，三条子行并行显示期间用户确认成功。

## 0.9.9 Build 2 / Antigravity 直接父子识别

隔离测试 4 项通过。双父任务并行时，父关系迟到的子任务从独立卡迁到正确父卡，保留开始时间与活动状态，旧审批失效。子任务的计划已达 95%，结束后父任务的计划、最终回答、21 个 Token 与速率均独立，全局统计含子任务共 121 个 Token。旧版摘要库、系统消息头和多客户端歧义均有夹具覆盖。Xcode Debug 增量构建、开发签名及实际加载路径已核验。测试与部署记录位于 `.build/macos-architecture/anti-children/`。实际客户端交互待验收。

11 月 28 日并行验收期间，桌面摘要库中 3 个 `research` 会话具有同一个直接父 UUID。使用真实关系和模拟 Hook 事件在开发源码回放，1 张父卡显示 3 个子行，逐一结束后子行递减到 0，父卡持续运行。记录在 `.build/macos-architecture/anti-children/parallel-real-source-replay.log`。当时已安装 Build 1 与开发 Build 2 均有启用的 Anti Hook，两个在屏灵动岛窗口的位置和大小完全相同。随后按用户授权正常退出正式版，已确认在屏灵动岛只剩开发版进程 87886，开发通道 Hook 已启用，监听套接字存在。用户随后反馈单开开发版验收通过。

## 0.9.9 Build 1 / 正式发布

macOS 0.9.9 Build 1（内部 281）已发布到 [GitHub](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.1) 与 [Sparkle](https://duoasa.github.io/QuotaView/appcast.xml)。回滚基线为 `v0.9.7-build.1` / `8109feb`。发布验证在独立检出中完成。[版本历史与验证证据](VERSION_HISTORY.md#当前最新版本)

## 0.9.9 Build 1 / 更新与公告

四组十条公告已按用户定稿写入，覆盖六种界面语言。3 项公告提醒测试与本地化检查通过，已逐条核对简体中文标题、正文和分组顺序。Xcode Debug 开发包已启动，已核验进程加载路径、包内文案与翻译资源，以及 App 和 Widget 的 0.9.9 Build 1（内部 281）身份。用户可在「设置 → 关于 → 更新与公告 → 查看」验收。证据目录为 `.build/macos-architecture/announcement-099/`。

## Build 42–43 / 进行中步骤与计划进度

Build 42（内部 279）的隔离用例验证了 Antigravity 追加 `update_focus` 后，无需新的 Hook 即可在卡片和详情读取标题，完成后仍显示本轮最终回答。Build 43 同步 `update_steps` 状态和 Claude Code 的成功计划回执。复用原有进度效果与无计划估算，运行中计划上限 95%，真实成功结束后 100%。

Build 43 的 8 项 Swift 定向冒烟全部通过。Claude Code 2.1.292 的现代和旧版任务工具在隔离目录通过本地模拟模型实际执行。Xcode Debug 开发签名构建成功，已重新启动并核对本机运行包。证据在 `.build/macos-architecture/antigravity-focus/` 和 `.build/macos-architecture/agent-plans/`。实际客户端视觉与交互待用户验收。

## Build 41 / Swift 6 编译归属与旧快照兼容

独立 SwiftPM 构建覆盖四个 Swift 6 模块，原生 Xcode Debug 的 Core 使用 Swift 6，App、Widget 与 Hook 直接编入的共享源码继续使用 Swift 5。旧 Widget 快照经生产文件存储器读写逐字节一致。隔离全量 XCTest 发现 895 项，884 项通过、11 项按条件跳过，失败 0 项；另外 44 项问答契约通过。详见[编译矩阵与并发审计](docs/specs/macos-architecture.md#build-41-编译边界与快照)。待用户验收真实客户端、桌面窗口和视觉效果。

## Build 40 / 活动状态职责与浮层观察

107 项 Swift 定向测试通过。相同的 12 次跨分钟事件中，折叠、展开岛的 body 各从 12 次降到 0 次，额度浮层内容仍更新 12 次；真实任务和用量变化仍更新对应视图。六场景数据、各 Store 保留理由及调度审查见 macOS 架构规格。

## Build 39 / Devin、Antigravity 与通用 Hook 分离

36 项 Swift 定向测试中 34 项通过、2 项按条件跳过（本机登录窗口、外部历史样本），44 项问答契约通过。独立测试覆盖 Devin 双端与重复提交、取消并重启后的 Antigravity 旧扫描、只读 Hook 和来源独立断开。运行时与来源职责见 Agent 接入规格。

## Build 38 / App 分层与四个主文件拆分

设置、Board、活动灵动岛与烟雾渲染已按职责拆分，157 个原顶层类型逐项核对。90 项 Swift 定向测试通过。受控开发台在隔离目录完成准备与编译，Metal 源码逐字节相同，实际编译通过。两份用户本地原型使用副本核验；多任务旧准备脚本在重构前后均依赖已失效的 glowPath 锚点，冻结输入验证通过。详细结果见本批验证目录。

## Build 37 / 请求结算与占位展示解耦

状态机只依赖 Foundation 和 QuotaViewCore，App 层负责等待文案、卡片身份及提交态投影。独立编译通过，5 个无 UI 场景以及 43 项定向用例通过（含单独运行的隔离 native fixture）。详见本批验证目录。

## Build 36 / 请求生命周期物理拆分

请求状态机移至独立源文件，七个时间参数由调用方提供。抽出部分在排除时间默认值后与上一提交逐字相同。定向套件 39 项通过，另 1 项在隔离 native fixture 中补跑通过。展示模型的依赖留给 4b。

## Build 35 / DSH 交互适配器

DSH 请求、交回和标题读取已由独立适配器管理。10 项 Swift 定向测试及 44 项问答契约用例通过。SDK 测试入口修正及复验记录见 `.build/macos-architecture/3/scope-tests.json`。实际桌面操作待用户验收。

## 0.9.7 Build 34 / OpenCode 请求回传（本地开发）

OpenCode 的交互请求登记、一次性提交、回执超时与撤销已拆到 `OpenCodeInteractionAdapter.swift`，会话和监听仍由共用运行时管理。已在隔离夹具复现原客户端回答后，同轮重放 `question.asked` 会重新出现可答卡；插件现在按原生请求身份忽略这类重复通知。详见[OpenCode 请求回传](docs/specs/agent-integrations.md#build-34-opencode-请求回传)。

7 项 OpenCode 定向测试通过，零跳过。覆盖主通路优先、官方 SDK 1.19.5 在隔离传输中回传问答及权限、双击、回执丢失后禁止重发、原客户端结题、换轮及同 ID 新题。官方 CLI 1.19.5 使用本地模型完成任务状态冒烟。开发签名的 Build 34（内部 271）已启动，保留 Build 33 的设置窗口清理。实机交互待用户验收；证据在 `.build/opencode-097b34/`。

## 0.9.7 Build 33 / 设置窗口与旧菜单清理（本地开发）

设置窗口控制器、窗口类型与尺寸规则位于 `Sources/QuotaView/Settings/SettingsWindowController.swift`。灵动岛齿轮和重新打开 App 仍调用同一控制器。已核对生产端没有创建旧菜单控制器的入口，移除旧面板、状态栏标签、菜单重置演示和专属玻璃绘制，保留偏好兼容逻辑。灵动岛使用独立的 30 天费用模型 `Sources/QuotaView/Island/State/EstimatedCostChartModel.swift` 和原有额度倒计时格式。窗口复用及历史菜单的适用范围见[界面规范](docs/design/QUOTAVIEW_UI_RULES.md#设置窗口)。

15 项定向冒烟通过，覆盖原生设置窗口、费用计算、缺失数据、额度倒计时和偏好恢复。本地化检查与 Xcode Debug 构建通过。已核验 App 和 Widget 的开发签名、App Group、运行包内容与新进程的实际加载路径。本机已启动 Build 33（内部 270），证据在 `.build/settings-menu-097b33/`，窗口交互和费用图表外观待用户验收。

## 未完成项

- 用户实机检查设置窗口复用和费用图表，以及 OpenCode 原客户端结题、换轮后旧卡撤下。
- 跨 Agent 真实请求、辅助功能、多屏、Intel 与长时间运行的历史验收范围可按来源查阅。[交互规格](docs/specs/agent-integrations.md) · [设计验收记录](design-qa.md) · [此前未完成项](docs/archive/2026-11-26/HANDOFF.md#未完成项)

## 历史入口

Build 34 及以前的开发记录、原验证结果、历史下一步和故障排查已全文归档。查验本机源码时以目标工作区的分支、状态和已运行包为准。[完整开发交接归档](docs/archive/2026-11-26/HANDOFF.md) · [工作区约束](AGENTS.md)

<a id="展开宽度与图表横向滚动2026-10-09已进入开发包"></a>

[2026-10-09 展开宽度与图表横向滚动的交付记录](docs/archive/2026-11-26/HANDOFF.md#展开宽度与图表横向滚动2026-10-09已进入开发包)
