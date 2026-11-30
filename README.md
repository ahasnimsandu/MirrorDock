# MirrorDock

**Your Android phone on your Mac, inside a phone-shaped frame — over USB or with no cable at all.**

![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black)
![scrcpy 5.x](https://img.shields.io/badge/scrcpy-5.x-blue)
![no root](https://img.shields.io/badge/root-not%20required-brightgreen)
![license MIT](https://img.shields.io/badge/license-MIT-green)

MirrorDock is a small native macOS app that drives [scrcpy](https://github.com/Genymobile/scrcpy)
for you: it finds your phone, connects over USB or Wi-Fi, and pins the mirror to a
phone-shaped bezel so it reads like a device on your desk instead of a loose window.

Nothing is installed on the phone. No root, no bootloader unlock, no patched apps.

---

## Install

Download the latest **macOS arm64 DMG** from
[Releases](https://github.com/ahasnimsandu/MirrorDock/releases), open it, and drag
MirrorDock to Applications. The DMG includes ADB and scrcpy; Homebrew is not required.
Because the build is ad-hoc signed, macOS may quarantine it:

```bash
xattr -dr com.apple.quarantine /Applications/MirrorDock.app
```

Requires macOS 13 or newer.

---

## Quick start

### Over USB

1. On the phone: **Settings → About phone → tap Build number 7×**, then
   **Developer options → USB debugging**.
2. Plug it in and tap **Allow** on the phone.
3. Open MirrorDock — the phone appears in the frame. Press **Start mirroring**.

### Then go cable-free (one time, over USB)

Press **Enable over Wi-Fi**, or simply start a USB mirror: MirrorDock prepares ADB over
Wi-Fi as a fallback. The phone serves ADB on port 5555. If the USB mirror drops while the
wireless ADB link is already connected, MirrorDock continues over Wi-Fi automatically.
**Find phone over Wi-Fi** reconnects by itself —
it asks adb's mDNS backend what's on the network, so there is no IP to type:

```
$ adb mdns services
adb-R58M66S6QHX   _adb._tcp   192.168.8.160:5555
```

If the first wireless connection fails with a stale ADB transport, MirrorDock restarts its
ADB server and retries automatically. The Mac and phone must still be on a network that
allows devices to communicate with each other; guest Wi-Fi may block peer connections.
ADB over Wi-Fi on port 5555 is unencrypted. Use a trusted private network and press
**Back to USB** when finished.

### If the phone was never paired, or after a reboot

Android forgets the TCP port on reboot. Either plug in once more, or turn on
**Developer options → Wireless debugging** and use the pairing row with the 6-digit code.
After the first pairing the Mac is remembered.

---

## Borders, the frame, and moving windows

The mirror is an ordinary macOS window: title bar, close button, resizable, draggable.

That is what you get by default - scrcpy's normal window at its natural size.

Tick **Pin the mirror to the phone frame** and MirrorDock sizes it onto the device frame
instead. The title bar stays; only the video content is placed at the frame's screen
rectangle, measured by reading the window server back:

```
$ scrcpy --window-x 120 --window-y 200 --window-width 280 --window-height 607
asked for: x=120 y=200 w=280 h=607
owner=scrcpy x=120 y=168 w=280 h=639    # video at y=200, title bar adds 32 px above
```

So the video still lands exactly on the frame, and the window is 32 px taller than the frame
because of its title bar.

While pinned, dragging the *app* window re-fits the mirror about half a second after you let
go, which restarts scrcpy and blinks the video briefly. **Re-fit** forces it immediately.

---

## Controls

| | |
|---|---|
| Home / Back / Recents | navigation keys |
| Wake | wake the screen |
| Rotate | toggle device orientation |
| Vol − / Vol + | volume keys |
| Shot | save a screenshot to the Mac |
| Fast / Balanced / Sharp | max size, bitrate and frame-rate presets |

The phone screen is turned off while mirroring by default, which saves battery and keeps the
mirror live — the video keeps streaming. Uncheck **Turn the phone screen off** to change it.

---

## Companion app (optional)

`MirrorDockLink.apk` in the release is a tiny phone-side helper. It shows the phone's LAN
address, copies it, and opens the exact Wireless debugging screen so you don't hunt through
menus. It needs no permissions beyond reading the Wi-Fi state.

**It cannot switch Wireless debugging on for you, and neither can any other app.** That is a
platform restriction, verified on a Galaxy A20 running Android 11:

```
$ adb shell settings put global adb_wifi_enabled 1     # write is reverted by the system
$ adb shell settings get global adb_wifi_enabled
0
$ adb shell appops set app.mirrordock.link WRITE_SECURE_SETTINGS allow
Error: Unknown operation string: WRITE_SECURE_SETTINGS
```

`WRITE_SECURE_SETTINGS` is a signature permission, so `pm grant` cannot give it either. The
one-time **Enable over Wi-Fi** in MirrorDock is the real fix, and it needs the cable exactly
once.

---

## FAQ

**Does it need anything installed on the phone?** No. ADB plus scrcpy's server, which scrcpy
pushes and removes automatically. `MirrorDockLink.apk` is a convenience, not a requirement.

**Audio?** Forwarding is enabled by default. MirrorDock uses scrcpy's default audio source;
the explicit `playback` source is not supported by scrcpy on Android 11, including the
SM-A205F. On Android 11, keep the phone unlocked and its screen on while audio starts;
MirrorDock does this automatically when audio forwarding is enabled. You can turn
forwarding off under Quality.

**Can Android apps use the Mac camera or microphone?** No. MirrorDock streams the Android
screen to the Mac; it does not expose Mac peripherals as Android hardware. Android apps
continue to use the phone's own camera and microphone.

**Why scrcpy instead of custom capture?** The built-in tools are unusable for live video —
`screenrecord` buffers and stalls a fixed ~36.6 s before flushing anything, and `screencap`
manages about 1 fps. Measured on this device.

**Security — read this.** `adb tcpip 5555` opens an ADB port on your LAN that does not
re-authenticate. Anyone on the same network who already has your key can use it. Press
**Back to USB** when you're done, and don't do this on public Wi-Fi. Wireless debugging
(with pairing) is the safer option.

---

## Requirements

- macOS 13+, Apple Silicon or Intel
- scrcpy 5.x on `PATH`
- adb (`brew install android-platform-tools`)
- Android 11+ for the cable-free flow; older versions work over USB
- Tested on a Samsung Galaxy A20 (SM-A205F), Android 11

## License

MIT — see [LICENSE](LICENSE). MirrorDock is unaffiliated with Google, Samsung, Apple or
Genymobile.
