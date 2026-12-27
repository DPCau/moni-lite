<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/moni-lite-mark-dark.svg">
    <img src="docs/moni-lite-mark-light.svg" width="132" alt="Moni Lite">
  </picture>
</p>

<h1 align="center">Moni Lite</h1>

<p align="center">在 Mac 菜单栏查看 CPU、内存、网速和传感器读数。</p>

<p align="center"><a href="README.en.md">English</a></p>

> **v0.1.0 首发预览**
>
> [发布页](https://github.com/DPCau/moni-lite/releases/tag/v0.1.0) · [MoniLite.zip](https://github.com/DPCau/moni-lite/releases/download/v0.1.0/MoniLite.zip) · [SHA256SUMS](https://github.com/DPCau/moni-lite/releases/download/v0.1.0/SHA256SUMS)
>
> 此版本使用 ad-hoc 签名，未经 Apple 公证。架构和测试范围见发布说明。

## 界面预览

![Moni Lite v0.1.0 本地预览包深色模式下的中文设置向导欢迎页](docs/screenshots/monilite-setup-dark-zh.png)

截图来自 v0.1.0 本地预览包（`build/local/MoniLite.app`）的深色模式设置向导；它展示首次设置界面，不是菜单栏实时监控截图。

## 安装 v0.1.0 预览

1. 从 [v0.1.0 发布页](https://github.com/DPCau/moni-lite/releases/tag/v0.1.0) 下载 `MoniLite.zip` 和 `SHA256SUMS`，放到同一目录。
2. 在下载目录中执行校验命令，确认输出为 `MoniLite.zip: OK` 后再继续：

   ```bash
   shasum -a 256 -c SHA256SUMS
   ```

3. 解压 `MoniLite.zip`，把 `MoniLite.app` 拖到 `/Applications` 或 `~/Applications`。
4. 从“应用程序”打开 Moni Lite。安装不需要终端脚本，也不需要执行 Remote 授权。

**系统安全提示：** 本预览包使用 ad-hoc 签名，未经 Apple 公证。首次打开可能提示“无法验证开发者”或类似警告；这只是 Gatekeeper 对未公证应用的提示，不代表应用已被判定为恶意软件。仅在确认来源为本仓库发布页且哈希一致时，按系统实际提示前往 **系统设置 → 隐私与安全性** 允许本次打开。不要全局关闭 Gatekeeper，不要用 `xattr` 移除隔离属性，也不要使用 `sudo` 强制安装。若系统提示应用“已损坏”或“包含恶意软件”，或系统不提供允许打开选项，请停止并删除该文件。

v0.1.0 发布包不包含应用更新器。从计划中的 v0.2.0（当前开发分支已实现，尚未发布）起，设置窗口的版本信息区提供用户主动触发的“检查更新”、状态显示和直接下载按钮：应用通过公开 GitHub Releases API 检查版本，下载 `MoniLite.zip` 到缓存并完成校验。校验通过后只显示“已验证，可安装”和“在 Finder 中显示”，仍需用户手动把应用移到“应用程序”，不会静默替换当前应用。

当前预览构建仍为 ad-hoc 签名且未经 Apple 公证；应用内校验不会把 ad-hoc 签名视为可安全自动安装的信任，也不会绕过 Gatekeeper、删除 quarantine 或关闭系统安全机制。

## 当前范围与限制

- 菜单栏监视：CPU、GPU、内存、磁盘、网络、电池、蓝牙、传感器和时钟。
- 可查看设备提供的风扇读数。预览包不包含特权 SMC Helper，不支持调速。
- 不含桌面小组件。菜单栏 2×2 布局还在规划中，本版未提供。
- 面向 macOS 正式版，暂不支持测试版。
- 本项目不承诺特定机型、传感器或性能表现；不同 Mac 的 SMC 键位和可用模块可能不同。

## FAQs

### 首次打开提示“无法验证开发者”怎么办？

先核对下载来源和 SHA-256。确认受信任后，按 macOS 提示在 **系统设置 → 隐私与安全性** 中允许本次打开；不要关闭系统安全机制。若提示“已损坏”或“包含恶意软件”，不要绕过。

### Fan control

v0.1.0 预览包没有特权 SMC Helper，风扇数据只读，不能调整转速或模式。上游遗留的风扇控制功能不在本预览验证或支持范围内。

### 为什么没有桌面小组件？

桌面小组件需要 Apple Team ID 和 App Group。本预览包不包含相应扩展和权限。

### 菜单栏图标不显示

较新的 macOS 提供“菜单栏”隐私控制。请在 **系统设置 → 菜单栏** 中允许 Moni Lite，并确认至少启用了一个模块和对应图标。

### Wi-Fi 名称显示 Unknown

读取 Wi-Fi 名称需要“定位服务”权限。请在 **系统设置 → 隐私与安全性 → 定位服务** 中允许 Moni Lite 访问后重新启动应用。

### 如何减少资源占用？

关闭不需要的模块即可减少周期读取；传感器和蓝牙通常比基础 CPU/内存模块更重。项目不提供未经实测的统一能耗或性能承诺。

### 应用内更新如何工作？

v0.1.0 发布包不含应用更新器。从计划中的 v0.2.0（当前开发分支已实现，尚未发布）起，设置窗口可使用以下用户主动触发的阶段一流程：

- 通过 HTTPS 访问公开 GitHub Releases API，按 SemVer 过滤和排序 release，并支持当前 prerelease 渠道。
- 只接受允许域名上的 HTTPS URL，并校验网络重定向后的最终 URL。
- 用户点击后才下载 `MoniLite.zip` 到缓存，校验声明大小及同一 release 的 `SHA256SUMS`；若 release 未提供哈希，会明确提示“未提供哈希”并停止。
- 检查 ZIP 路径安全、解压后的 Bundle ID（`com.dpcau.monilite`）、版本、`LSMinimumSystemVersion`、当前架构与代码签名。
- 只有全部验证通过才显示“已验证，可安装”和“在 Finder 中显示”。当前仍是 ad-hoc 签名且未经 Apple 公证，ad-hoc 签名只允许手动安装，不会被当作可安全自动安装；应用不会静默替换、不使用 `sudo` 或特权 helper、不删除 quarantine，也不关闭 Gatekeeper。

### 如何反馈？

先在 [已有议题](https://github.com/DPCau/moni-lite/issues?q=is%3Aissue) 中搜索。新问题请使用 [Bug 报告模板](https://github.com/DPCau/moni-lite/issues/new?template=bug_report.yml)，附上 Moni Lite 版本或提交、macOS 版本、Mac 型号与芯片、复现步骤。上传日志或崩溃报告前，请删去个人信息和凭据。

## Building from source

普通用户可直接下载预览包。如需自行构建，请按用途选择：

| 途径 | 用途 | 是否需要 Apple 开发者身份 | 结果与边界 |
| --- | --- | --- | --- |
| `make local` | 本机自用、离线验收 | 否 | 在临时副本中构建，输出 `build/local/MoniLite.app` 与 `build/local/MoniLite.zip`；ad-hoc 签名，移除特权 SMC Helper 和 Widgets 扩展，因此风扇只读且无桌面小组件。 |
| GitHub `vX.Y.Z` 标签 | 预览版发布 | 否 | 在 macOS 上运行 `make local`，校验解压后的应用，创建含 ZIP 和 `SHA256SUMS` 的预发布草稿，审核后公开。 |
| `make release DEVELOPMENT_TEAM=...` | 维护者正式签名与公证流程 | 是，需要 10 位 Team ID、Developer ID 和公证凭据 | 会递增 build number、归档、导出、公证、装订并生成 DMG；仅在有效 Team 配置下启用相应 Helper/Widgets 能力。普通用户安装预览包不需要运行此目标。 |

应用部署目标为 macOS 12 及以上。编译需要安装完整的 Xcode 26 或更新版（含 Icon Composer），仅有 Command Line Tools 不够。`make` 和 `make build` 等同于 `make local`：

```bash
git clone https://github.com/DPCau/moni-lite.git
cd moni-lite
make local
```

内部 Xcode 工程、scheme 与 target 仍名为 `Stats`；对外产物和显示名称为 `MoniLite.app` 与 **Moni Lite**。`make local` 不会安装、启动应用，也不会启用 Remote 或为你修改系统设置。

## 网络与隐私

Moni Lite 自身不包含遥测、分析、后台更新轮询或上游更新服务调用。源码中保留的外部连接及用途如下：

- **应用内更新**（仅用户点击“检查更新”后）：通过 HTTPS 访问公开 GitHub Releases API 与同一 release 的 `MoniLite.zip`、`SHA256SUMS` 下载地址，并校验允许域名与重定向后的最终 URL；不会后台轮询。
- **网络模块**：`https://ip.mac-stats.com` 用于查询公网 IPv4/IPv6，属于旧有外部服务；`https://captive.apple.com` 是默认联网检测地址。
- **Remote 模块**（默认关闭）：只有用户显式登录并授权后才可能连接 `https://api.system-stats.com`、`https://oauth.system-stats.com`、`wss://broker.system-stats.com:8084/mqtt` 和 `https://app.system-stats.com`。授权后它会向 System Stats 上传系统指标；若再显式开启远程控制，还可接收睡眠、重启、按键等指令。服务端标识仍沿用 `stats/<device-uuid>/...` 主题与 `stats` OAuth client ID。
- **Remote 授权不是安装入口**：手动下载、解压并拖入“应用程序”即可使用本地监控，不需要登录 System Stats，也不需要运行任何 Remote 授权脚本。手动安装不会自动启用 Remote。

如果不需要应用内更新、公网 IP、联网检测或 Remote，可使用网络过滤工具阻止对应主机。Moni Lite 不会要求你为本地监控提供 System Stats 账号。

## 卸载

退出 Moni Lite，将 `/Applications/MoniLite.app` 或 `~/Applications/MoniLite.app` 移到废纸篓即可。只做过手动安装时，不会存在特权 SMC Helper 或系统级 LaunchDaemon。

如果曾自行启用可选 Remote 登录项，可另行删除 `~/Library/LaunchAgents/com.dpcau.monilite.plist` 及其登录钥匙串中的 System Stats 凭据；这与安装或卸载预览包本身无关。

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
