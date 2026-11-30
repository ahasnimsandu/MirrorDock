# MirrorDock

A small, native macOS app that mirrors and controls an Android phone over **USB or Wi-Fi**, with the phone's own screen switched off while you work.

MirrorDock is a polished front end for [scrcpy](https://github.com/Genymobile/scrcpy): it discovers devices, manages the wireless handoff, and exposes the settings and device controls you actually use, in one window.

![platform](https://img.shields.io/badge/platform-macOS%2013%2B-lightgrey)
![language](https://img.shields.io/badge/swift-AppKit-orange)
![license](https://img.shields.io/badge/license-MIT-blue)

## Why not do it with adb alone?

Because it does not work. Measured on a Galaxy A20 (Android 11):

| Approach | Result |
| --- | --- |
| `adb exec-out screenrecord --output-format=h264` | A **fixed ~36.6 s** stall before any bytes flush — identical for a 5 s and a 10 s clip, so it is buffering, not bandwidth. Useless for live mirroring. |
| `adb exec-out screencap -p` | 0.78–0.92 s per frame → **~1 fps** |
| **scrcpy** | Device-side server over a socket; 30–60 fps with real input |

So MirrorDock drives scrcpy rather than reimplementing a decoder badly.

## Requirements

- macOS 13 or newer
- Command Line Tools (`xcode-select --install`) — **Xcode is not required**
- `adb` and `scrcpy`: `brew install scrcpy` (pulls adb)
- An Android phone with **USB debugging** enabled

## Nothing needs installing on the phone

scrcpy pushes its server binary to `/data/local/tmp` automatically on each run. The only phone-side requirements are Developer Options → USB debugging, and accepting the "Allow USB debugging" prompt.

## Build

```bash
./build.sh          # → MirrorDock.app
open MirrorDock.app
```

`build.sh` compiles the sources with `swiftc` and assembles the bundle by hand. There is no Xcode project and no SwiftPM dependency graph.

The UI is AppKit rather than SwiftUI on purpose: SwiftUI's `@State` and friends expand to macros whose plugin ships only with Xcode, so a Command Line Tools-only machine cannot compile them (`external macro implementation type 'SwiftUIMacros.StateMacro' could not be found`).

## Usage

### USB

Plug the phone in, accept the debugging prompt, press **Start mirroring**.

### Wi-Fi

1. Put the phone and the Mac on the same network.
2. Press **Enable over Wi-Fi**. MirrorDock reads the phone's address, switches adbd to TCP mode, and connects.
3. The device badge flips to **Wi-Fi**, and the Wi-Fi device is preferred in the picker alongside USB.

On Android 11+ you can instead pair over TLS: enable *Wireless debugging → Pair device with pairing code*, then enter the address and the 6-digit code in the **Wireless** panel.

> **Security note:** `adb tcpip 5555` leaves an unauthenticated ADB port open on your LAN. Press **Back to USB** when you are done — that closes it and returns adbd to USB mode.

### Cable-free (no USB at all)

**Find phone over Wi-Fi** asks adb's mDNS backend what is on the network, then connects to
whatever it finds — no cable and no typed IP. On this machine it reports:

```
adb mdns services
adb-R58M66S6QHX   _adb._tcp   192.168.8.160:5555
```

For a phone that has never been paired, or after Wireless debugging is re-enabled, use the
pairing row with the address and code from *Wireless debugging → Pair device with pairing
code*. Nothing needs installing on the phone.

### The phone frame

macOS cannot host another process's window inside your own, so the frame does not contain
the video: scrcpy is launched with `--window-borderless --window-x/y/width/height` computed
from the frame's screen rectangle, which drops a borderless, phone-proportioned mirror
exactly onto it. If you move the window afterwards, press **Re-fit**.

## While mirroring

- **The phone screen turns off by default** (`--turn-screen-off`). Mirroring continues normally; this saves battery and keeps the phone's panel from competing with the window on your Mac. Toggle it off in *Stream quality* if you want the phone lit.
- Quick controls: Home, Back, Recents, Wake, Rotate, Volume, and a screenshot that lands on your Desktop as `MirrorDock-<timestamp>.png`.
- Quality presets **Fast / Balanced / Sharp** map to `max-size`/bitrate/fps combinations; the individual pickers fine-tune from there.

### Audio

Off by default. On Android 11 devices the audio encoder can fail while video keeps working, and scrcpy prints an `AudioEncoder` stack trace. Enable the toggle only if you have retested it on your device.

## Layout

| File | Role |
| --- | --- |
| `Sources/MirrorDock/main.swift` | `NSApplication` bootstrap and window |
| `Sources/MirrorDock/MainController.swift` | Entire UI, actions, wireless flow |
| `Sources/MirrorDock/Adb.swift` | adb calls: discovery, properties, input, screenshots, `tcpip`/`pair`/`connect` |
| `Sources/MirrorDock/Mirror.swift` | scrcpy process management and device polling |
| `build.sh` | `swiftc` build + bundle assembly + ad-hoc signing |

## Limitations

- One device is mirrored at a time (the picker selects between attached devices).
- Requires an unlocked, authorized device; this does not bypass a lock screen or device policy.
- Ad-hoc signed, so the first launch may need right-click → **Open**, or `xattr -dr com.apple.quarantine MirrorDock.app` if you downloaded a build.

## License

MIT — see [LICENSE](LICENSE).
