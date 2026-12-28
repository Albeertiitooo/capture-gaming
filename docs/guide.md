# Capture Gaming user guide

## Native Xbox

1. Enable Remote Features on the console. For the first test, connect both devices to the same network.
2. Select **Native Xbox → Sign in with Microsoft**. Open the Microsoft page from the app. Enter only the code displayed in your own app and review the permissions. Keep the code private.
3. Choose your console. Select **Xbox** if your controller is paired with the console, or **Mac** if paired with the computer.
4. Start at **1080p HQ** and click **Play**. This may wake your console. Allow local network access if prompted. Try **720p HQ** if the stream stutters.
5. Use **Disconnect** to end the stream. **Sign out** clears the app session. Switching away from this source also signs you out of the app.

The native client uses Microsoft's device sign-in flow, including offline access for token renewal during the session. Tokens are held in memory. The browser's Microsoft session is separate. Microsoft services are still needed to start a local game session.

## USB capture

Connect Xbox HDMI out to the capture card's HDMI input. Connect the card to a USB 3 port on your Mac. Start with 1080p at 60 Hz, SDR and uncompressed stereo. Choose the Mac speakers in macOS Sound settings.

Select **USB**, choose the card under both **Video** and **Audio**, then click **Connect**. The video device uses macOS Camera permission and the audio input uses Microphone permission. Select the card's audio input to avoid feedback from a live microphone.

If you see no video, close other capture apps, check the cable, refresh the device list and test the Xbox dashboard. If audio fails, try **No audio** to isolate the issue. Choose **System** for the standard monitor. Manual buffering at 12, 24 or 48 ms targets a stereo queue at 48 kHz. Stop playback before changing it. Increase the buffer if you hear dropouts.

## Window capture

Open the game in Starfold or a separate browser window. Select **Window → Choose window** and share just that window through macOS. Leave it unminimized. Keep unrelated tabs and sensitive content out of the shared window. Protected content can appear black.

The original client handles sound and controls. If the controller stops responding, return focus to that client. **Stop** ends local window capture only. This extra capture step can introduce delay.

## Image and performance

| Shortcut | Action |
| --- | --- |
| ⌘K | Show or hide controls |
| ⌘I | Switch between Direct and 30 → 60 |
| ⇧⌘M | Mute USB audio |
| ⇧⌘D | Copy up to 30 seconds of diagnostic samples to the clipboard |

**Direct** prioritizes the latest image. Try 15–25% sharpness for a soft source. **30 → 60** assumes 30 distinct game frames per second. It samples roughly every other frame of a 60 Hz feed and does not detect duplicates. Use Direct for native 60 fps games. Interpolation can distort moving objects, text and scene cuts, and can delay your view of controller actions.

**Auto** attempts Apple interpolation and can fall back to Metal Flow. **Apple** reports any failure and returns to Direct. **Metal** selects the block-based interpolator. Stop playback and choose **Settings → Test Apple** to check 1080p, 720p and 540p with synthetic images. These tests do not change stream resolution.

Presented fps depends on display callbacks and can drop when the window is obscured. GPU time measures rendering. RTT measures network round trips. Neither measures end-to-end delay. To compare apps, film the same counter on a reference display and your Mac together at 240 fps. Each camera frame corresponds to about 4.17 ms. Repeat under the same conditions.

Diagnostics may include device names. Review copied text before sharing. Never commit account details or sign-in codes.

[Back to installation](../README.md#install-or-update)
