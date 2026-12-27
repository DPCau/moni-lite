# Moni Lite 预览版发布与更新签名操作

本文面向维护者，说明如何核验 tag 工作流生成的草稿包、使用本机钥匙串中的现有 Ed25519 发布密钥签署并验签、上传独立 `MoniLite.zip.sig`，以及完成公开前的最终检查。

> 从 v0.2.0 起适用。请将下文中的 `vX.Y.Z` 替换为实际标签，全部检查通过后才能公开草稿。

> **发布前必须替换默认草稿说明：** CI 创建的草稿正文是占位文字 `DRAFT: verify the package and attach MoniLite.zip.sig before publishing. See docs/releasing.md.`。完成核验、签名、上传并在新目录复验后，必须用实际发布说明替换它；不得带着该占位文字公开。

> **私钥边界：** 发布签名密钥只保存在维护者本机的现有钥匙串中，不进入仓库、CI、命令行参数或日志。遵循本文时不要读取、导出、复制、打印或备份私钥，不要运行 `sign-update.swift init`，也不要创建或轮换发布密钥。脚本使用现有密钥；如密钥缺失或与固定公钥不匹配，应停止发布并排查，而不是生成新密钥。

## 签名模型与适用范围

- **独立发布签名（Ed25519）：** `MoniLite.zip.sig` 是 64 字节原始 Ed25519 签名，不是 base64 或 JSON。签名载荷固定包含协议前缀、`com.dpcau.monilite`、release tag、ZIP 字节数和 SHA-256；应用使用 `Info.plist` 中固定的 `MoniLiteUpdatePublicKey` 验签。它确认发布元数据和 ZIP 与项目现有发布密钥签署的内容一致。
- **Apple 代码签名（当前预览包为 ad-hoc）：** `codesign` 验证应用包内代码完整性与标识，但没有 Apple 开发者身份，也没有经过 Apple 公证。CI 生成的预览包必须是 ad-hoc 签名且没有 `Authority=`；独立 Ed25519 签名不能替代 Apple 代码签名或公证，更新器也不会绕过 Gatekeeper、移除 quarantine 或使用 `sudo`/特权 helper。
- 本文只覆盖 GitHub `vX.Y.Z` 预览发布工作流。`make release DEVELOPMENT_TEAM=...` 的 Developer ID 签名与公证流程不在此处。

## 1. CI 生成的未公开草稿

推送严格匹配 `vX.Y.Z` 的 tag 后，`.github/workflows/release.yaml` 会执行 `build.yaml`，在 macOS 上运行 `make local`、更新器打包门禁和解压包验证，然后创建：

- 仅包含 `MoniLite.zip` 与 `SHA256SUMS` 的**未公开草稿 prerelease**；
- 默认标题为 tag，正文为上述 `DRAFT: ...` 占位说明；
- 不生成 `MoniLite.zip.sig`，也不自动公开。

如果同名 release 已存在，工作流保持原样退出。应用内更新器在缺少独立签名时会拒绝发布，因此在完成本流程前不要公开草稿。开始前先确认草稿状态和现有资产：

```bash
RELEASE_TAG="vX.Y.Z" # 替换为实际的草稿 tag；tag 必须严格为 vX.Y.Z
gh release view "$RELEASE_TAG" --repo DPCau/moni-lite \
  --json isDraft,isPrerelease,assets \
  --jq '{isDraft, isPrerelease, assets: [.assets[].name]}'
```

预期为 `isDraft: true`、`isPrerelease: true`，且此时资产只有 `MoniLite.zip`、`SHA256SUMS`。若不是草稿或 prerelease，停止本流程，不要向已公开 release 补签或覆盖资产。

## 2. 下载并核验草稿包

始终下载到全新的临时目录，避免旧文件干扰：

```bash
RELEASE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/monilite-release.XXXXXX")"
gh release download "$RELEASE_TAG" --repo DPCau/moni-lite --dir "$RELEASE_DIR" \
  --pattern MoniLite.zip --pattern SHA256SUMS
```

先校验哈希及清单格式。`sign-update.swift` 要求 `SHA256SUMS` 严格等于 `<64 位小写 sha256>  MoniLite.zip\n`（两个空格）：

```bash
(cd "$RELEASE_DIR" && shasum -a 256 -c SHA256SUMS)
(cd "$RELEASE_DIR" && \
  printf '%s  MoniLite.zip\n' "$(shasum -a 256 MoniLite.zip | awk '{print $1}')" | \
  cmp - SHA256SUMS)
```

确认 `MoniLite.zip: OK` 且 `cmp` 退出码为 0。随后解压并检查应用包身份、版本、更新渠道和代码签名：

```bash
VERIFY_DIR="$(mktemp -d "${TMPDIR:-/tmp}/monilite-verify.XXXXXX")"
ditto -x -k "$RELEASE_DIR/MoniLite.zip" "$VERIFY_DIR"
APP="$VERIFY_DIR/MoniLite.app"

codesign --verify --deep --strict --verbose=2 "$APP"
codesign -dv --verbose=4 "$APP" 2>&1
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Print :MoniLiteUpdateChannel' "$APP/Contents/Info.plist"
lipo -archs "$APP/Contents/MacOS/MoniLite"
```

