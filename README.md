<p align="center"><img src="Assets/AppIcon.png" width="124" alt="Capture Gaming controller and play button"></p>

<h1 align="center">Capture Gaming</h1>
<p align="center">Play Xbox on your Mac over Remote Play or an HDMI capture device.</p>
<p align="center"><strong>Apple Silicon · macOS 26+ · Beta</strong></p>
<p align="center"><a href="https://github.com/Albeertiitooo/capture-gaming/releases/latest/download/CaptureGaming.zip"><strong>Download Capture Gaming for Mac</strong></a> · <a href="https://github.com/Albeertiitooo/capture-gaming/releases/latest">Release notes</a> · <a href="docs/guide.md">User guide</a></p>

## Updates

From 0.7.0, **Updates** checks public releases without a token. If the repository is private, configure read-only access once. The app can check at launch. Choose **Install & Restart** between games to install a newer stable release. See the [setup guide](docs/guide.md#updates).

## Install or update manually

1. Download **CaptureGaming.zip** from the link above while signed into GitHub.
2. Double-click the ZIP in Finder. It contains only **Capture Gaming.app**.
3. Quit any running copy. Drag the app into **Applications** and open it. For updates, replace your previous copy when ready.

You can also run the app directly from Finder. No installer or Terminal command is required. GitHub's automatic **Source code** downloads are for developers.

### If macOS cannot verify the developer

This beta is signed locally and has not been notarized by Apple. Only continue if you trust this release and have verified the download.

1. Try to open **Capture Gaming** once, then dismiss the warning.
2. Open **System Settings → Privacy & Security** and scroll to **Security**.
3. Find the warning for **Capture Gaming**, click **Open Anyway**, authenticate if prompted and confirm **Open**.

This creates an exception for the app. Leave your Mac's global security settings enabled. If macOS reports malware, damage or a modified app, stop and check the download instead. If the button is unavailable, see [Apple's instructions](https://support.apple.com/en-us/102445).

### Verify the download

Compare the output of the following command with the SHA-256 printed in the release notes. Adjust the path if you saved the ZIP elsewhere.

```bash
shasum -a 256 ~/Downloads/CaptureGaming.zip
```

### Terminal alternative for a verified copy

If you see **“Capture Gaming” Not Opened** because Apple cannot verify the app, try **Open Anyway** first. If you prefer Terminal, first confirm that the ZIP matches the release SHA-256 and that you moved the app to **Applications**. Then run the following command and reopen the app in Finder.

```bash
xattr -d com.apple.quarantine "/Applications/Capture Gaming.app"
```

This removes the quarantine flag from this copy of Capture Gaming only. It skips the download warning for this app. It does not scan the app or change Gatekeeper settings system-wide. If you see a malware or damage warning, the checksum differs, or the command fails, stop. Do not retry with `sudo`.

## Choose a source

| Source | Video | Controller and sound |
| --- | --- | --- |
| **Xbox Remote** | Sign into Microsoft and select your console. Video is received through WebRTC. | Choose a controller paired with the console or the Mac. Sound follows macOS. |
| **USB / Capture** | Connect the console's HDMI output to your capture device and its USB cable to the Mac. | Keep the controller paired with Xbox. Select the capture device's USB audio input. |

Start with **1080p HQ** and **Direct**. Try **1440p** and **Prefer H.265** separately before connecting. Check the received size and codec in the live statistics. **Settings → Picture** offers Direct, Clean, Enhanced, Ultra and Auto. Use **Before / After** for a split view. MetalFX scales smaller sources automatically in processed modes. **⌘K** hides or restores controls.

## Tested and pending

Local checks cover synthetic frames, scaling dimensions, audio buffering, WebRTC delivery, local offers and package signing. GPU timing, console codec selection, MS2131 capture and end-to-end delay need hardware verification. The standalone developer probe in `scripts/AppleTest.swift` is excluded from playback and the distributed app.

## Development

Use an Apple Silicon Mac with macOS 26 or newer, Swift and the macOS 26 SDK or newer. The first build downloads WebRTC M157 and verifies the archive against the pinned SHA-256.

```bash
git clone https://github.com/Albeertiitooo/capture-gaming.git
cd capture-gaming
./build.sh
open "Capture Gaming.app"
```

Run `./scripts/package.sh` to build, test and unpack a single-app ZIP locally. To publish, update the version and build number in `Info.plist`, add `docs/vX.Y.Z.md`, commit on `main` and run `./scripts/publish.sh` with GitHub CLI authenticated. For an intentionally public repository, pass `--public` as the first argument. The script checks repository visibility, pushes the commit and tag, and publishes **CaptureGaming.zip**. A commit alone does not publish an app.

| Files | Role |
| --- | --- |
| `Play.swift`, `Audio.swift` | Controls, USB capture and audio monitoring |
| `Native.swift`, `Bridge.swift`, `Core/` | Xbox session, controller and WebRTC video delivery |
| `Updates.swift`, `Release.swift`, `Vault.swift` | Release checks, installation and Keychain |
| `FramePipeline.swift` | Latest-frame delivery, NV12 conversion pool and presentation counters |
| `Screen.swift`, `Picture.swift`, `Video.swift`, `Spatial.swift` | Metal rendering and optional MetalFX spatial upscaling |
| `Assets/AppIcon.png`, `scripts/icon.sh`, `scripts/PackIcon.swift` | App artwork and standard macOS icon sizes |

## Credits

Unofficial client. Capture Gaming is independent of Microsoft and Xbox. The native client adapts [iGreenLight](https://github.com/andreencar/iGreenLight/tree/4ce8d13197eafbbc1e4caa9951bd72b62f96748e) and Greenlight under MIT. WebRTC comes from [stasel/WebRTC 157.0.0](https://github.com/stasel/WebRTC/releases/tag/157.0.0). See [third-party notices](Licenses/).
