# QuotaView 发布与回滚规则

仅在版本身份、打包、签名、公证、发布、自动更新准入或撤回任务中读取。
发布以用户授权的正式版本为单位，标签和已发布资产保持可核验。
已有会话授权在同一范围内继续有效；规则本身不授权任何发布或凭据操作。
准备和只读核验可以持续完成，需要授权的操作以当前会话及工具权限为准。

发布事实：[版本历史](../../VERSION_HISTORY.md#当前最新版本)。
开发最新版及待验收项：[Handoff](../../HANDOFF.md)。
产物检查：[验证规则](VALIDATION.md#发布与产物)。

## 开发与发布边界

2026-10-05 用户最新要求：后续常规开发复用既有开发版，以源码迭代、代码
审查和轻量检查推进，不自动执行 Universal / Distribution 产物构建、
打包、Developer ID 签名、公证或安装替换。确定发布版本并取得对应授权后，
才执行完整构建、打包、签名及发布检查。正式版的 GitHub 和应用内更新
发布按下方规则同步交付。

源码修改不会自动更新已经运行的包。用户明确请求运行新 Swift 改动或查看
其实际运行效果时，按该次运行授权执行所需的最小增量开发编译与运行，
复用现有开发环境和身份，不重复正式包装链。当前源码、当前运行包与正式
发布产物分别记录，不能把源码修改描述成已安装或已发布。

此规则不取消既有 CI 或源码合入 `main` 的门禁；获准推送与合并时仍按
[CI 与源码合入 main](VALIDATION.md#ci-与源码合入-main)核对对应提交的
必需检查和实际 `main` 的 CI。用户数据、开发身份、不可变发布资产和回滚
约束继续生效。

## 默认更新偏好

从 NotchGauge 1.1.0 起默认手动检查。用户可以在「设置 → 关于」选择每次启动、每天或每周检查，也可以独立开启自动下载与安装。打包脚本验证默认偏好和签名要求。

## 版本身份与文档联动

版本与交接文档必须双向联动，但不得复制整段历史：

- `HANDOFF.md` 顶部必须直接链接
  `VERSION_HISTORY.md#当前最新版本`；
- `VERSION_HISTORY.md` 必须回链 `HANDOFF.md`；
- 每次发布、撤回版本、删除 tag 或改变 GitHub Latest 时，必须在
  `VERSION_HISTORY.md` 记录完整不可变证据，并在 `HANDOFF.md` 更新当前
  版本指针、回滚入口和对当前开发的影响；
- 每次改变当前迭代、规格状态或交付状态时，必须同步更新
  `docs/specs/README.md` 与 `HANDOFF.md`；
- 完整的版本、Build、tag、发布提交、Release URL、资产名、大小、SHA-256、
  签名、公证、验证和替代版本只在 `VERSION_HISTORY.md` 保存；Handoff 只保留
  当前稳定版的最小定位信息和活跃迭代所需的增量事实；
- README 下载链接与 GitHub Release Notes 也必须同时核对；
- GitHub Release Notes 使用单份英文源文，由 GitHub 界面负责翻译，避免
  手写中英文正文被重复显示；
- 删除 Release 后仍在 `VERSION_HISTORY.md` 保留“已撤回”记录，说明原因
  和替代版本，防止后续恢复问题版本；
- 从 NotchGauge 1.1.0 起，产品显示、发行文件名和 Git 标签采用独立的三段式版本号。后续版本使用 1.1.1、1.1.2 等递增版本。Git 标签加 `v` 前缀。
- Sparkle 使用的 `CFBundleVersion` 和 `CURRENT_PROJECT_VERSION` 是机器可读的更新序号，升级三段式版本时仍单调递增。App、Widget 和兼容 `Info.plist` 均需同步。

出现版本信息冲突时：

1. 先以用户当前指令和生产代码中的 `CFBundleShortVersionString` 与 `CFBundleVersion` 为准；
2. 通过 GitHub Release/tag 和最终发布提交核实已经发生的发布事实；
3. 在同一任务内修正 `VERSION_HISTORY.md` 与 `HANDOFF.md`；
4. 不得把计划、候选包或尚未完成的 Release 写成已经发布；
5. 不得把已撤回的 `0.2.0 Build 3` 重新作为开发或下载基线。

### 安装包隐私检查

每份新克隆先执行 `python3 scripts/privacy/guard.py setup`，安装固定版本的 Gitleaks 并启用推送前检查。仅准备打包环境时可用 `python3 scripts/privacy/guard.py install-tool`。GitHub 的 Privacy 工作流检查分支推送、拉取请求和手动触发的 Git 历史。新分支或无法取得前一个提交时，从可达的已审计基线检查后续历史，同时扫描本次提交的完整文件树。截图、视频和发布说明仍需人工复核。

`scripts/build-app.sh --adhoc --dmg` 在最终签名和 SHA-256 生成后扫描 DMG，通过后才移入 `dist/`。`scripts/generate-appcast.sh` 使用原名 DMG 和相邻的 `.dmg.sha256` 文件，在签署更新清单前复查待签副本。缺少校验文件、哈希不符或扫描失败时停止发布。修复后重新构建并重新生成清单。ZIP 沿用原有流程。

正式发布获准后，将 DMG、校验文件和已签名的 `appcast.xml` 上传至同一份草稿。在仓库根目录设置当前标签和实际文件名，按下例回下载草稿。校验依据为本地已通过检查的原始文件，避免只比较同一次下载中的两个文件。

```sh
set -eu
: "${tag:?请先指定本次发布标签}" "${asset:?请先指定本次 DMG 文件名}"
review="$(mktemp -d)"
gh release download "$tag" --dir "$review" --pattern "$asset" --pattern "$asset.sha256" --pattern appcast.xml
cmp "dist/$asset.sha256" "$review/$asset.sha256"
cmp dist/appcast.xml "$review/appcast.xml"
python3 scripts/privacy/guard.py dmg "$review/$asset" --sha256-file "dist/$asset.sha256"
```

全部通过后才可公开草稿。若资产有变，重新核对三份文件。公开后再用独立目录复核公开下载及 Latest 更新清单。

### 应用内自动更新序列准入门禁

2026-12-06，产品所有者授权将 NotchGauge 1.1.0 纳入应用内公开更新，并要求
以后每个获准的正式版本同时发布 GitHub Release 和 Sparkle 更新。正式版的
发布授权覆盖两个渠道，沿用同一版本号、内部更新序号、标签和对应源码提交。
预发布与正式更新渠道隔离。两个渠道的正式资产都就绪后再发布正式版。

2026-12-06，产品所有者指定从 1.1.2 起，后续 NotchGauge 正式更新统一使用临时签名。
正式 DMG 应使用 `./scripts/build-app.sh --adhoc --dmg` 构建。该签名方式无 Apple 公证票据，
下载页需要如实说明。Sparkle 的 EdDSA 签名与校验仍适用于每次发布。

1. 合入通过 CI 的生产代码，对同一份 Universal 正式包执行临时签名，
   核对 App、Widget 的版本和分发身份。
2. 使用最终安装包生成 EdDSA 签名的 `appcast.xml`，验证清单、安装包签名、
   版本、大小与下载链接。工程验证使用的 `appcast-fixture.xml` 只保存在本地。
3. 将正式安装包、SHA-256 校验文件与 `appcast.xml` 上传到同一个 GitHub
   Release 草稿。核对资产后发布为 Latest，使已安装客户端的更新入口与
   GitHub 下载入口一并生效。
4. 从公开地址下载最终安装包、校验文件和 Latest 的更新清单，核对实际字节、
   SHA-256、版本、EdDSA 签名及清单指向。验证适用的升级查询和安装路径，
   在 `HANDOFF.md`、当前规格和 `VERSION_HISTORY.md` 记录结果。
5. 已公开更新的版本如需撤回，由产品所有者另行授权，同步处理 appcast、
   GitHub Release/Latest、`HANDOFF.md` 与 `VERSION_HISTORY.md`。

1.1.0 补录经用户单独授权使用已发布的临时签名 DMG。2026-12-06 将签名清单
追加到 `v1.1.0`，内部更新序号为 352。该版本的 Sparkle 清单及安装包通过
EdDSA 验签。1.1.1 亦经用户单独授权采用临时签名，并按上述流程同步发布。

### 稳定版本封存与回滚基线

每次准备发布新的稳定版、Preview、Beta 或 RC 前，必须先封存当时最新的
稳定版本，作为整个新版本周期的回滚基线。封存必须使用 Git 与已经验证的
发布资产，不在仓库中复制一份容易漂移的源码目录。

封存门禁如下：

1. 确认上一稳定版具有唯一且不可移动的发布 tag，并记录 tag、完整提交
   SHA、Release URL、资产名、大小和 SHA-256；
2. 确认对应资产已经完成该稳定版要求的签名、架构和真实启动验证。
   记录 Apple 公证、Staple 和 Gatekeeper 对该资产的实际状态；
3. 在 `VERSION_HISTORY.md#当前最新版本` 保存完整回滚资产事实，在
   `HANDOFF.md` 保留当前回滚 tag / commit 的最小入口；
4. 新预发布版本不得移动、覆盖或删除该稳定 tag，不得覆盖原 Release 资产；
   修复必须使用新提交、新 Build、唯一 tag 和新资产；
5. Preview、Beta 或 RC 默认不得取代稳定版的 GitHub Latest 与 README 默认
   下载入口，除非用户明确要求改变稳定渠道；
6. 新版本晋升为稳定版后，它才成为下一版本周期的稳定回滚基线；此前的
   基线继续保留在版本历史中，不删除；
7. 回滚时从已封存 tag 或已核验资产恢复，不从开发分支、未提交工作区、
   Prototype 或候选包推断稳定代码。

当前回滚基线不得在本长期规范中硬编码；以
`VERSION_HISTORY.md#当前最新版本` 为唯一事实源。Preview、Beta 或 RC 不得
自动成为稳定回滚基线。