逐项确认：

- `codesign --verify --deep --strict` 退出码为 0；
- `codesign -dv` 显示 `Identifier=com.dpcau.monilite`、`Signature=adhoc`、`TeamIdentifier=not set`，且没有 `Authority=` 行；
- `CFBundleIdentifier` 为 `com.dpcau.monilite`，`CFBundleShortVersionString` 等于去掉前缀 `v` 的 tag，`CFBundleVersion` 为正整数；
- `LSMinimumSystemVersion` 存在，`MoniLiteUpdateChannel` 为 `preview`；
- 主程序以及随包原生组件（`smc`、`LaunchAtLogin` 和各 framework）都同时包含 `arm64` 与 `x86_64`，不能只检查宿主架构。可对照 `.github/workflows/build.yaml` 的 `Verify unpacked local package` 步骤执行完整 `lipo -verify_arch arm64 x86_64` 检查。

在仓库根目录确认草稿包绑定的公钥与源码 `Stats/Supporting Files/Info.plist` 中固定的 32 字节公钥一致（只比较公钥，不导出私钥）：

```bash
APP_PUBLIC_KEY="$(/usr/libexec/PlistBuddy -c 'Print :MoniLiteUpdatePublicKey' "$APP/Contents/Info.plist")"
REPO_PUBLIC_KEY="$(/usr/libexec/PlistBuddy -c 'Print :MoniLiteUpdatePublicKey' 'Stats/Supporting Files/Info.plist')"
[ "$APP_PUBLIC_KEY" = "$REPO_PUBLIC_KEY" ]
[ "$(printf '%s' "$APP_PUBLIC_KEY" | base64 -D | wc -c | tr -d ' ')" = "32" ]
```

如本机有完整 Xcode，还应在仓库根目录用隔离临时包运行生产包验证测试：

```bash
bash Kit/scripts/test-updater.sh \
  --archive "$RELEASE_DIR/MoniLite.zip" \
  --expected-version "${RELEASE_TAG#v}"
```

该脚本在临时沙箱中验证归档，不启动应用、不改变用户偏好、不访问网络，并检查双架构、ad-hoc 签名、版本匹配以及错误版本会被拒绝。它需要完整 Xcode 提供的原生 XCTest。仅安装 Command Line Tools 时，`--typecheck-only` 只能做核心 typecheck，不能验证归档，不能作为发布门禁。

## 3. 用现有钥匙串签署并验签

`Kit/scripts/sign-update.swift` 必须在仓库根目录运行，因为脚本会读取 `Stats/Supporting Files/Info.plist` 的 `MoniLiteUpdatePublicKey`。它只从现有钥匙串查找通用密码项：

- service：`com.dpcau.monilite.release-signing`
- account：`ed25519-v1`

脚本不会把私钥写入仓库或输出到日志。`sign` 使用该现有密钥，`verify` 只使用应用固定的公钥。签名要求 `MoniLite.zip` 与内容严格匹配的 `SHA256SUMS` 直接位于同一目录，且输出文件 `MoniLite.zip.sig` 尚不存在。脚本以不覆盖方式写签名，若已存在会失败；不要在旧文件上盲目覆盖。

```bash
(cd "$RELEASE_DIR" && [ ! -e MoniLite.zip.sig ])

swift Kit/scripts/sign-update.swift sign "$RELEASE_TAG" "$RELEASE_DIR/MoniLite.zip"
swift Kit/scripts/sign-update.swift verify "$RELEASE_TAG" "$RELEASE_DIR/MoniLite.zip"

wc -c < "$RELEASE_DIR/MoniLite.zip.sig"
```

`sign` 应输出 `Verified <tag> • <sha256> • MoniLite.zip.sig`，`verify` 应再次成功，且 `wc -c` 必须为 `64`。签名绑定 tag、ZIP 大小和 SHA-256；任何一项变化都必须重新核验并重新签署。

如果脚本报告钥匙串中找不到密钥、钥匙串项与固定公钥不匹配、清单格式错误、归档为空或签名无效，请停止处理并保留草稿。**不要运行 `init`，不要生成、轮换或替换密钥，也不要修改 `Info.plist` 中的固定公钥。** 只有现有密钥能签署当前发布。

## 4. 将独立签名上传到现有草稿

再次确认目标仍是未公开草稿且 `MoniLite.zip.sig` 尚不存在，然后上传到该草稿：

```bash
gh release view "$RELEASE_TAG" --repo DPCau/moni-lite \
  --json isDraft,isPrerelease,assets \
  --jq '{isDraft, isPrerelease, assets: [.assets[].name]}'

gh release upload "$RELEASE_TAG" "$RELEASE_DIR/MoniLite.zip.sig" --repo DPCau/moni-lite
```

