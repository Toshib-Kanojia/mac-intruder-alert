# Mac Intruder Alert

When someone types a wrong password at your Mac's lock screen, this silently takes their photo and sends a push notification to your phone within about 4 seconds:

> **Intruder alert**
> Wrong password on My MacBook at 19:15:53
> Wi-Fi: CoffeeShop-5G
> Location: within 35 m (tap to open map)
> IP: 203.0.113.7, Bengaluru, Karnataka, IN (Example ISP)
> 📎 intruder.jpg

Tapping the notification opens the location in Google Maps.

### Works offline

Taking the photo and location doesn't need internet. Each alert is saved to `captures/pending/` before it's sent. If the Mac is offline, the alert waits there, and the watcher tries again every 20 seconds. As soon as the Mac is back online, it sends the alert, titled **Intruder alert (delayed)**. The alert shows when the attempt happened and where the Mac was then. It also shows where the Mac is *now* (Wi-Fi, location and IP), and the map opens at the current position. Queued alerts survive restarts.

To simulate being offline: `NTFY_SERVER=http://127.0.0.1:9 ./watcher.sh --test` leaves a test alert in the queue, and the running watcher sends it.

## How it works

| Piece | What it does |
|---|---|
| `watcher.sh` | A LaunchAgent that streams the unified log for loginwindow's `INCORRECT password` message, which appears only when the lock screen rejects a typed password. It queues each alert, then sends it, retrying while the Mac is offline. |
| `snap.swift` | Takes one photo with the built-in camera. Packaged as a hidden, signed app (`IntruderSnap.app`) and run as its own launchd job, so macOS asks for camera permission for *it* rather than for a shell. |
| `locate.swift` | Gets the location and Wi-Fi name. Packaged as a hidden app (`IntruderLocate.app`), because Location Services only prompts apps, and macOS reveals the Wi-Fi name only to apps that were opened, not background jobs. |
| [ntfy.sh](https://ntfy.sh) | Delivers the push notification and photo to your phone. No account needed. |
| [ipinfo.io](https://ipinfo.io) | Public IP, city and ISP. Used as a fallback location. |

Why not watch `opendirectoryd`'s "Authentication failed" messages? macOS logs them automatically every time the screen locks and unlocks, so you'd photograph yourself instead of the intruder.

## Setup

Requirements: macOS with Xcode Command Line Tools (`xcode-select --install`). Tested on macOS 26.

1. Clone and install:
   ```bash
   git clone https://github.com/Toshib-Kanojia/mac-intruder-alert.git ~/mac-intruder-alert
   cd ~/mac-intruder-alert && zsh install.sh
   ```
2. Click **Allow** when macOS asks for **camera** and **location** access.
3. Install the official **ntfy** app on your phone (by Philipp Heckel, on the App Store or Google Play). Subscribe to the topic that `install.sh` prints, and leave the server as `ntfy.sh`.
4. Send a test alert:
   ```bash
   ./watcher.sh --test
   ```
5. Real test: lock the screen (Ctrl+Cmd+Q), type a wrong password, and wait 10 seconds before unlocking.

To remove it: `zsh uninstall.sh`.

## Privacy notes

- Your ntfy topic is effectively a password: anyone who knows it can read your alerts. `install.sh` generates a random one in `config.env`, which git ignores.
- Photos and messages pass through ntfy.sh unencrypted, and attachments expire after a few hours. To keep them private, self-host ntfy or swap in another push service.
- Photos and location files are also kept locally in `captures/`.
- Make sure photographing people who use your device is lawful where you live.

## Limitations

- Works only while you're logged in (screen locked or asleep). It can't catch attempts after a restart, before login.
- Failed Touch ID attempts don't trigger it, only typed passwords.
- It depends on an undocumented loginwindow log message, which a macOS update could change.
- The camera's green light turns on. That's hardware and can't be disabled.
- Re-running `install.sh` rebuilds the helpers, so macOS asks for camera and location access again. If an alert ever says camera permission was reset, unlock and click **Allow**.

## Why the helpers are `.app` bundles

An earlier version embedded a bundle ID in a bare `snap` binary and kept an `Info.plist` next to it. macOS's permission system then treated the whole project folder as the app. The folder is unsigned and changes with every photo, so after a while macOS decided the camera permission no longer applied and asked again, but only after you logged back in. So the intruder was never photographed. Packaging each helper as a properly signed `.app` gives it a stable identity.
