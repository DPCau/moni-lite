<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/moni-lite-mark-dark.svg">
    <img src="docs/moni-lite-mark-light.svg" width="132" alt="Moni Lite">
  </picture>
</p>

<h1 align="center">Moni Lite</h1>

<p align="center">在 Mac 菜单栏查看 CPU、内存、网速和传感器读数。</p>

<p align="center"><a href="README.en.md">English</a></p>

> **Moni Lite 预览版 · macOS 12+**
>
> [Releases 列表](https://github.com/DPCau/moni-lite/releases) · [源码仓库](https://github.com/DPCau/moni-lite) · [问题反馈](https://github.com/DPCau/moni-lite/issues)
>
> v0.2.0 起支持[应用内更新](#in-app-updates)。预览包为 ad-hoc 签名，未经 Apple 公证。
>
> **v0.2.6（build 8）**：传感器新增每列 26 pt 的「均衡」模式，网速「三位定格」改用 10 pt 系统细体。可下载的版本以 Releases 列表为准。

## 界面预览

![传感器均衡与网速三位定格并排，展示浅色和深色下从 9.9 W 到 100 W 的变化](docs/screenshots/monilite-balanced-speed.png)

上图由实际菜单栏组件离屏绘制，使用示例读数。功率从 9.9 W 变到 10 W、从 99 W 变到 100 W 时，单位和右侧网速的位置保持不变。

![Moni Lite v0.1.0 本地预览包深色模式下的中文设置向导欢迎页](docs/screenshots/monilite-setup-dark-zh.png)

截图来自 v0.1.0 本地预览包（`build/local/MoniLite.app`）的深色模式设置向导；它展示首次设置界面，不是菜单栏实时监控截图。

## 安装与首次手动升级

1. 打开 [Releases 列表](https://github.com/DPCau/moni-lite/releases)，选择已公开的预览版本，将 `MoniLite.zip` 和 `SHA256SUMS` 下载到同一目录。v0.2.0 起的 `MoniLite.zip.sig` 由更新器自动下载和验证。
2. 在下载目录中执行校验命令，确认输出为 `MoniLite.zip: OK` 后再继续：

   ```bash
   shasum -a 256 -c SHA256SUMS
   ```

3. 解压 `MoniLite.zip`，把 `MoniLite.app` 拖到 `/Applications` 或 `~/Applications`。建议保留在这两个目录之一，以便 v0.2.0 及以后在应用内安装更新。
4. 从“应用程序”打开 Moni Lite。安装不需要终端脚本或额外授权。

**系统安全提示：** 预览包使用 ad-hoc 签名，未经 Apple 公证。首次打开可能提示“无法验证开发者”或类似警告；这只是 Gatekeeper 对未公证应用的提示，不代表应用已被判定为恶意软件。仅在确认来源为本仓库发布页且哈希一致时，按系统实际提示前往 **系统设置 → 隐私与安全性** 允许本次打开。不要全局关闭 Gatekeeper，不要用 `xattr` 移除隔离属性，也不要使用 `sudo` 强制安装。若系统提示应用“已损坏”或“包含恶意软件”，或系统不提供允许打开选项，请停止并删除该文件。

**如果你正在使用 v0.1.0：** 旧版没有更新器。请先退出旧版，按上述步骤手动升级到 v0.2.0 或更新版本一次。

<a id="in-app-updates"></a>

## 应用内更新（v0.2.0 预览版起）

> **从 v0.2.0 / v0.2.1 升级到 v0.2.2：** 此次升级仍由旧版更新器处理，可能需要在访达中手动替换，或自行前往系统设置允许打开。新版恢复引导从 v0.2.2 更新下一版本时开始生效。

1. 打开设置，点击 **检查更新**。应用会显示新版本、大小和更新说明，不会打开浏览器。预览版也会检查预发布版本。
2. 点击 **下载更新**。应用用内置公钥验证 Ed25519 发布签名，核对 ZIP 大小和 SHA-256，再检查应用标识、版本、系统要求、架构和代码签名。下载可取消，未通过校验的包不能安装。
3. 点击 **安装并重新启动** 并确认。安装进程会再次验证更新包，然后退出旧版、替换并启动新版。
4. 若 macOS 阻止启动，v0.2.2 起的更新器可提供 **前往隐私与安全性**、重试或恢复旧版的选项。仅在确认来源可信、校验通过且系统提示无法验证开发者时，按 macOS 提示选择“仍要打开”。若提示损坏或含恶意软件，请停止安装。
5. 更新器会检测你是否已手动打开新版；无法确认启动结果时，会保留备份。

将 `MoniLite.app` 直接放在可写的 `/Applications` 或 `~/Applications` 下。若 macOS 从临时只读位置运行它，v0.2.2 起的更新器会先核实原安装位置。无法确认来源、应用不在上述目录、路径包含符号链接或无法原地替换时，请使用 **在访达中显示** 手动安装。

独立发布签名只证明更新来自项目发布密钥，并不等于 Apple 签名或公证。预览版仍可能触发 macOS 安全提示。更新器保留文件隔离信息，不使用管理员权限或特权辅助程序。

**本地安装包管理（v0.2.5）：** 在设置的「检查更新」下方查看安装包数量和大小。点击 **管理…**，按版本或状态筛选，确认后可将单个安装包移到废纸篓，或只清理筛选结果中的旧版和重复包。当前版本的最后一份缓存须单独确认；正在使用、待安装或无法识别的包受保护。查看和清理均不联网，也不需要先点「检查更新」。

**在访达中显示缓存** 可定位到 `~/Library/Caches/com.dpcau.monilite/Updates/`。这里仅管理应用内下载的 ZIP 和解压副本，不包含浏览器下载、已安装应用或回滚备份。移到废纸篓后，文件仍可能占用磁盘空间。与打开管理面板不同，重新点击「检查更新」会丢弃本次会话上一次已验证的下载，并自动清理超过 24 小时的旧版和重复包。

## 当前范围与限制

- 菜单栏监视：CPU、GPU、内存、磁盘、网络、电池、蓝牙、传感器和时钟。
- 可查看设备提供的风扇读数。预览包不包含特权 SMC Helper，不支持调速。
- 不含桌面小组件。菜单栏 2×2 布局还在规划中，本版未提供。
- 面向 macOS 正式版，暂不支持测试版。
- 不同 Mac 的传感器、SMC 键位、可用模块和性能表现可能不同。

## FAQs

### 首次打开提示“无法验证开发者”怎么办？

先核对下载来源和 SHA-256。确认来源可信后，按 macOS 安全提示在 **系统设置 → 隐私与安全性** 中允许本次打开；v0.2.2 的 **前往隐私与安全性** 按钮只会打开设置，仍需你自行确认并允许。不要关闭系统安全机制。若提示“已损坏”或“包含恶意软件”，不要绕过。

### Fan control

预览包没有特权 SMC Helper，风扇数据只读，不能调整转速或模式。上游遗留的风扇控制功能不在本预览验证或支持范围内。

### 为什么没有桌面小组件？

桌面小组件需要 Apple Team ID 和 App Group。本预览包不包含相应扩展和权限。

### 菜单栏图标不显示

较新的 macOS 提供“菜单栏”隐私控制。请在 **系统设置 → 菜单栏** 中允许 Moni Lite，并确认至少启用了一个模块和对应图标。

### Wi-Fi 名称显示 Unknown

读取 Wi-Fi 名称需要“定位服务”权限。请在 **系统设置 → 隐私与安全性 → 定位服务** 中允许 Moni Lite 访问后重新启动应用。

### 如何减少资源占用？

关闭不需要的模块即可减少周期读取；传感器和蓝牙通常比基础 CPU/内存模块更重。实际资源占用会因 Mac 和启用的模块而异。

### 如何调整菜单栏宽度？

- **设置 → 模块宽度**：无论是否合并，均可单独调整 CPU、GPU 等模块。选「应用到所有模块」可批量套用预设，不会重置组件的设置。
- **单个模块 → 小组件**：可分别设置模块和各个已启用组件的宽度，例如只收紧网速的图标和数值之间的空白。
- **设置 → 合并模块**：外框内边距每侧 0–32 pt；模块间距只影响合并后的排列，不会改动 macOS 的系统图标间距。

「自动」保留默认留白。「贴合内容」或手动 **1 pt** 会尽量去掉留白，不会把文字和图表裁成 1 pt。也可以选择 48、64、80、96 pt，或在「自定义」中输入 **1–320 pt**。实际宽度会按内容需要增大；已单独设宽的组件不会被模块设置压窄。

网速小组件在单位设为「自动」时，可在组件设置中打开 **Static width（固定宽度）**，为常见自动单位文本预留稳定槽位，减少 `999 KB/s`、`1.0 MB/s` 等切换造成的跳宽。若实际数值超出预留范围，组件仍会扩展而不会裁剪；选择固定单位时该开关不生效。

**网络 → 速度 → 显示模式 → 三位定格** 是独立选项。每行左对齐，数字占四格，单位占一格：`1.00B`、`10.3M`、`108 K`、`1010K`。上传和下载各自按 1024 进位，沿用网络的字节/比特基准，不受普通模式的固定单位、「单位」或「固定宽度」开关影响。有效零速率显示为 `0.00B`（字节模式），尚无有效采样时显示 `—`。

网速使用 **10 pt 系统细体**，单位列固定，四位整数（1000–1023）逐位对齐。显示点、箭头或字母时，内容宽度固定为 **39 pt**；选择「无」时为 **32 pt**。可同时显示两个方向，也可只显示上传或下载。每行一个符号，整列可置于数字左侧或右侧。想让红蓝点在低速时也保持颜色，请将标识下的「彩色」设为「恒定颜色」。要去掉额外留白，请把组件和模块宽度都设为「贴合内容」。

**传感器 → 叠放 → 显示模式 → 均衡**（v0.2.6）：按原有顺序每两项排成一列，落单的读数垂直居中。常见功率和温度每列宽 **26 pt**，使用 10 pt 系统细体、左对齐。两位整数保持原宽，只收窄 `9.9`、`100` 这类数字，不改变精度。切换 `9.9W → 10W` 或 `99° → 100°` 时，单位和相邻列不动。其他单位、负数和更长的读数按需撑宽所在列，不截断。

均衡模式保留普通模式的等宽字体、对齐和固定宽度设置，切回普通模式后恢复。若之前自定义了 30 pt 最小宽度，请将组件和模块宽度都改为「贴合内容」以去掉额外留白。

**紧凑左对齐（v0.2.5）：**

- 网速：选「双行」、标识「点」靠左，打开「数值」「单位」「固定宽度」，单位选「自动」，数值选左对齐。数字和单位分列，常规内容约 **44 pt**。若还留有空白，检查模块和组件最小宽度是否设得过大，或改为「贴合内容」。
- 传感器：若只显示功耗和温度，试用「双行」＋「等宽字体」＋左对齐，将该组件宽度设为「自定义」**30 pt**。若有「固定宽度」开关，请关闭它。更长的读数会撑宽该列，不会被截断。

### 会在后台自动安装更新吗？

不会。只有点击 **检查更新** 后才会请求版本信息；安装前还需要确认。见[应用内更新](#in-app-updates)。

### 如何反馈？

先在 [已有议题](https://github.com/DPCau/moni-lite/issues?q=is%3Aissue) 中搜索。新问题请使用 [Bug 报告模板](https://github.com/DPCau/moni-lite/issues/new?template=bug_report.yml)，附上 Moni Lite 版本或提交、macOS 版本、Mac 型号与芯片、复现步骤。上传日志或崩溃报告前，请删去个人信息和凭据。

## Building from source

普通用户可直接下载预览包。如需自行构建，请按用途选择：

| 途径 | 用途 | 是否需要 Apple 开发者身份 | 结果与边界 |
| --- | --- | --- | --- |
| `make local` | 本机自用、离线验收 | 否 | 在临时副本中构建，输出 `build/local/MoniLite.app` 与 `build/local/MoniLite.zip`；ad-hoc 签名，移除特权 SMC Helper 和 Widgets 扩展，因此风扇只读且无桌面小组件。 |
| GitHub `vX.Y.Z` 标签 | 预览版发布 | 否 | 在 macOS 上运行 `make local`，校验解压后的应用和 ZIP，创建仅含 `MoniLite.zip` 与 `SHA256SUMS` 的**未公开预发布草稿**。工作流不生成更新签名，也不自动公开；维护者需按[发布流程](docs/releasing.md)核验草稿、用现有钥匙串签署并验签，上传独立的 `MoniLite.zip.sig` 后再公开。 |
| `make release DEVELOPMENT_TEAM=...` | 维护者正式签名与公证流程 | 是，需要 10 位 Team ID、Developer ID 和公证凭据 | 会递增 build number、归档、导出、公证、装订并生成 DMG；仅在有效 Team 配置下启用相应 Helper/Widgets 能力。普通用户安装预览包不需要运行此目标。 |

草稿包核验、现有钥匙串 Ed25519 签署/验签、替换 CI 默认草稿说明、上传 `MoniLite.zip.sig` 与公开前检查见 [docs/releasing.md](docs/releasing.md)。未上传独立签名前不要公开 release，否则应用内更新会拒绝该版本。

应用部署目标为 macOS 12 及以上。编译需要安装完整的 Xcode 26 或更新版（含 Icon Composer），仅有 Command Line Tools 不够。`make` 和 `make build` 等同于 `make local`：

```bash
git clone https://github.com/DPCau/moni-lite.git
cd moni-lite
make local
```

内部 Xcode 工程、scheme 与 target 仍名为 `Stats`；对外产物和显示名称为 `MoniLite.app` 与 **Moni Lite**。`make local` 不会安装、启动应用或为你修改系统设置。

## 网络与隐私

Moni Lite 自身不包含遥测、分析、后台更新轮询或上游更新服务调用。源码中保留的外部连接及用途如下：

- **应用内更新**（仅用户点击“检查更新”后）：通过 HTTPS 访问公开 GitHub Releases API，以及同一 release 的 `MoniLite.zip`、`SHA256SUMS` 和 `MoniLite.zip.sig` 地址；校验允许域名与重定向后的最终 URL，并在本地用内置 Ed25519 公钥验证独立发布签名。不会后台轮询。
- **网络模块**：`https://ip.mac-stats.com` 用于查询公网 IPv4/IPv6，属于旧有外部服务；`https://captive.apple.com` 是默认联网检测地址。

如果不需要应用内更新、公网 IP 或联网检测，可使用网络过滤工具阻止对应主机。

## 卸载

退出 Moni Lite，将 `/Applications/MoniLite.app` 或 `~/Applications/MoniLite.app` 移到废纸篓即可。只做过手动安装时，不会存在特权 SMC Helper 或系统级 LaunchDaemon。

## 致谢与许可证

Moni Lite 基于 Serhiy Mytrovtsiy 的 [Stats](https://github.com/exelban/stats)（© 2019），按 [MIT 许可证](LICENSE)分发，并由 [DPCau](https://github.com/DPCau) 和贡献者独立维护。

应用包在 `MoniLite.app/Contents/Resources/Licenses/` 下随附以下许可证文本：

- `LICENSE` — Moni Lite / Stats 的 MIT 许可证；
- `LICENSE.txt` — LevelDB BSD 许可证；
- `Snappy-LICENSE.txt` — Snappy BSD 许可证。

### 原 Stats 译者与语言贡献者

感谢继承自 Stats 的翻译与校对工作。你可以继续通过议题改进现有翻译或补充新语言。

<details>
<summary>查看译者与语言贡献者</summary>

- English
- Polski
- Українська
- Русский
- 中文（简体）：[chenguokai](https://github.com/chenguokai)、[Tai-Zhou](https://github.com/Tai-Zhou)、[Jerry](https://github.com/Jerry23011)
- Türkçe：[yusufozgul](https://github.com/yusufozgul)、[setanarut](https://github.com/setanarut)
- 한국어：[escapeanaemia](https://github.com/escapeanaemia)、[iamhslee](https://github.com/iamhslee)
- Deutsch：[natterstefan](https://github.com/natterstefan)、[aneitel](https://github.com/aneitel)
- 中文（繁體）：[iamch15542](https://github.com/iamch15542)、[jrthsr700tmax](https://github.com/jrthsr700tmax)
- Español：[jcconca](https://github.com/jcconca)
- Tiếng Việt：[HXD.VN](https://github.com/xuandung38)
- Français：[RomainLt](https://github.com/RomainLt)
- Italiano：[gmcinalli](https://github.com/gmcinalli)
- Português (Brasil)：[marcelochaves95](https://github.com/marcelochaves95)、[pedroserigatto](https://github.com/pedroserigatto)
- Norsk bokmål：[rubjo](https://github.com/rubjo)
- 日本語：[treastrain](https://github.com/treastrain)
- Português (Portugal)：[AdamModus](https://github.com/AdamModus)
- Čeština：[mpl75](https://github.com/mpl75)
- Magyar：[moriczr](https://github.com/moriczr)
- Български：[zbrox](https://github.com/zbrox)
- Română：[razluta](https://github.com/razluta)
- Nederlands：[ngohungphuc](https://github.com/ngohungphuc)
- Hrvatski：[milotype](https://github.com/milotype)
- Dansk：[casperes1996](https://github.com/casperes1996)、[aleksanderbl29](https://github.com/aleksanderbl29)
- Català：[davidalonso](https://github.com/davidalonso)
- Bahasa Indonesia：[yooody](https://github.com/yooody)
- עברית：[BadSugar](https://github.com/BadSugar)
- Slovenščina：[zigapovhe](https://github.com/zigapovhe)
- Ελληνικά：[sudoxcess](https://github.com/sudoxcess)、[vaionicle](https://github.com/vaionicle)
- فارسی：[ShawnAlisson](https://github.com/ShawnAlisson)
- Slovenčina：[martinbernat](https://github.com/martinbernat)
- ไทย：[apiphoomchu](https://github.com/apiphoomchu)
- Eesti：[postylem](https://github.com/postylem)
- हिन्दी：[patiljignesh](https://github.com/patiljignesh)
- Suomi：[eightscrow](https://github.com/eightscrow)
- বাংলা：[adnan29979](https://github.com/adnan29979)
- தமிழ்：[sabapathy7](https://github.com/sabapathy7)

</details>