常规流程不要加 `--clobber`。如果同名资产已经存在，先停止并核对它是否属于同一草稿中的同一 ZIP；不要通过覆盖来掩盖未知状态。

上传后确认草稿恰好包含三个非空资产：`MoniLite.zip`、`SHA256SUMS`、`MoniLite.zip.sig`，并且 `isDraft` 仍为 `true`。

## 5. 从草稿重新下载并复核

不要只信任本地上传前的文件。用新的空目录重新从 GitHub 草稿下载全部三个资产，独立复核哈希、签名和签名长度：

```bash
CHECK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/monilite-redownload.XXXXXX")"
gh release download "$RELEASE_TAG" --repo DPCau/moni-lite --dir "$CHECK_DIR" \
  --pattern MoniLite.zip --pattern SHA256SUMS --pattern MoniLite.zip.sig

(cd "$CHECK_DIR" && shasum -a 256 -c SHA256SUMS)
swift Kit/scripts/sign-update.swift verify "$RELEASE_TAG" "$CHECK_DIR/MoniLite.zip"
wc -c < "$CHECK_DIR/MoniLite.zip.sig"
```

这里必须在仓库根目录运行 `verify`。预期哈希校验输出 `OK`、脚本输出 `Verified ...`、签名大小严格为 64 字节。若有任何失败，保留草稿并停止，不要公开。

## 6. 替换默认草稿说明（公开前必做）

CI 只写入以下占位说明，不能把它当作正式发布说明：

```text
DRAFT: verify the package and attach MoniLite.zip.sig before publishing. See docs/releasing.md.
```

为本次实际草稿准备独立的 release notes 文件（例如 `$RELEASE_DIR/release-notes.md`），至少写明：

- 实际版本、构建号、最低 macOS 版本和架构（`arm64` + `x86_64`）；
- 当前预览包为 **ad-hoc 签名且未经 Apple 公证**，以及首次打开可能出现的 Gatekeeper 提示；
- 实际变更、测试范围与已知限制，不夸大已验证范围；
- **v0.1.0 首次升级：** v0.1.0 没有应用更新器，必须先手动下载、校验并替换一次，之后放在 `/Applications` 或 `~/Applications` 才能使用应用内更新；
- 应用内更新仅在用户主动检查并再次确认后安装重启；不在 Applications 路径、父目录不可写或自动安装失败时回退 Finder，不使用 `sudo` 或特权 helper，也不绕过 Gatekeeper；
- 校验方法、反馈链接和当前仍为 prerelease 的说明。

替换并核对正文：

```bash
gh release view "$RELEASE_TAG" --repo DPCau/moni-lite --json body --jq .body
gh release edit "$RELEASE_TAG" --repo DPCau/moni-lite --notes-file "$RELEASE_DIR/release-notes.md"
gh release view "$RELEASE_TAG" --repo DPCau/moni-lite \
  --json isDraft,isPrerelease,body,assets \
  --jq '{isDraft, isPrerelease, assets: [.assets[].name], body}'
```

确认正文不再包含 `DRAFT:` 占位文字，仍为 `isDraft: true`、`isPrerelease: true`，且事实与实际包和测试结果一致。

## 7. 最终检查与公开

只有以下条目全部满足后才可公开：

- 目标 tag 严格为 `vX.Y.Z`，release 仍是 draft prerelease；
- 三个资产齐全、名称准确：`MoniLite.zip`、`SHA256SUMS`、`MoniLite.zip.sig`；
- 从草稿重新下载的副本通过 SHA-256、Ed25519 验签、64 字节签名长度以及应用包身份/版本/架构/codesign 检查；
- 默认 `DRAFT:` 草稿说明已替换为准确的实际发布说明；
- 没有使用 `init`、新密钥或掩盖未解决的验证失败。

全部通过后，由维护者单独执行公开；这是本流程中唯一公开草稿的命令：

```bash
gh release edit "$RELEASE_TAG" --repo DPCau/moni-lite --draft=false --prerelease
```

公开后再核对公开状态和资产：

```bash
gh release view "$RELEASE_TAG" --repo DPCau/moni-lite \
  --json isDraft,isPrerelease,url,assets \
  --jq '{isDraft, isPrerelease, url, assets: [.assets[].name]}'
```

预期 `isDraft: false`、`isPrerelease: true`，且仍列出上述三个资产。只有公开完成后，README 和发布说明才可把该版本描述为已发布。

## 失败处理

任一校验、签名、上传或复验失败时：

1. 保持 release 为未公开草稿，不要继续执行 `--draft=false`；
2. 记录失败步骤和输出摘要，但不要记录或传播私钥；
3. 不要运行 `init`、生成新密钥、改写固定公钥、使用 `--clobber` 覆盖未知资产或强制重写 tag；
4. 对错误构建或错误草稿，保留现场并修正问题后重新走完草稿核验、签署、上传和复验流程。
