# MirrorDock

**Your Android phone, on your Mac — over USB, Wi-Fi, or from the other side of the world.**

![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-blue)
![scrcpy 5.x](https://img.shields.io/badge/scrcpy-5.x-blue)
![no root](https://img.shields.io/badge/root-not%20required-brightgreen)
![license MIT](https://img.shields.io/badge/license-MIT-green)

MirrorDock is a small native macOS app that turns a cheap Android phone into a second
screen on your desk. It drives [scrcpy](https://github.com/Genymobile/scrcpy) for you:
it finds the phone, keeps the connection alive, tunes the picture to your network, forwards
notifications to macOS, and pins the mirror into a phone-shaped frame so it reads like a
device instead of a loose window.

Nothing is patched, nothing is rooted, no account is needed.

---

## What it does

| | |
|---|---|
| **Adaptive quality** | Measures the link before connecting — round-trip time plus real throughput — then picks Fast, Balanced or Sharp. While you mirror it watches scrcpy's own framerate and dropped-frame counter and steps down before you notice stutter. |
| **Live framerate** | The actual fps is on screen next to the connection badge, so "is it lagging?" has a number. |
| **Live connection panel** | A highlighted panel names both devices, the transport (USB, Wi-Fi or Internet), latency, measured throughput, fps, dropped frames and the current resolution and bitrate — the same summary appears on the phone. |
| **Connection animation** | A Mac and a phone sit on the hero card with a line drawing itself between them, rings pulsing outward and a spark running along the link; the pair blooms once and shows a tick when the phone attaches. |
| **Steps aside** | As soon as the mirror is up, MirrorDock minimises itself and leaves the phone on your desktop. It comes back from the Dock. |
| **Phone screen stays dark** | The phone's own display is switched off for the whole mirror session and the device is held awake so the link cannot sleep. It is fixed, not a setting, so it cannot be left in the wrong state. |
| **Phone notifications on the Mac** | Android notifications arrive as macOS notifications with the app name, over the same ADB link. No cloud, no account. |
| **One short key** | The phone app shows a 20-character key. Paste it on the Mac and it connects — the key carries the phone's addresses, so there is nothing to look up. |
| **Cable-free** | USB once, then Wi-Fi forever. Automatic Wi-Fi failover if the cable is pulled mid-session. |
| **Phone side knows** | The companion app says "Connected to *your Mac*" while a session is live. |
| **Audio that works** | AAC through the phone's hardware encoder with a deeper buffer — the default Opus path on a low-end phone crackles. |
| **Drag it anywhere** | The mirror is a normal window with a title bar; pin it to the frame and it follows the app window when you move it. |

---

## Install

Download **`MirrorDock-2.2.4.dmg`** from [Releases](https://github.com/ahasnimsandu/MirrorDock/releases),
open it, and drag MirrorDock into Applications. Everything it needs — `adb`, `scrcpy`, its
shared libraries and the device-side server — is inside the app. No Homebrew, no terminal.

The build is ad-hoc signed, so the first launch needs one command:

```bash
xattr -dr com.apple.quarantine /Applications/MirrorDock.app
```

Requires macOS 13 or later on Apple Silicon. The bundled tools are arm64.

**Optional but recommended:** install `MirrorDockLink.apk` on the phone. It shows the pairing
key, the addresses, and the notification switch. Mirroring itself works without it.

---

## Quick start

1. **Phone:** Settings → About phone → tap *Build number* 7×, then Developer options →
   **USB debugging**.
2. **Plug in.** Android asks *"Allow USB debugging?"* — tap **Allow**. MirrorDock shows a
   banner with these exact steps if the phone is waiting for the tap. **USB tethering is not
   needed**; only debugging access.
3. **MirrorDock → Start mirroring.** It measures the link, picks a preset and opens the phone.

Then, for no cable at all: press **Enable over Wi-Fi** once while the cable is attached.
Unplug. From then on, paste the key (or the address) and connect.

---

## Connecting from far away

The key contains the phone's local address and, when present, its private VPN address.
Both devices need a route to each other; that is what makes a remote connection fast instead
of a video stream squeezed through a relay.

**Recommended: Tailscale** (free for personal use, direct WireGuard link, no port
forwarding, typically 20–60 ms across a country).

1. Install Tailscale on the phone and on the Mac, sign into the same account.
2. Open MirrorDock Link on the phone and copy the key — it now includes the `100.x` address.
3. Paste the key in MirrorDock and press **Connect with key**.

The key is decoded locally; nothing is uploaded anywhere. If you prefer a plain network,
type `ip:5555` in the address field instead — but never forward port 5555 to the public
internet, because ADB over TCP does not re-authenticate.

**What MirrorDock will not do:** it does not run its own relay server, and it cannot. A
relay would put every frame through a third party, which is exactly the lag you do not want.
Direct routes are the fast ones.

---

## Phone app

`MirrorDockLink.apk` shows:

- **Connection status** — "Connected to *Mac name*" while a session is live.
- **Pairing key** — 20 characters, copyable.
- **Addresses** — local and private VPN, with copy buttons.
- **Notifications** — one switch to grant Android's notification access.
- **Wireless debugging** — opens the exact settings screen.

It cannot turn Wireless debugging on by itself, and neither can any other app. That is a
platform restriction, verified on a Galaxy A20 running Android 11:

```
$ adb shell settings put global adb_wifi_enabled 1     # the system reverts it
$ adb shell settings get global adb_wifi_enabled
0
$ adb shell appops set app.mirrordock.link WRITE_SECURE_SETTINGS allow
Error: Unknown operation string: WRITE_SECURE_SETTINGS
```

`WRITE_SECURE_SETTINGS` is signature-only, so `pm grant` refuses it too. The one-time
**Enable over Wi-Fi** in MirrorDock is the real fix and needs the cable exactly once.

---

## How it compares

Every tool below solves a different problem, so this is not a scoreboard — it is the set of
trade-offs you are actually choosing between. Latency for the closed-source tools is an
**estimate** for a MediaProjection-based pipeline, not a vendor-published figure; scrcpy's
number is its own documentation, and the 3.7 ms is measured on the Galaxy A20 used for
development, over Wi-Fi, from this project.

| | **MirrorDock** | scrcpy (raw) | AnyDesk | TeamViewer | RustDesk |
|---|---|---|---|---|---|
| Developer options required | **Yes** | Yes | No | No | No |
| Input control | Yes | Yes | Needs a control plugin | Needs an add-on per manufacturer | Needs the accessibility service |
| Consent tap each session | No | No | Yes (screen share) | Yes (QuickSupport) | Yes (screen share) |
| Works over the internet | Direct, via Tailscale | No, tunnel yourself | Yes, own relay | Yes, own relay | Yes, relay or self-hosted |
| Account or subscription | **None** | None | Free personal / paid | Free personal / paid | None |
| Native macOS app | Yes (AppKit) | SDL window | Yes | Yes | Yes |
| Phone notifications on the Mac | **Yes** | No | No | No | No |
| Internal audio | Yes (AAC, hardware) | Yes | Yes | Yes | Yes |
| DRM / secure windows | Visible | Visible | Black | Black | Black |
| Adaptive quality + live fps | **Yes** | Manual flags | Automatic | Automatic | Manual |
| Unattended access | No | No (scriptable) | No | Yes (Host app) | Yes |
| Open source | MIT | Apache-2.0 | No | No | AGPL |
| Typical latency | 35–70 ms (scrcpy engine) | 35–70 ms | ~80–200 ms (est.) | ~80–200 ms (est.) | ~80–200 ms (est.) |

Sources: [scrcpy](https://github.com/Genymobile/scrcpy), [AnyDesk control
plugins](https://support.anydesk.com/docs/anydesk-for-android), [TeamViewer universal
add-on](https://www.teamviewer.com/en/global/support/knowledge-base/teamviewer-classic/mobile/android/universal-add-on-for-android/),
[TeamViewer Host vs
QuickSupport](https://www.teamviewer.com/en-us/global/support/knowledge-base/teamviewer-classic/mobile/android/android-host),
[RustDesk on Android](https://rustdesk.com/blog/rustdesk-remote-control-android-ios).

### Where MirrorDock is worse, plainly

- **It needs developer options.** AnyDesk, TeamViewer and RustDesk do not, because they use
  `MediaProjection` plus an accessibility service instead of ADB. That path avoids the
  setup step but costs latency and demands a consent tap every session, and it returns black
  frames for DRM content. MirrorDock uses ADB because it is the fast one — but this is a
  real missing capability, not a footnote.
- **No unattended access.** TeamViewer Host runs without anyone present. MirrorDock needs
  the phone reachable and ADB available.
- **macOS on Apple Silicon only.** The bundled `adb`, `scrcpy` and libraries are arm64.
- **One phone at a time** — the one currently attached.
- **No relay of its own.** Reaching a phone on another network means a direct route you
  control (Tailscale, or a forwarded port). AnyDesk and TeamViewer run the servers that make
  this work from anywhere; MirrorDock deliberately does not, because pushing every frame
  through a third party is the lag you came to avoid.

---

## Honest limits

- **Developer options must be enabled on the phone.** There is no way around this: ADB is
  the only channel that gives a computer screen capture and input on an unrooted Android
  device, and Android requires the owner to switch it on. Any app claiming otherwise is
  either rooted or lying. MirrorDock walks you to the screen and does the rest.
- **The phone must be unlocked for audio.** Android 11 starts audio capture in the
  foreground only. MirrorDock detects the refusal, keeps mirroring without sound, and says
  why.
- **Apple Silicon only** for now — the bundled `adb`, `scrcpy` and libraries are arm64.
- **One phone at a time**, the one currently attached.

---

## How it works

```
MirrorDock.app ──spawns──> scrcpy  ──ADB──> phone   (video + audio + input)
      │                        │
      │                        └─ scrcpy-server pushed to /data/local/tmp, removed after
      └── adb reverse tcp:8766 → companion app dials its own loopback
                                → notifications arrive as newline-delimited JSON
                                → UNUserNotificationCenter posts them on the Mac
```

Quality is chosen from measurements, not guesses: three TCP handshakes for latency, then a
fixed 8 MB transfer over the same ADB transport for throughput. At runtime the controller
watches `--print-fps` output and only reacts to **skipped frames** — a phone sitting on a
still screen legitimately reports 0 fps, and a naive controller would keep degrading quality
while nothing was wrong.

---

## Credits

Made by **Ahas** with love for **IU**.

Mirroring engine: [scrcpy](https://github.com/Genymobile/scrcpy) by Genymobile.
MirrorDock is unaffiliated with Google, Samsung, Apple or Genymobile.

MIT — see [LICENSE](LICENSE).
