# NotchGauge 与 QuotaView 版本历史

本页索引已发布的版本。开发构建与待验收项见[开发交接](HANDOFF.md#工作区与版本定位)。各次发布的资产、签名、公证、回下载及撤回记录保存在[完整版本历史](docs/archive/2026-11-26/VERSION_HISTORY.md)。

## NotchGauge 首个预发布

2026-12-05 发布 NotchGauge 0.9.9 Build 35 预览版（内部 327）。[GitHub 预发布](https://github.com/ZEH-Denia/NotchGauge/releases/tag/v0.9.9-build.35-preview)的标签为 `v0.9.9-build.35-preview`，源码提交为 `1409166736ba395c670fb3162c8e34ad9f5f49c7`。

Universal ZIP 为 29,482,812 字节，SHA-256 为 `ddad44609d894c58ac21e4502afb50c9ccae1c978203d4995ba2f55f140f40a5`。ZIP 和校验文件的公开回下载均与本地原件一致。[ZIP](https://github.com/ZEH-Denia/NotchGauge/releases/download/v0.9.9-build.35-preview/NotchGauge-v0.9.9-build.35-preview.zip) · [SHA-256 文件](https://github.com/ZEH-Denia/NotchGauge/releases/download/v0.9.9-build.35-preview/NotchGauge-v0.9.9-build.35-preview.zip.sha256)

预览包使用临时签名，尚无 Apple 公证票据。解压签名、arm64 和 x86_64 架构及媒体适配器加载通过验证。完整 Swift 测试中 942 项通过、13 项按条件跳过。实际 Widget 共享容器、Intel 启动和界面体验仍待实机验收。

首轮 GitHub CI 的 Xcode 构建通过，SwiftPM 测试在旧构建系统中未编译图标目录。CI 改为在执行原生 SwiftPM 测试前用 Xcode 的 `actool` 编译资源。[首轮 CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/47501765918) · [当前 CI](https://github.com/ZEH-Denia/NotchGauge/actions/workflows/ci.yml)

## 当前最新版本

| 平台 | 稳定版 | 回滚入口 |
|---|---|---|
| NotchGauge macOS | [1.2.0](https://github.com/ZEH-Denia/NotchGauge/releases/tag/v1.2.0)，内部 391，2026-12-20 发布 | [1.1.11](#notchgauge-1111) |
| macOS | [0.9.9 Build 2](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.2)，内部 284，2026-11-28 发布（UTC） | [0.9.9 Build 1](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.1)，内部 281 |
| Windows | [0.8.3-win.13](https://github.com/Duoasa/QuotaView/releases/tag/v0.8.3-win.13)，使用独立签名 appcast | [Windows 首个正式版与回滚记录](docs/archive/2026-11-26/VERSION_HISTORY.md#windows-083-win首个正式版--windows-回滚基线) |

### NotchGauge 1.2.0

| 项目 | 发布证据 |
|---|---|
| 版本 | [GitHub Release](https://github.com/ZEH-Denia/NotchGauge/releases/tag/v1.2.0)，标签 `v1.2.0`，内部 391，[源码提交](https://github.com/ZEH-Denia/NotchGauge/commit/9672baaff21d5f8fc2e10e598ffe51d1e1cdcf2a) `9672baaff21d5f8fc2e10e598ffe51d1e1cdcf2a` |
| 改动 | 设置分组与提示、液态玻璃和任务文字对比度、长标题截断、成本及 Token 图表配色与路径缓存。 |
| 安装包 | [NotchGauge-v1.2.0-adhoc.dmg](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.2.0/NotchGauge-v1.2.0-adhoc.dmg)，32,867,327 字节，SHA-256 `53ebe92a162ddab3b8034969f2154c3703915f00be4bf3e6ec12c5f5d2dc8dfc` |
| 校验文件 | [NotchGauge-v1.2.0-adhoc.dmg.sha256](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.2.0/NotchGauge-v1.2.0-adhoc.dmg.sha256)，94 字节，SHA-256 `ff2eb2a4cef97efb807e3cff3c3dd887f372b9d96eee3904328dfc4dc9bfcb75` |
| 更新清单 | [appcast.xml](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.2.0/appcast.xml)，1,335 字节，SHA-256 `33bb87313336045fc018818bc77c7261f85917f115a9197dd5d30cb2f1207262` |
| 验证 | [PR #13](https://github.com/ZEH-Denia/NotchGauge/pull/13) · [PR CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/50573778586) · [main CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/50574379747)。主分支首次运行时 Devin 临时数据库出现 I/O 错误，单测及 CI 原样复跑通过。Swift 1,074 项中跳过 16 项、失败 0 项，另有 44 项合约测试通过。正式包隔离启动，草稿与公开回下载逐字节一致，Sparkle 清单与 DMG 通过 EdDSA 验签。 |
| 签名与更新 | 临时签名，未公证，无 Staple 票据。测试机未启用 Gatekeeper 强制评估。Sparkle 390 检出 391，391 已是最新。 |
| 兼容性 | macOS 14 起，arm64 和 x86_64。原生液态玻璃需要 macOS 26 或更新版本。回滚至 [1.1.11](#notchgauge-1111)。 |

### NotchGauge 1.1.11

| 项目 | 发布证据 |
|---|---|
| 版本 | [GitHub Release](https://github.com/ZEH-Denia/NotchGauge/releases/tag/v1.1.11)，标签 `v1.1.11`，内部 390，[源码提交](https://github.com/ZEH-Denia/NotchGauge/commit/8168fc82bf633ba9f57e72fd8009f4e01378fa81) `8168fc82bf633ba9f57e72fd8009f4e01378fa81`，2026-12-19 18:36（北京时间）发布。 |
| 改动 | 菜单栏暂停隐藏和恢复、按项搜索设置、任务与预测详情、Swift 状态刷新和隐藏窗口渲染优化。 |
| 安装包 | [NotchGauge-v1.1.11-adhoc.dmg](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.11/NotchGauge-v1.1.11-adhoc.dmg)，32,774,378 字节，SHA-256 `91f723bfa6ba788cb1ec47b2705159f66cc93946cd8999a86d4354ae3a78072d` |
| 校验文件 | [NotchGauge-v1.1.11-adhoc.dmg.sha256](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.11/NotchGauge-v1.1.11-adhoc.dmg.sha256)，95 字节，SHA-256 `855bc0262cc0431dcbc1f0b542e6e4bba3ed15793f0f8559f12b8cd64aab74d9` |
| 更新清单 | [appcast.xml](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.11/appcast.xml)，1,340 字节，SHA-256 `234cfe15d462758ff835335a35465aca20e618cabd7aec6b3a6877e78ce6d426` |
| 验证 | 本机 1,055 项通过、14 项按条件跳过、0 失败。另有 44 项原生问题合约用例通过。[PR #12](https://github.com/ZEH-Denia/NotchGauge/pull/12) · [PR CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/50475533505) · [主线 CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/50476060691) · [主线隐私检查](https://github.com/ZEH-Denia/NotchGauge/actions/runs/50476060678)。 |
| 签名和渠道 | 临时签名，未公证，无 Staple 票据。测试机未启用 Gatekeeper 强制评估，不能据此确认默认安全策略下的首次打开。正式包已隔离启动，草稿与公开回下载均与原件一致。Sparkle 清单和 DMG 均通过 EdDSA 验签，385 检出 390，390 已是最新。未在用户环境试装或执行无人值守替换。 |
| 兼容性 | macOS 14 起，arm64 和 x86_64。菜单栏管理需要 macOS 27 或更新版本，可见位置受系统空间限制。回滚至 [1.1.7](#notchgauge-117)。 |

### NotchGauge 1.1.7

| 项目 | 发布证据 |
|---|---|
| 版本 | [GitHub Release](https://github.com/ZEH-Denia/NotchGauge/releases/tag/v1.1.7)，标签 `v1.1.7`，内部 385，[源码提交](https://github.com/ZEH-Denia/NotchGauge/commit/e4bd542afc13f7bfa2b2d6925751d6c0e312bf80) `e4bd542afc13f7bfa2b2d6925751d6c0e312bf80`，2026-12-14 21:43（北京时间）发布。 |
| 改动 | Magpie 与 DSH 独立启停和切换。支持 DSH 本机平台登录，按币种合计普通与赠送余额，任务页左上角显示所选官方余额。Magpie 不做预测。 |
| 资产 | [Universal DMG](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.7/NotchGauge-v1.1.7-adhoc.dmg)，31,972,943 字节，SHA-256 `143162ae90624ee474baad42e1f38e09774d88754c71a5e2def433d46cdf2010` · [校验文件](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.7/NotchGauge-v1.1.7-adhoc.dmg.sha256) · [更新清单](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.7/appcast.xml) |
| 验证 | 本机 Swift 测试 1,053 项，14 项按条件跳过、零失败。接口路径调整后 4 项定向复测通过。修正 Xcode 媒体框架输出后，签名和无签名构建均通过。[PR CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/49296331884)、[主分支 CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/49297846206) 和 [隐私检查](https://github.com/ZEH-Denia/NotchGauge/actions/runs/49297845953) 通过。 |
| 产物 | 核查 100 个包内文件和 10 个 Mach-O 文件。草稿及公开下载的三份资产与本地原件一致。公开下载已安装，保留 1.1.6 回滚副本。 |
| 签名与更新 | 临时签名，无 Apple 公证。Sparkle 清单和 DMG 通过 EdDSA 验签。隔离客户端 384 检出 385，385 提示已是最新版本。未实测无人值守替换。 |
| 兼容性 | macOS 14 或更新版本，arm64 和 x86_64。菜单栏快捷入口管理需要 macOS 27 或更新版本。回滚至 [1.1.6](#notchgauge-116)。 |

### NotchGauge 1.1.6

| 项目 | 发布证据 |
|---|---|
| 版本 | [GitHub Release](https://github.com/ZEH-Denia/NotchGauge/releases/tag/v1.1.6)，标签 `v1.1.6`，内部 384，[源码提交](https://github.com/ZEH-Denia/NotchGauge/commit/48d7fcede25fe965602a525ed4c6275f82b9a2ad) `48d7fcede25fe965602a525ed4c6275f82b9a2ad` |
| 改动 | 支持项目分组、置顶、按需保存的本机完成记录、来源选择、勿扰和快捷键。额度卡片显示当日观测用量、预算及趋势。Magpie 只展示实读数据。优化页面过渡和来源切换开销。 |
| 资产 | [Universal DMG](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.6/NotchGauge-v1.1.6-adhoc.dmg)，32,268,256 字节，SHA-256 `ca663bc15f7e26a99bec627bc4225d5d8155c69641533ec891912b707c722d2d` · [校验文件](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.6/NotchGauge-v1.1.6-adhoc.dmg.sha256)，94 字节，SHA-256 `ff99fbdd0db77d4738d421e713d404fae3d198dcb69f39313eef6144438e3864` · [签名 appcast](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.6/appcast.xml)，1,335 字节，SHA-256 `a1a697b0e376abe35fc3c84c80e12b56f5710a6be1e122886b8e7387ed5a319d` |
| 验证 | 本机 Swift 测试共 1,050 项，13 项按条件跳过、零失败。存储名称复用后另行复测 10 项通过。[发布 PR CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/48927130477)、[发布提交 CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/48927795887)及[主分支隐私检查](https://github.com/ZEH-Denia/NotchGauge/actions/runs/48927795875)通过。签名应用在隔离配置下实际启动，草稿及公开下载均与本地原件逐字节一致。已在本机安装公开包并核对运行路径和核心框架。 |
| 安装包隐私 | 核查 100 个包内文件与 10 个 Mach-O 文件，包含凭据模式、本机路径、开发产物、图片元数据和动态依赖。 |
| 兼容性 | macOS 14 或更新版本，arm64 与 x86_64。菜单栏快捷键功能需要 macOS 27 或更新版本。 |
| 签名与更新 | 临时签名，DMG 无 Apple 公证票据。GitHub Latest 与 Sparkle 同步发布，清单与 DMG 通过 EdDSA 验签。隔离客户端 357、361、362 均发现 384，384 显示已是最新版本。回滚至 [1.1.5](#notchgauge-115) 可使用已封存的 `v1.1.5`。 |

### NotchGauge 1.1.5

| 项目 | 发布证据 |
|---|---|
| 版本 | [GitHub Release](https://github.com/ZEH-Denia/NotchGauge/releases/tag/v1.1.5)，标签 `v1.1.5`，内部 362，源码提交 `5d7fa57c882a55887e7ff83d25c1506913586c76` |
| 改动 | 菜单栏快捷键按需启动目标并等待图标，必要时在后台临时显示和收回。中断和失败的轮次从灵动岛隐藏，新轮次开始后重新显示。 |
| 资产 | [Universal DMG](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.5/NotchGauge-v1.1.5-adhoc.dmg)，30,830,084 字节，SHA-256 `282b7583b129ff58505a51107f943baf73429b759c4463cd4cf4723210bf41e5` · [校验文件](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.5/NotchGauge-v1.1.5-adhoc.dmg.sha256)，94 字节，SHA-256 `32644177d718e1cc8bfcc2e41d9af7fd337b3e5503378f3bf1e540f2dfd5bd2d` · [签名 appcast](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.5/appcast.xml)，1,335 字节，SHA-256 `e00d3d082a3df8febd156f8c2b8fe0aa880139a240cc289619e3b57bba574fef` |
| 验证 | 本机 999 项 Swift 测试中 13 项按条件跳过、零失败。[发布 PR CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/48783242467)、[发布提交 CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/48784353999)及[主分支隐私检查](https://github.com/ZEH-Denia/NotchGauge/actions/runs/48784354098)通过。隔离配置启动并加载核心框架，草稿与公开资产均与已核验本地原件逐字节一致。 |
| 安装包隐私 | 检查 100 个包内文件与 10 个 Mach-O，覆盖开发产物、本机路径、动态依赖和图片元数据。 |
| 兼容性 | macOS 14 或更新版本，arm64 与 x86_64。菜单栏快捷键功能需要 macOS 27 或更新版本。 |
| 签名与更新 | 临时签名，DMG 无 Apple 公证票据。GitHub Latest 与 Sparkle 同步上线。清单与 DMG 通过 EdDSA 验签，隔离客户端 357 和 361 均发现 362，362 确认为最新。回滚入口为 `v1.1.4`。 |

### NotchGauge 1.1.4

| 项目 | 发布证据 |
|---|---|
| 版本 | [GitHub Release](https://github.com/ZEH-Denia/NotchGauge/releases/tag/v1.1.4)，标签 `v1.1.4`，内部 357，源码提交 `4a670e3d654c1c44da7b4bc13951b64631805ddb` |
| 改动 | 灵动岛展开、收回和中途反向时，外框与内容裁剪共用过渡几何。保留展开速度、内容淡入淡出及系统的辅助功能偏好。开发版交互已由用户验收。 |
| 资产 | [Universal DMG](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.4/NotchGauge-v1.1.4-adhoc.dmg)，30,782,585 字节，SHA-256 `60699554c528d0d66a1a6bb4a7a15da9c611ea0a9a525a475aa5c284191b318e` · [校验文件](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.4/NotchGauge-v1.1.4-adhoc.dmg.sha256)，94 字节，SHA-256 `54cc5d7ed1b26ea572048fa7ef37be29ea70aba99bf59e65608dc3115f8f4d8a` · [签名 appcast](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.4/appcast.xml)，1,335 字节，SHA-256 `df97cb588eb860be31692897baffdd35dca9fa95a09f8dde9d7a8eb194a2d307` |
| 验证 | 988 项 Swift 测试中 14 项按条件跳过，零失败。本地化检查、44 项原生问答契约、[发布 PR CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/47820112510)、[发布提交 CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/47821144153)和[主分支隐私检查](https://github.com/ZEH-Denia/NotchGauge/actions/runs/47821144190)通过。公开资产、草稿回下载及本地原件逐字节一致。正式包在隔离配置中完成解压启动和核心框架加载验证。 |
| 安装包隐私 | 对正式签名 DMG 扫描了 100 个包内文件条目。附加检查涵盖开发产物、本机路径、Mach-O 依赖和图片元数据，未发现凭据、个人数据或本机开发文件。 |
| 兼容性 | macOS 14 或更新版本，arm64 与 x86_64。菜单栏快捷键功能需要 macOS 27 或更新版本。 |
| 签名与更新 | 临时签名，DMG 无 Apple 公证票据。GitHub Latest 与 Sparkle 同步上线，清单与 DMG 通过 EdDSA 验签。隔离客户端 356 发现 357，357 确认为最新。回滚入口为 `v1.1.3`。 |

### NotchGauge 1.1.3

| 项目 | 发布证据 |
|---|---|
| 版本 | [GitHub Release](https://github.com/ZEH-Denia/NotchGauge/releases/tag/v1.1.3)，标签 `v1.1.3`，内部 356，源码提交 `84fce8155dc7d4f423053c7d6d267c787f25b4a0` |
| 改动 | 未授权时，菜单栏快捷键会显示沿用原有排版的非模态权限提示。设置页和快捷键共用后台授权流程。 |
| 资产 | [Universal DMG](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.3/NotchGauge-v1.1.3-adhoc.dmg)，30,815,170 字节，SHA-256 `f2f35e8f68c7473d881d2915c301d51218b6c58c2bb1abcc147dcb5bc357a58c` · [校验文件](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.3/NotchGauge-v1.1.3-adhoc.dmg.sha256)，94 字节，SHA-256 `59f8efc9f091e407a9fcb494ad34ce383b32e9ad623c4658eaf70679db284e04` · [签名 appcast](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.3/appcast.xml)，1,335 字节，SHA-256 `82f93b5d9038d57eef636b51ec7793705cbb8690c8a5885b88710091b6110ffa` |
| 验证 | 987 项 Swift 测试中 13 项按条件跳过、零失败。本地化检查、44 项原生问答契约、[发布 PR CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/47642538368)及[发布提交 CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/47643209107)通过。公开资产与本地原件逐字节一致。本机已从正式 DMG 更新至 1.1.3 并启动。 |
| 兼容性 | macOS 14 或更新版本，arm64 与 x86_64。菜单栏快捷键功能需要 macOS 27 或更新版本。 |
| 签名与更新 | 临时签名，`stapler validate` 确认 DMG 无 Apple 公证票据。本机 Gatekeeper 评估关闭。GitHub Latest 和 Sparkle 同步上线，清单与 DMG 通过 EdDSA 验签。隔离客户端 355 发现 356，356 显示已是最新。 |

### NotchGauge 1.1.2

| 项目 | 发布证据 |
|---|---|
| 版本 | [GitHub Release](https://github.com/ZEH-Denia/NotchGauge/releases/tag/v1.1.2)，标签 `v1.1.2`，内部 355，源码提交 `1062a0c08f1a8ff9db76d3af2c0ef80a4ceb12a7` |
| 资产 | [Universal DMG](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.2/NotchGauge-v1.1.2-adhoc.dmg)，30,747,953 字节，SHA-256 `72d32e829bcaef8f4319672ac34a15be0c9fe983eb1841890cc65b92b6ab432e` · [校验文件](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.2/NotchGauge-v1.1.2-adhoc.dmg.sha256)，94 字节，SHA-256 `0008cfa837dfd547ffcf4f9ade6906b93433724b8e8c559016011a5b7c26fc6d` · [签名 appcast](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.2/appcast.xml)，1,335 字节，SHA-256 `de1f8f71274074b1f550bc1f97d9256605f8a47bc7e8d9652e68eaf2f4bd4ba0` |
| 验证 | 31 项定向测试及本地化检查通过。[发布 PR CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/47637772082) 与[发布提交 CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/47639119386) 均通过。公开资产与本地原件逐字节一致。 |
| 兼容性 | macOS 14 或更新版本，arm64 与 x86_64，沿用原 App 与 Widget 分发身份。 |
| 签名与更新 | 采用临时签名，无 Apple 公证票据。GitHub Latest 和 Sparkle 同步上线，清单与 DMG 通过 EdDSA 验签。隔离客户端 353、354 选中 355，355 显示已是最新。 |

### NotchGauge 1.1.1

| 项目 | 发布证据 |
|---|---|
| 版本 | [GitHub Release](https://github.com/ZEH-Denia/NotchGauge/releases/tag/v1.1.1)，标签 `v1.1.1`，内部 353，源码提交 `e671a2ef30a26a65c1e9d78bf8be2534a2545cdb` |
| 资产 | [Universal DMG](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.1/NotchGauge-v1.1.1-adhoc.dmg)，30,739,839 字节，SHA-256 `74e392af1dc744087f0e73c36b201caefd3541e00f6240624aec26d2e40de552`。[校验信息](README.zh-CN.md#安装) · [校验文件](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.1/NotchGauge-v1.1.1-adhoc.dmg.sha256)，94 字节，SHA-256 `64ac2985b0010d72eebdb95716526aee1e239e0b4c35f30634908b62611b8e28` · [签名 appcast](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.1/appcast.xml)，1,335 字节，SHA-256 `4349400fa1a2341df4e96af926d5eae7250beee92e71667b1cc660d7259f9ae7` |
| 验证 | 16 项菜单栏定向测试通过。[发布 PR CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/47609832798) 和[发布提交 CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/47610294822) 通过。公开下载的三个资产与本地原件逐字节一致。 |
| 兼容性 | macOS 14 或更新版本，arm64 与 x86_64。菜单栏管理要求 macOS 27 或更新版本。 |
| 签名与更新 | 用户批准本版使用临时签名，无 Apple 公证票据。GitHub 与 Sparkle 同步发布，清单和 DMG 均通过 EdDSA 验签。隔离客户端 352 查询选中 353，353 显示已是最新。 |

### NotchGauge 1.1.0

| 项目 | 发布证据 |
|---|---|
| 版本 | [GitHub Release](https://github.com/ZEH-Denia/NotchGauge/releases/tag/v1.1.0)，标签 `v1.1.0`，内部 352，源码提交 `47ecb84ddd5dc268b638cc13c2be6447ae168963` |
| 资产 | [Universal DMG](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.0/NotchGauge-v1.1.0-adhoc.dmg)，30,732,958 字节，SHA-256 `041a465d9855be6fb2ddffa41cd9a0c370470794ae6cbdfedb8739b6dd8bd2d4`。[校验文件](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.0/NotchGauge-v1.1.0-adhoc.dmg.sha256)，94 字节，SHA-256 `2038d101e99f926003a3062cf434ef943bc78bf08be98b8bf751abbb0450789b` |
| 验证 | 963 项 Swift 测试通过，13 项按条件跳过。44 项原生问答契约测试通过。[发布 PR CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/47605809203) 和[发布提交 CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/47606401707) 均通过。公开 DMG 和校验文件回下载后与本地原件逐字节一致。 |
| 兼容性 | macOS 14 或更新版本，arm64 与 x86_64。已核验 App、Widget、内嵌二进制签名及媒体适配器读取，并在 Apple 芯片 Mac 上完成隔离启动。 |
| 签名与更新 | 临时签名，无 Apple 公证票据。按用户授权于 2026-12-06 12:31（北京时间）发布[签名 Sparkle 清单](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.1.0/appcast.xml)，1,335 字节，SHA-256 `80fbe0a7070aaf62b2121d4ca9f50f2e61f046e09aced369104fe3a69168afd5`。公开 Latest 与标签入口回下载字节一致，清单及 DMG 通过 EdDSA 验签。隔离客户端 351 发现 352，352 显示已是最新。1.0.2 Build 2 或更早版本通过 GitHub 手动升级。[安装说明](README.zh-CN.md#安装) |

### NotchGauge 1.0.2 Build 2

| 项目 | 发布证据 |
|---|---|
| 版本 | [GitHub Release](https://github.com/ZEH-Denia/NotchGauge/releases/tag/v1.0.2-build.2)，标签 `v1.0.2-build.2`，源码提交 `c8d6afc9c692d587779a117b9e626bbc174e3ba2` |
| 资产 | [Universal DMG](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.0.2-build.2/NotchGauge-v1.0.2-build.2-adhoc.dmg)，32,136,806 字节，SHA-256 `ea6ebed80ee5b868e386579343c634c6107e552e72be89e7c8cc49d9cf4f45e0`。[校验文件](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.0.2-build.2/NotchGauge-v1.0.2-build.2-adhoc.dmg.sha256) |
| 验证 | 955 项 Swift 测试通过，13 项按条件跳过。[发布 PR CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/47595546931) 和[发布提交 CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/47596017698) 通过。公开 DMG 和校验文件回下载与上传原件一致。 |
| 兼容性 | macOS 14 或更新版本，arm64 与 x86_64。已核验包内版本、签名和媒体适配器读取，并在 Apple 芯片 Mac 上完成隔离启动。macOS 26 及以上的实际前景色切换待视觉验收。 |
| 签名 | 临时签名，无 Apple 公证票据。通过 GitHub Releases 获取更新。[安装说明](README.zh-CN.md#安装) |

### NotchGauge 1.0.2 Build 1

| 项目 | 发布证据 |
|---|---|
| 版本 | [GitHub Release](https://github.com/ZEH-Denia/NotchGauge/releases/tag/v1.0.2)，标签 `v1.0.2`，源码提交 `87c89339919c4afd4020f1e903bda5229ef1234c` |
| 资产 | [Universal DMG](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.0.2/NotchGauge-v1.0.2-build.1-adhoc.dmg)，33,029,054 字节，SHA-256 `16866788c95a75e30a335f48ed1636a0bfd0eaf870df25a681d72cf0ddc6810e`。[校验文件](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.0.2/NotchGauge-v1.0.2-build.1-adhoc.dmg.sha256) |
| 验证 | 89 项本地定向 Swift 测试、44 项原生问答契约和本地化检查通过。完整 Swift 测试 953 项通过、14 项按条件跳过。[发布 PR CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/47534263938)及[发布提交 CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/47534994028)通过。公开 DMG 和校验文件回下载与本地原件一致 |
| 兼容性 | macOS 14 或更新版本，arm64 与 x86_64。已核验双架构、挂载签名和媒体适配器读取，并在 Apple 芯片 Mac 上完成隔离启动 |
| 签名 | 临时签名，无 Apple 公证票据。通过 GitHub Releases 获取更新。[安装说明](README.zh-CN.md#安装) |

### NotchGauge 1.0.1 Build 1

| 项目 | 发布证据 |
|---|---|
| 版本 | [GitHub Latest](https://github.com/ZEH-Denia/NotchGauge/releases/tag/v1.0.1)，标签 `v1.0.1`，源码提交 `b81a0c1b59d3a2005a58ff10f88d8207757322f4` |
| 资产 | [Universal DMG](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.0.1/NotchGauge-v1.0.1-build.1-adhoc.dmg)，32,936,242 字节，SHA-256 `a6e1557bc1efeac37514d9a7b8ff3e86f3819e8e365627895668da104842005c`。[校验文件](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.0.1/NotchGauge-v1.0.1-build.1-adhoc.dmg.sha256) |
| 验证 | 953 项 Swift 测试通过，13 项按条件跳过。44 项原生问答契约、本地化检查、[发布 PR CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/47530026315)及[发布提交 CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/47530728580)通过。公开 DMG 与校验文件回下载逐字节一致 |
| 兼容性 | macOS 14 或更新版本，arm64 与 x86_64。已核验双架构、挂载签名和媒体适配器读取，并在 Apple 芯片 Mac 上完成隔离启动 |
| 签名 | 临时签名，无 Apple 公证票据。[安装说明](README.zh-CN.md#安装) |

### NotchGauge 1.0.0 Build 1

| 项目 | 发布证据 |
|---|---|
| 版本 | [GitHub Latest](https://github.com/ZEH-Denia/NotchGauge/releases/tag/v1.0.0)，标签 `v1.0.0`，源码提交 `4c3e6dded9d77c0096b09446a03baedc3b6f6746` |
| 资产 | [Universal DMG](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.0.0/NotchGauge-v1.0.0-build.1-adhoc.dmg)，33,191,874 字节，SHA-256 `19742ff47523086054d82d785a6fec9c741eb08f6e583915f33f7a1b920645e5`。[校验文件](https://github.com/ZEH-Denia/NotchGauge/releases/download/v1.0.0/NotchGauge-v1.0.0-build.1-adhoc.dmg.sha256) |
| 验证 | 948 项 Swift 测试通过，13 项按条件跳过。44 项原生问答契约、本地化检查及[候选源码 CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/47513593622)通过。发布提交仅增加中英文 README 的安装说明。[主分支发布提交 CI](https://github.com/ZEH-Denia/NotchGauge/actions/runs/47514255652) |
| 兼容性 | macOS 14 或更新版本，arm64 和 x86_64。验证了挂载、媒体适配器和 Apple 芯片隔离启动。公开 DMG 与校验文件的回下载均与本地原件一致 |
| 签名 | 按维护者确认使用临时签名，无 Apple 公证票据。首次启动放行步骤见[安装说明](README.zh-CN.md#安装) |

### macOS 0.9.9 Build 2

| 项目 | 发布证据 |
|---|---|
| 版本 | [0.9.9 Build 2](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.2)，内部 284，2026-11-28 发布（UTC） |
| 源码 | `v0.9.9-build.2`，提交 `90193c8581f1d4ca8e84d6c39089c1daec239736`，[发布 PR](https://github.com/Duoasa/QuotaView/pull/161)。324 个冻结构建输入均与标签一致。合并提交 `30c1a7ce55fc23354392500330feeb21f1919f5f` 的 [main CI](https://github.com/Duoasa/QuotaView/actions/runs/46126079874) 通过 |
| 资产 | [QuotaView-v0.9.9-build.2.zip](https://github.com/Duoasa/QuotaView/releases/download/v0.9.9-build.2/QuotaView-v0.9.9-build.2.zip)，34,538,949 字节，SHA-256 `4d97029ec21d65e51da4d5b68101b6c1558ad3dc9058b5841aeaa0b7ab9dc8e9`，公开回下载逐字节一致 |
| 验证 | XCTest 899 项，888 项通过，11 项按条件跳过，0 项失败。44 项问答契约通过。[PR CI](https://github.com/Duoasa/QuotaView/actions/runs/46124470892) |
| 兼容性 | macOS 14+。App、Widget、Core、Hook 和 Sparkle 均包含 Intel 与 Apple 芯片架构。解压包隔离启动 15 秒，已核对实际加载路径 |
| 签名与公证 | Developer ID Application: Chenchen Xu (BUUH229D5Q)。Apple Accepted，公证 ID `7ee99f51-435b-4a66-8f22-ed52d2fb185f`。公开包通过签名、Staple、Gatekeeper 和 EdDSA 检查 |
| 更新渠道 | GitHub 与 [Sparkle](https://duoasa.github.io/QuotaView/appcast.xml) 已发布。更新序列为 284 / 281 / 238。正式 Build 1 的 Sparkle 查询选中 284，Build 2 查询返回已是最新版。两次查询均使用隔离副本 |
| 更新源验证 | 线上 Feed 与其指向的 ZIP 均通过 Build 1 和 Build 2 的内置公钥验签。Feed SHA-256 `b84c8eb142185740c622852742d1a7d30408d112e8c56c2f3ea2ebbb3f84dede`，[Pages 部署](https://github.com/Duoasa/QuotaView/actions/runs/46126640555)，提交 `13338bc6ccdefed75f94a13f2d8c5461ffd1f0ce` |
| ZIP EdDSA | `BSZnhcganMEhJByY3j+j8l7jACmcavTOAnnz+uGtU0lT5bIQR5GBrQBWW5G0xIDEpZArCX34wCAWfvwH993RDw==` |
| 回滚 | [0.9.9 Build 1](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.1)，内部 281，标签 `v0.9.9-build.1`，发布提交 `b0afb04f4cdb4b6621f6c962a68ce9afd2f9983f`。原 ZIP 已再次回下载核对 |

### macOS 0.9.9 Build 1

| 项目 | 发布证据 |
|---|---|
| 版本 | 0.9.9 Build 1（内部 281），[GitHub Stable Release](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.9-build.1) |
| 源码 | `v0.9.9-build.1`，发布提交 `b0afb04f4cdb4b6621f6c962a68ce9afd2f9983f`，[PR #158](https://github.com/Duoasa/QuotaView/pull/158)；322 个冻结构建输入已核对 |
| 资产 | [QuotaView-v0.9.9-build.1.zip](https://github.com/Duoasa/QuotaView/releases/download/v0.9.9-build.1/QuotaView-v0.9.9-build.1.zip)，34,493,734 字节，SHA-256 `694a215b967a5f065855e8cddb5f545260cbb4636cfeaec7a72e584ce861fdb0`；公开回下载逐字节一致 |
| 兼容性 | macOS 14+，App、Widget、Core、Hook、Sparkle 均为 arm64 和 x86_64。隔离启动 15 秒并核对解压包的动态库路径 |
| 签名与公证 | Developer ID Application: Chenchen Xu (BUUH229D5Q)；Apple Accepted，公证 ID `667f8f4d-99ba-4d8a-8e0c-cb42819a4d89`。本地与回下载包的签名、公证票据和 Gatekeeper 检查通过 |
| 验证 | 隔离 XCTest 共 896 项，跳过 11，失败 0；44 项问答契约通过。[PR CI](https://github.com/Duoasa/QuotaView/actions/runs/46004893009)、[发布 main CI](https://github.com/Duoasa/QuotaView/actions/runs/46005533474) 通过 |
| 自动更新 | [线上签名 appcast](https://duoasa.github.io/QuotaView/appcast.xml)，序列 281 / 238 / 189。ZIP 和线上 Feed 均通过 EdDSA 验签。[Pages 部署](https://github.com/Duoasa/QuotaView/actions/runs/46006673608)，提交 `cbf59fd7da2a097f80ae4cdf3ceb713dfc7ff410` |
| Feed SHA-256 | `3e5546310a13ec2912f0d77b0b8f0118881e54d7380373f1565c477b69396c7a` |
| ZIP EdDSA | `u3uwreHrH73szHrmqaCZKQimAW2i7nR0bRzH+BKqRKKqwmMwKRbgDrccgurEYxSuvjOBqEpDCMKECQ4WUYZlCw==` |
| 回滚 | [0.9.7 Build 1](https://github.com/Duoasa/QuotaView/releases/tag/v0.9.7-build.1)，内部 238，标签 `v0.9.7-build.1`。本次再次回下载并核对原 ZIP 的 SHA-256 |

### macOS 0.9.7 Build 1


发布标签 `v0.9.7-build.1`，提交 `8109feb4dffaf6087692aa77e8ff412adcc7892e`，ZIP 的 SHA-256 为 `8d16a373952774a9b205b24b5c460e167d22c9f4c57ee0adfbce94d04988cb91`。发布时已核验公证、Universal 架构、解压启动与公开下载。[完整发布证据](docs/archive/2026-11-26/VERSION_HISTORY.md#macos-097-build-1)

<a id="macos-093-build-1上一-macos-稳定版--回滚基线"></a>

### macOS 0.9.3 Build 1（历史版本）

发布标签 `v0.9.3-build.1`，提交 `f0ee1ceb4372ba1b4a9e1df3b38f842a17d37985`。作为 0.9.7 的回滚版本，其公开 ZIP 已回下载并核对原始摘要。[回滚版本证据](docs/archive/2026-11-26/VERSION_HISTORY.md#macos-093-build-1上一-macos-稳定版--回滚基线)

### Windows 0.8.3-win.13

Windows 版本沿用独立渠道。归档保存其发布资产、签名及当时的 Windows CI 记录。[Windows 发布证据](docs/archive/2026-11-26/VERSION_HISTORY.md#windows-083-win13)

## 历史规格引用

- <a id="041-build-1"></a>[0.4.1 Build 1](docs/archive/2026-11-26/VERSION_HISTORY.md#041-build-1)
- <a id="037-build-1"></a>[0.3.7 Build 1](docs/archive/2026-11-26/VERSION_HISTORY.md#037-build-1)
- <a id="036-build-2"></a>[0.3.6 Build 2](docs/archive/2026-11-26/VERSION_HISTORY.md#036-build-2)
- <a id="035-build-5"></a>[0.3.5 Build 5](docs/archive/2026-11-26/VERSION_HISTORY.md#035-build-5)
- <a id="032-build-1-preview-1"></a>[0.3.2 Build 1 Preview 1](docs/archive/2026-11-26/VERSION_HISTORY.md#032-build-1-preview-1)
- <a id="031-build-2"></a>[0.3.1 Build 2](docs/archive/2026-11-26/VERSION_HISTORY.md#031-build-2)
