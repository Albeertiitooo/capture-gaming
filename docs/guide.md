# Capture Gaming user guide

## Xbox Remote

1. Enable Remote Features on the console. For the first test, connect both devices to the same network.
2. Select **Xbox Remote → Sign in with Microsoft**. Open the Microsoft page from the app. Enter only the code displayed in your own app and review the permissions. Keep the code private.
3. Choose your console. Select **Xbox** if your controller is paired with the console, or **Mac** if paired with the computer.
4. Start at **1080p HQ** and click **Connect** or **Wake & Connect**. This may wake your console. Allow local network access if prompted. Try **720p HQ** if the stream stutters.
5. Use **Disconnect** to end the stream. **Sign out** clears the app session. Switching sources stops playback and keeps your session.

With **Remember me on this Mac** enabled, the app saves a Microsoft refresh token in the login Keychain. It never asks for your Microsoft password. Use **Sign out** to remove the saved token and last console selection. Microsoft browser cookies are separate. A new locally signed build may prompt for Keychain access again.

The console list refreshes when you return to Xbox Remote. The last connected console is selected when available. Starting Remote Play can wake a console in connected standby if Remote Features are enabled. A fully powered-off console may require local power-on. Merely opening the app does not start a stream.

## USB capture

Connect Xbox HDMI out to the capture card's HDMI input. Connect the card to a USB 3 port on your Mac. Start with 1080p at 60 Hz, SDR and uncompressed stereo. Choose the Mac speakers in macOS Sound settings.

Select **USB / Capture**, choose the card under both **Video** and **Audio**, then click **Connect**. The video device uses macOS Camera permission and the audio input uses Microphone permission. Select the card's audio input to avoid feedback from a live microphone.

If you see no video, close other capture apps, check the cable, refresh the device list and test the Xbox dashboard. If audio fails, try **No audio** to isolate the issue. Choose **System** for the standard monitor. Manual buffering at 12, 24 or 48 ms targets a stereo queue at 48 kHz. Stop playback before changing it. Increase the buffer if you hear dropouts.

## Updates

Version 0.7.0 and later try GitHub anonymously first. Public releases need no GitHub credentials. If upgrading from 0.6.x without a configured token, install 0.7.0 manually once. To use the private repository, follow the steps below.

1. Place the app in a writable Applications folder. Open **Updates → Check now**. If private access is required, follow the GitHub link.
2. On GitHub, create a fine-grained personal access token limited to **Albeertiitooo/capture-gaming**, with **Contents → Read-only**. Leave other optional permissions off. Choose an expiration date. Keep the token private.
3. Paste it only in the app's secure field. Choose **Save & Check**. The app keeps this credential separate from Microsoft in the login Keychain. **Remove GitHub access** deletes the local copy. Revoke the token on GitHub if no longer needed.
4. Leave **Check for updates at launch** enabled or use **Check now**. Only a newer stable GitHub release with a CaptureGaming.zip asset qualifies. A commit alone does not create an update.
5. Stop playback and choose **Install & Restart**. The app checks the GitHub asset digest, bundle ID, version and local code signature before exchanging the bundles. If Launch Services refuses the new app, it attempts to restore the previous one. This does not detect a subsequent crash.

This distribution trusts the GitHub release publisher. The ad hoc signature and GitHub checksum do not provide independent publisher authentication. No global security settings are changed. If a folder is read-only or access expires, use the manual download or renew your read-only access.

## Image and performance

| Shortcut | Action |
| --- | --- |
| ⌘K | Show or hide controls |
| ⇧⌘M | Mute USB audio |
| ⇧⌘D | Copy up to 30 seconds of diagnostic samples to the clipboard |

Open **Settings → Picture**. The mode and CAS slider persist across launches. The split view starts off.

| Mode | Effect |
| --- | --- |
| Direct | Unfiltered source with standard display scaling |
| Clean | Softens small brightness variations while preserving stronger edges |
| Enhanced | Gentle cleanup plus a luma adaptation of AMD FidelityFX CAS |
| Ultra | Adds mild contrast and saturation to adaptive sharpening |
| Auto | Adjusts strength by source height and smoothed H.264 quantization when available. Other formats use a fixed compression estimate. |

Start with Enhanced at 45%. Lower CAS if text shows bright fringes. **Before / After** puts the original on the left and the selected mode on the right, with a thin mint divider. Spatial scaling pauses for this comparison. Processed modes use MetalFX for inputs up to 1080p when the view is at least 5% larger, up to 2× per axis. The filters also work at native 1440p. They require the Metal NV12 path. Core Image fallback displays the original. No frames are generated.

For Series S, compare the same moving scene with **1080p HQ** and **1440p** in Direct. Try **Prefer H.265** on a separate connection. H.264 remains available during negotiation. The console decides what to send. Check the actual codec, resolution, drops and GPU time before choosing. A 4K TV setting does not guarantee a 1440p stream. If HEVC negotiation fails, disconnect and clear the toggle.

Presented fps depends on display callbacks and can drop when the window is obscured. GPU time measures rendering. RTT measures network round trips. Neither measures end-to-end delay. To compare apps, film the same counter on a reference display and your Mac together at 240 fps. Each camera frame corresponds to about 4.17 ms. Repeat under the same conditions.

Diagnostics may include device names. Review copied text before sharing. Never commit account details or sign-in codes.

[Back to installation](../README.md#install-or-update)
