<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/moni-lite-mark-dark.svg">
    <img src="docs/moni-lite-mark-light.svg" width="132" alt="Moni Lite">
  </picture>
</p>

<h1 align="center">Moni Lite</h1>

<p align="center">Monitor CPU, memory, network, and sensors in the macOS menu bar.</p>

<p align="center"><a href="README.md">中文</a></p>

> **Moni Lite preview · macOS 12+**
>
> [Releases](https://github.com/DPCau/moni-lite/releases) · [Source repository](https://github.com/DPCau/moni-lite) · [Issues](https://github.com/DPCau/moni-lite/issues)
>
> [In-app updates](#in-app-updates) are supported from v0.2.0 onward. Preview builds are ad-hoc signed and not notarized by Apple.
>
> **v0.2.6 (build 8)** adds a 26 pt Balanced mode for Sensors and switches the Three-digit network display to the 10 pt light system font. See Releases for available downloads.

## Interface preview

![Balanced sensors alongside the Three-digit network display, from 9.9 W to 100 W in light and dark appearances](docs/screenshots/monilite-balanced-speed.png)

The actual menu bar widgets are rendered offscreen with sample readings. The units and network speeds stay in place as power crosses from 9.9 W to 10 W and from 99 W to 100 W.

![Moni Lite v0.1.0 local preview package showing the English Setup welcome screen in dark mode](docs/screenshots/monilite-setup-dark-en.png)

This screenshot shows the English Setup welcome screen from the v0.1.0 local preview package (`build/local/MoniLite.app`) in dark mode. It is a setup-window preview, not a live menu bar monitoring screenshot.

## Install or perform the first manual upgrade

1. Open the [Releases list](https://github.com/DPCau/moni-lite/releases), choose a published preview, and download `MoniLite.zip` and `SHA256SUMS` into the same folder. From v0.2.0 onward, the updater downloads and verifies `MoniLite.zip.sig` automatically.
2. In the download directory, check the archive. Continue only if the output is `MoniLite.zip: OK`:

   ```bash
   shasum -a 256 -c SHA256SUMS
   ```

3. Unzip `MoniLite.zip`, then move `MoniLite.app` to `/Applications` or `~/Applications`. Keep it in one of those locations to enable in-app updates from v0.2.0 onward.
4. Open Moni Lite from Applications. No terminal script or additional authorization is needed.

**Security note:** Preview packages are ad-hoc signed and not notarized by Apple. Gatekeeper may show an unidentified-developer warning on first launch. That warning is not a malware verdict. Only if you trust this repository's release page and the SHA-256 matches should you allow the app from **System Settings → Privacy & Security** using the option your macOS version provides. Do not disable Gatekeeper globally, strip quarantine with `xattr`, or force installation with `sudo`. If macOS reports that the app is damaged or contains malware, or offers no way to allow it, stop and remove it.

**Upgrading from v0.1.0?** It has no updater. Quit the old app and install v0.2.0 or later manually once, following the steps above.

<a id="in-app-updates"></a>

## In-app updates (from the v0.2.0 preview)

> **Upgrading from v0.2.0 / v0.2.1 to v0.2.2:** The old updater still handles this upgrade, so you may need to replace the app manually in Finder or open System Settings yourself. The new recovery guidance starts with updates from v0.2.2 to the next version.

1. Open Settings and click **Check for Updates**. Moni Lite shows the new version, size, and release notes without opening a browser. Preview builds include prereleases.
2. Click **Download update**. Moni Lite checks the Ed25519 release signature against its pinned public key, verifies the ZIP size and SHA-256, then checks the bundle ID, version, system requirements, architecture, and code signature. You can cancel the transfer. Packages that fail verification cannot be installed.
3. Choose **Install and Restart** and confirm. A separate process verifies the package again before quitting the old app, replacing it, and starting the new version.
4. If macOS blocks the launch, the v0.2.2 updater can offer **Open Privacy & Security**, a retry, or a rollback. Use **Open Anyway** only for an unverified-developer warning after checking the source and checksum. Stop if macOS reports damage or malware.
5. The updater also checks whether you started the new version manually. It keeps a backup if it cannot confirm the outcome.

Keep `MoniLite.app` directly in a writable `/Applications` or `~/Applications` folder. If macOS runs it from a temporary read-only location, the updater verifies its original installation first. Use **Show in Finder** to install manually if the original cannot be identified, is outside those folders, uses a symlink, or cannot be replaced in place.

The independent signature authenticates the release key, not Apple notarization. macOS may still show a security prompt. The updater preserves quarantine and does not use administrator privileges or a privileged helper.

**Local package management (v0.2.5):** In Settings, the row below **Check for Updates** shows the package count and size. Choose **Manage…** to filter by version or status. Confirm an individual move to the Trash, or clean up only old and duplicate packages in the filtered list. The last cached copy of the current version requires individual confirmation. In-use, pending, and unidentified packages are protected. Viewing and cleaning up packages works offline without checking for updates.

**Show Cache in Finder** locates `~/Library/Caches/com.dpcau.monilite/Updates/`. Only ZIPs and extracted copies downloaded by the app are managed here, not browser downloads, installed apps, or rollback backups. Files in the Trash can still occupy disk space. Unlike opening the manager, checking for updates again discards the previous verified download from the same session and automatically removes old and duplicate packages older than 24 hours.

## Scope and limitations

- Menu bar monitors: CPU, GPU, memory, disk, network, battery, Bluetooth, sensors, and clock.
- Fan readings are available when exposed by the Mac. The preview does not bundle the privileged SMC helper and does not support fan speed or mode control.
- Desktop widgets are not included. The 2×2 menu bar layout is planned, not implemented.
- This preview targets stable releases of macOS, not developer or public betas.
- Sensors, SMC keys, available modules, and performance may differ between Macs.

## FAQs

### Why does macOS say the developer cannot be verified?

Verify the source and SHA-256 first. If the source is trusted, follow the macOS security prompt under **System Settings → Privacy & Security** to allow this launch; the **Open Privacy & Security** button in v0.2.2 only opens Settings, so you still confirm and allow it yourself. Do not disable system security. Do not bypass a damaged-app or malware warning.

### Fan control

The preview has no privileged SMC helper. Fan readings are read-only and fan speed or mode cannot be changed. Legacy upstream fan control is outside this preview's validation and support scope.

### Why are there no desktop widgets?

Desktop widgets need an Apple Team ID and an App Group. This preview bundles neither the extension nor the App Group entitlement.

### Menu bar icons are missing

Recent macOS versions expose a **System Settings → Menu Bar** privacy control. Allow Moni Lite there and confirm that at least one module and its icon are enabled.

### Wi-Fi name shows Unknown

Reading the Wi-Fi name requires Location Services access. Allow Moni Lite under **System Settings → Privacy & Security → Location Services**, then relaunch the app.

### How can I reduce resource usage?

Disable modules you do not need. Sensors and Bluetooth generally cost more than basic CPU or memory monitoring. Actual resource use varies by Mac and enabled modules.

### How do I adjust menu bar widths?

- **Settings → Module widths**: adjust CPU, GPU, and other modules whether combined or separate. **Apply to all modules** applies a preset without resetting widget settings.
- **A module → Widgets**: set the module and each enabled widget separately. For example, tighten just the gap between the network indicator and its speed.
- **Settings → Combined modules**: set outer padding (0–32 pt per side) and spacing between modules. These controls do not change the system spacing between standalone macOS icons.

**Automatic** keeps the default padding. **Fit content** or **1 pt** removes spare space without clipping text or charts. Choose 48, 64, 80, or 96 pt, or enter **1–320 pt** under **Custom**. Widths expand as needed to show the content and respect individual widget widths.

When the speed widget uses the **Automatic** unit, enable **Static width** in its settings to reserve a stable text slot for common automatic-unit strings and reduce jumps between values such as `999 KB/s` and `1.0 MB/s`. If a live value exceeds the reserved slot, the widget expands instead of clipping it; fixed units are unaffected.

Choose **Network → Speed → Display mode → Three-digit display** for a separate, left-aligned readout. Each row has four places for the number and one for the unit: `1.00B`, `10.3M`, `108 K`, `1010K`. Upload and download scale independently at multiples of 1024 using the network's byte or bit base. The regular fixed unit, **Units**, and **Static width** settings do not affect this mode. An idle connection reads `0.00B` in byte mode; a missing sample reads `—`.

The readout uses the **10 pt light system font**. Units stay in a fixed column, and four-digit values (1000–1023) use a fixed position for each digit. Content stays **39 pt** wide with dots, arrows, or letters, or **32 pt** with **None**. Show one or both directions, with one symbol per row on the left or right. To keep the dots colored even at low speeds, set **Colorize** under **Pictogram** to **Constant**. To remove extra padding, set both the widget and module widths to **Fit content**.

**Sensors → Stack → View mode → Balanced** (v0.2.6) stacks readings in their existing order, two per column, and vertically centers a final unpaired reading. Typical power and temperature readings use **26 pt** columns and the 10 pt light system font. Two-digit integers keep their natural width. Values like `9.9` and `100` use narrower digits without losing precision. The left edge, units and adjacent columns stay fixed across `9.9W → 10W` and `99° → 100°`. Other units, negative values and longer readings can widen their own column to avoid clipping.

Switching back restores the regular monospaced font, alignment and static width settings. If you previously set a 30 pt minimum, choose **Fit content** for both the widget and the module to remove the extra space.

**Compact left alignment (v0.2.5):**

- Speed: choose **Two rows**, left-side **Dots**, automatic units, and left-aligned values. Enable **Value**, **Units**, and **Static width**. Numbers and units occupy separate columns, typically **44 pt** in total. If you still see extra space, check the widget and module minimum widths or choose **Fit content**.
- Sensors: for a power and temperature pair, try **Two rows**, **Monospaced font**, left alignment, and a **Custom** widget width of **30 pt**. Leave the sensor's **Static width** off if shown. Longer readings expand the column rather than getting clipped.

### Does Moni Lite install updates in the background?

No. It contacts the update service only when you click **Check for Updates** and asks you to confirm before installing. See [In-app updates](#in-app-updates).

### How should I report a problem?

Search [existing issues](https://github.com/DPCau/moni-lite/issues?q=is%3Aissue) first, then use the [bug report template](https://github.com/DPCau/moni-lite/issues/new?template=bug_report.yml). Include the Moni Lite version or commit, macOS version, Mac model and chip, and reproduction steps. Redact personal information and credentials from any logs or crash reports before posting.

## Building from source

Choose the build path that matches your needs:

| Path | Purpose | Apple developer identity | Result and boundary |
| --- | --- | --- | --- |
| `make local` | Local use and offline validation | Not required | Builds from a temporary source copy and outputs `build/local/MoniLite.app` and `build/local/MoniLite.zip`. Ad-hoc signed with the privileged SMC helper and Widgets extension removed, so fans are read-only and desktop widgets are absent. |
| GitHub `vX.Y.Z` tag | Preview release | Not required | Runs `make local` on a macOS runner, verifies the unpacked app and ZIP, and creates an **unpublished draft prerelease** containing only `MoniLite.zip` and `SHA256SUMS`. The workflow creates no update signature and does not publish; a maintainer must verify the draft, sign and verify with the existing keychain, upload the independent `MoniLite.zip.sig`, and only then publish. |
| `make release DEVELOPMENT_TEAM=...` | Maintainer signed and notarized pipeline | Required: 10-character Team ID, Developer ID, and notarization credentials | Bumps the build number, archives, exports, notarizes, staples, and creates a DMG. Helper/Widgets capabilities are enabled only with a valid Team configuration. Regular users do not need this target. |

Draft-package verification, Ed25519 signing and verification with the existing keychain, replacing the CI draft notes, uploading `MoniLite.zip.sig`, and pre-publication checks are documented in [docs/releasing.md](docs/releasing.md). Do not publish a release before its independent signature is uploaded; the in-app updater will reject it.

The app targets macOS 12 or later. To build it, use a Mac with full Xcode 26 or newer, including Icon Composer. Command Line Tools alone are insufficient. `make` and `make build` are aliases for `make local`:

```bash
git clone https://github.com/DPCau/moni-lite.git
cd moni-lite
make local
```

The internal Xcode project, scheme, and target remain named `Stats`; public products are `MoniLite.app` and **Moni Lite**. `make local` does not install or launch the app or change system settings.

## Network access and privacy

Moni Lite itself has no telemetry, analytics, background update polling, or upstream update-service calls. The remaining external endpoints and their purposes are:

- **In-app updates** (only after the user clicks **Check for Updates**): access the public GitHub Releases API and the same release's `MoniLite.zip`, `SHA256SUMS`, and `MoniLite.zip.sig` URLs over HTTPS, validating allowed domains and the final URL after redirects and verifying the independent release signature locally with the pinned Ed25519 public key; there is no background polling.
- **Network module**: `https://ip.mac-stats.com` looks up the public IPv4/IPv6 address through a legacy external service; `https://captive.apple.com` is the default connectivity probe.

You can block these hosts with a network filter if you do not want in-app updates, public-IP lookup, or connectivity checks.

## Uninstall

Quit Moni Lite and move `/Applications/MoniLite.app` or `~/Applications/MoniLite.app` to the Trash. A manual installation does not create a privileged SMC helper or system LaunchDaemon.

## Credits and license

Based on [Stats](https://github.com/exelban/stats) by Serhiy Mytrovtsiy (© 2019), distributed under the [MIT License](LICENSE). Moni Lite is independently maintained by [DPCau](https://github.com/DPCau) and contributors.

The app bundle includes these license texts under `MoniLite.app/Contents/Resources/Licenses/`: `LICENSE` (Moni Lite / Stats MIT), `LICENSE.txt` (LevelDB BSD), and `Snappy-LICENSE.txt` (Snappy BSD).

### Stats translators and language contributors

Thanks to the translators and language contributors inherited from Stats; the complete list of names is maintained in the [Chinese README](README.md).
