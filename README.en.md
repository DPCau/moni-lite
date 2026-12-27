<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/moni-lite-mark-dark.svg">
    <img src="docs/moni-lite-mark-light.svg" width="132" alt="Moni Lite">
  </picture>
</p>

<h1 align="center">Moni Lite</h1>

<p align="center">Monitor CPU, memory, network, and sensors in the macOS menu bar.</p>

<p align="center"><a href="README.md">中文</a></p>

> **v0.1.0 first public preview**
>
> [Release page](https://github.com/DPCau/moni-lite/releases/tag/v0.1.0) · [MoniLite.zip](https://github.com/DPCau/moni-lite/releases/download/v0.1.0/MoniLite.zip) · [SHA256SUMS](https://github.com/DPCau/moni-lite/releases/download/v0.1.0/SHA256SUMS)
>
> Ad-hoc signed and not notarized by Apple. See the release notes for supported architectures and test coverage.

## Interface preview

![Moni Lite v0.1.0 local preview package showing the English Setup welcome screen in dark mode](docs/screenshots/monilite-setup-dark-en.png)

This screenshot shows the English Setup welcome screen from the v0.1.0 local preview package (`build/local/MoniLite.app`) in dark mode. It is a setup-window preview, not a live menu bar monitoring screenshot.

## Install the v0.1.0 preview

1. Download `MoniLite.zip` and `SHA256SUMS` from the [v0.1.0 release page](https://github.com/DPCau/moni-lite/releases/tag/v0.1.0) into the same folder.
2. In the download directory, check the archive. Continue only if the output is `MoniLite.zip: OK`:

   ```bash
   shasum -a 256 -c SHA256SUMS
   ```

3. Unzip `MoniLite.zip`, then move `MoniLite.app` to `/Applications` or `~/Applications`.
4. Open Moni Lite from Applications. No terminal script or Remote authorization is needed.

**Security note:** This preview is ad-hoc signed and not notarized by Apple. Gatekeeper may show an unidentified-developer warning on first launch. That warning is not a malware verdict. Only if you trust this repository's release page and the SHA-256 matches should you allow the app from **System Settings → Privacy & Security** using the option your macOS version provides. Do not disable Gatekeeper globally, strip quarantine with `xattr`, or force installation with `sudo`. If macOS reports that the app is damaged or contains malware, or offers no way to allow it, stop and remove it.

The v0.1.0 release package does not include an application updater. Starting with the planned v0.2.0 (implemented on the current development branch, not yet released), the version area of the Settings window provides a user-initiated **Check for Updates** button, status display, and direct download button: the app checks versions through the public GitHub Releases API, downloads `MoniLite.zip` to the cache, and verifies it. After verification, it only shows **Verified, ready to install** and **Show in Finder**; the user still moves the app to Applications manually, and Moni Lite does not replace the running app silently.

Current preview builds remain ad-hoc signed and not notarized by Apple. In-app verification does not treat an ad-hoc signature as trusted for silent installation, and it does not bypass Gatekeeper, remove quarantine, or disable system security.

## Scope and limitations

- Menu bar monitors: CPU, GPU, memory, disk, network, battery, Bluetooth, sensors, and clock.
- Fan readings are available when exposed by the Mac. The preview does not bundle the privileged SMC helper and does not support fan speed or mode control.
- Desktop widgets are not included. The 2×2 menu bar layout is planned, not implemented.
- This preview targets stable releases of macOS, not developer or public betas.
- No specific Mac model, sensor set, or performance result is guaranteed; SMC keys and available modules may differ between Macs.

## FAQs

### Why does macOS say the developer cannot be verified?

Verify the source and SHA-256 first. If trusted, follow the macOS prompt under **System Settings → Privacy & Security** to allow this launch; do not disable system security. Do not bypass a damaged-app or malware warning.

### Fan control

The v0.1.0 preview has no privileged SMC helper. Fan readings are read-only and fan speed or mode cannot be changed. Legacy upstream fan control is outside this preview's validation and support scope.

### Why are there no desktop widgets?

Desktop widgets need an Apple Team ID and an App Group. This preview bundles neither the extension nor the App Group entitlement.

### Menu bar icons are missing

Recent macOS versions expose a **System Settings → Menu Bar** privacy control. Allow Moni Lite there and confirm that at least one module and its icon are enabled.

### Wi-Fi name shows Unknown

Reading the Wi-Fi name requires Location Services access. Allow Moni Lite under **System Settings → Privacy & Security → Location Services**, then relaunch the app.

### How can I reduce resource usage?

Disable modules you do not need. Sensors and Bluetooth generally cost more than basic CPU or memory monitoring. The project does not make unmeasured energy or performance claims.

### How does the in-app update work?

The v0.1.0 release package has no application updater. Starting with the planned v0.2.0 (implemented on the current development branch, not yet released), Settings provides this user-initiated phase-one flow:

- Access the public GitHub Releases API over HTTPS, filter and sort releases by SemVer, and support the current prerelease channel.
- Accept only HTTPS URLs on allowed domains and validate the final URL after network redirects.
- Download `MoniLite.zip` to the cache only after the user clicks; check the declared size and the same release's `SHA256SUMS`. If the release provides no hash, stop with an explicit “No SHA-256 hash was provided” message.
- Verify ZIP path safety, the extracted bundle ID (`com.dpcau.monilite`), version, `LSMinimumSystemVersion`, current architecture, and code signature.
- Show **Verified, ready to install** and **Show in Finder** only after every check passes. Current builds are ad-hoc signed and not notarized by Apple; ad-hoc signatures allow manual installation only and are not treated as safe for automatic installation. The app never replaces itself silently, never uses `sudo` or a privileged helper, never removes quarantine, and never disables Gatekeeper.

### How should I report a problem?

Search [existing issues](https://github.com/DPCau/moni-lite/issues?q=is%3Aissue) first, then use the [bug report template](https://github.com/DPCau/moni-lite/issues/new?template=bug_report.yml). Include the Moni Lite version or commit, macOS version, Mac model and chip, and reproduction steps. Redact personal information and credentials from any logs or crash reports before posting.

## Building from source

Choose the build path that matches your needs:

| Path | Purpose | Apple developer identity | Result and boundary |
| --- | --- | --- | --- |
| `make local` | Local use and offline validation | Not required | Builds from a temporary source copy and outputs `build/local/MoniLite.app` and `build/local/MoniLite.zip`. Ad-hoc signed with the privileged SMC helper and Widgets extension removed, so fans are read-only and desktop widgets are absent. |
| GitHub `vX.Y.Z` tag | Preview release | Not required | Runs `make local` on a macOS runner, verifies the unpacked app and ZIP, and stages a draft prerelease with `SHA256SUMS` for review. |
| `make release DEVELOPMENT_TEAM=...` | Maintainer signed and notarized pipeline | Required: 10-character Team ID, Developer ID, and notarization credentials | Bumps the build number, archives, exports, notarizes, staples, and creates a DMG. Helper/Widgets capabilities are enabled only with a valid Team configuration. Regular users do not need this target. |

The app targets macOS 12 or later. To build it, use a Mac with full Xcode 26 or newer, including Icon Composer. Command Line Tools alone are insufficient. `make` and `make build` are aliases for `make local`:

```bash
git clone https://github.com/DPCau/moni-lite.git
cd moni-lite
make local
```

The internal Xcode project, scheme, and target remain named `Stats`; public products are `MoniLite.app` and **Moni Lite**. `make local` does not install or launch the app, enable Remote, or change system settings.

## Network access and privacy

Moni Lite itself has no telemetry, analytics, background update polling, or upstream update-service calls. The remaining external endpoints and their purposes are:

- **In-app updates** (only after the user clicks **Check for Updates**): access the public GitHub Releases API and the same release's `MoniLite.zip` and `SHA256SUMS` download URLs over HTTPS, validating allowed domains and the final URL after redirects; there is no background polling.
- **Network module**: `https://ip.mac-stats.com` looks up the public IPv4/IPv6 address through a legacy external service; `https://captive.apple.com` is the default connectivity probe.
- **Remote module** (off by default): only after an explicit user login and authorization may it connect to `https://api.system-stats.com`, `https://oauth.system-stats.com`, `wss://broker.system-stats.com:8084/mqtt`, and `https://app.system-stats.com`. If authorized, it can upload system metrics to System Stats; if remote control is also enabled explicitly, it can receive commands such as sleep, restart, and key presses. Server-side identifiers still use the `stats/<device-uuid>/...` topic prefix and the `stats` OAuth client ID.
- **Remote authorization is not an installation entry**: manual download, unzip, and drag-to-Applications provides local monitoring without a System Stats account or any Remote authorization script. Manual installation does not enable Remote.

You can block these hosts with a network filter if you do not want in-app updates, public-IP lookup, connectivity checks, or Remote.

## Uninstall

Quit Moni Lite and move `/Applications/MoniLite.app` or `~/Applications/MoniLite.app` to the Trash. A manual installation does not create a privileged SMC helper or system LaunchDaemon.

If you separately enabled the optional Remote login item, remove `~/Library/LaunchAgents/com.dpcau.monilite.plist` and its System Stats credentials from your login keychain. This is unrelated to installing or removing the preview itself.

## Credits and license

Based on [Stats](https://github.com/exelban/stats) by Serhiy Mytrovtsiy (© 2019), distributed under the [MIT License](LICENSE). Moni Lite is independently maintained by [DPCau](https://github.com/DPCau) and contributors.

The app bundle includes these license texts under `MoniLite.app/Contents/Resources/Licenses/`: `LICENSE` (Moni Lite / Stats MIT), `LICENSE.txt` (LevelDB BSD), and `Snappy-LICENSE.txt` (Snappy BSD).

### Stats translators and language contributors

Thanks to the translators and language contributors inherited from Stats; the complete list of names is maintained in the [Chinese README](README.md).
