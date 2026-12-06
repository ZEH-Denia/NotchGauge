<p align="center"><img src="Resources/NotchGauge-Icon.png" width="128" height="128" alt="NotchGauge 应用图标"></p>

# NotchGauge 岛尺

[English](README.md) · [下载](https://github.com/ZEH-Denia/NotchGauge/releases) · [GPL-3.0-only](LICENSE)

NotchGauge 是 macOS 上的 AI 任务与用量灵动岛。你可以在同一个面板查看 Agent 任务、剩余额度和重置时间，也可以查看媒体和系统状态。

NotchGauge 由 ZEH-Denia 独立维护，基于 [Duoasa 的 QuotaView](https://github.com/Duoasa/QuotaView) 二次开发。上游基线为 [QuotaView 0.9.9 Build 3](https://github.com/Duoasa/QuotaView/commit/7c54abd0ed511dd7f39c1738db631b3c760ad303)。

## 功能

- 查看 Agent 的当前任务、剩余额度和重置时间。可用数据取决于本机连接和对应 Agent。
- 在灵动岛控制媒体，并查看音量、屏幕亮度、键盘背光变化。发行包内置 MediaRemoteAdapter，提供曲目信息和播放控制。
- 在灵动岛或设置中隐藏、恢复和调整菜单栏图标顺序。菜单栏管理需要 macOS 27 或更新版本。

## 安装

从 [GitHub Releases](https://github.com/ZEH-Denia/NotchGauge/releases) 下载 Universal DMG 和 SHA-256 校验文件。打开 DMG，把 NotchGauge 拖到「应用程序」。

当前 Universal DMG 使用临时签名，未经过 Apple 公证。如果首次打开时提示「无法验证开发者」或「Apple 无法检查是否包含恶意软件」，先确认 DMG 来自本仓库，且 SHA-256 与发布页提供的校验值一致，再按以下步骤操作。

1. 在「应用程序」中尝试打开 NotchGauge，关闭拦截提示。
2. 打开「系统设置 → 隐私与安全性」，滚动到「安全性」，在 NotchGauge 旁点击「仍要打开」。
3. 再次弹出提示时点「打开」，按系统提示验证身份。

此操作为 NotchGauge 添加单独例外。[Apple 支持](https://support.apple.com/zh-cn/102445)

### 如果 macOS 提示「已损坏，无法打开」

先确认 DMG 来自本仓库，且 SHA-256 与发布页提供的校验值一致。把应用拖到「应用程序」后，在终端运行以下命令。命令会先核验应用签名，成功后再移除 NotchGauge 的下载隔离标记。

```sh
codesign --verify --deep --strict "/Applications/NotchGauge.app" &&
  xattr -dr com.apple.quarantine "/Applications/NotchGauge.app"
```

然后重新打开 NotchGauge。如果校验值或签名验证失败，请重新下载。如果 macOS 明确提示恶意软件，请停止打开。

## 从源码构建

安装带 Swift 6 的 Xcode，在仓库根目录运行以下命令。应用最低支持 macOS 14。

```sh
xcodebuild -project QuotaView.xcodeproj -scheme QuotaView -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath .xcode-derived \
  CODE_SIGNING_ALLOWED=NO build
open .xcode-derived/Build/Products/Debug/NotchGauge.app
```

使用 Swift 6.4 或更新版本运行 `swift test`，执行命令行测试。在「设置」中打开「Agent 接入」连接本机 Agent。启用相关功能时，macOS 可能请求辅助功能权限。

## 打包

安装 [CMake](https://cmake.org/download/) 后，运行 `./scripts/build-app.sh --preview --dmg`。Universal DMG 和 SHA-256 校验文件会生成在 `dist/`。省略 `--dmg` 可生成 ZIP。脚本使用锁定的 [MediaRemoteAdapter v0.9.1](https://github.com/ungive/mediaremote-adapter/tree/v0.9.1) 源码构建适配器，附带 BSD 3-Clause 许可证，并核验包内的 App 和 Widget。

预发布包采用临时签名，尚无 Apple 公证票据。生成公证 DMG 时，设置 `CODESIGN_IDENTITY` 为 Developer ID Application 签名身份、`NOTCHGAUGE_TEAM_ID` 为 Apple 团队 ID、`NOTARY_PROFILE` 为本机 notarytool 配置，再运行 `./scripts/build-app.sh --dmg`。发行版的 Bundle ID 为 `com.zeh.notchgauge`。从 1.0.2 Build 2 或更早版本升级时，需从 GitHub Releases 手动安装一次 1.1.0 或后续正式版。默认仅手动检查。可在「设置」的「关于」中选择每次启动时、每天或每周检查。每天和每周可指定本地时间，每周还可选择星期几。定时检查在应用运行时执行。自动下载并安装默认关闭，可在选择自动检查频率后单独开启。

预览包与正式更新通道隔离。制作临时签名的正式 DMG 使用 `./scripts/build-app.sh --adhoc --dmg`。发布者在保存了 NotchGauge 更新密钥的 Mac 上运行 `swift package resolve` 和 `./scripts/generate-appcast.sh dist v1.1.0`，将示例标签替换为当前标签。获准通过应用内渠道分发的版本，在完成所需签名和公证检查后，将 `appcast.xml`、对应的原名安装包和校验文件上传至同一 GitHub Release。清单优先选用 DMG，只有 ZIP 时使用 ZIP。

## 上游与许可证

上游作品版权归 Duoasa 所有（© 2026）。NotchGauge 延续 [GNU 通用公共许可证第 3 版（仅限此版本）](LICENSE)。历史 [MIT 授权声明](LICENSES/MIT.txt)、单独标记的组件及素材沿用各自的条款。

截至 2026-12-05，二次开发包括 NotchGauge 名称及图标、菜单栏管理、Agent 额度接入扩展，以及灵动岛媒体控制和系统状态显示。
