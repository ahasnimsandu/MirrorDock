# MirrorDock — user guide

Everything from first launch to a cable-free setup, plus what to do when something
doesn't work.

---

## 1. Before you start

On the Mac:

```bash
brew install scrcpy android-platform-tools
scrcpy --version        # should print 5.x
adb version
```

On the phone, enable developer access:

1. **Settings → About phone → tap Build number seven times.**
2. Go back, open **Developer options**.
3. Turn on **USB debugging**.

That's all the phone needs. No app, no root, no unlock.

---

## 2. First run over USB

1. Plug the phone into the Mac.
2. A dialog appears on the phone — tap **Allow** (tick *Always allow from this computer*).
3. Open MirrorDock. The left panel fills in: phone model, Android version, resolution.

If the phone shows `unauthorized`, unplug and replug, and look at the phone screen for the
dialog. If it shows nothing at all, run `adb devices` in a terminal — an empty list means the
cable or the port is the problem, not the app.

4. Press **Start mirroring**. The mirror opens as a normal macOS window.

---

## 3. Going cable-free

This is a one-time step that needs the cable for about five seconds.

1. With the phone connected over USB, press **Enable over Wi-Fi**.
2. Watch the Output card: it prints the phone's address and `connected to 192.168.x.x:5555`.
3. Unplug the cable.

The phone now serves ADB over your network. To bring it back:

- **Find phone over Wi-Fi** — discovers it through mDNS and connects. No IP typing.
- **Connect** — if you typed or kept an address, this connects to it directly.
- **Back to USB** — returns the phone to USB-only mode. Do this when you're finished.

### After a reboot

The TCP port does not survive a restart. Two options:

| Option | What to do |
|---|---|
| Cable once | Plug in, press **Enable over Wi-Fi** again. |
| No cable | Phone: **Developer options → Wireless debugging** on. Then **Find phone over Wi-Fi**. |

Wireless debugging uses a random port and a pairing code the first time. Enter the code from
*Wireless debugging → Pair device with pairing code* into the pairing row. The Mac is
remembered afterwards.

---

## 4. Borders, the frame, and moving windows

The mirror opens as a normal macOS window: title bar, close button, resizable, draggable.
Move it wherever you like with its title bar, or by dragging the MirrorDock window from
anywhere.

**Pin the mirror to the phone frame** is off by default. Turn it on and the mirror is sized
onto the device frame on the left. The title bar is kept, so only the video content is
placed at the frame's rectangle:

```
asked for: x=120 y=200 w=280 h=607
owner=scrcpy x=120 y=168 w=280 h=639
```

That is the window server reporting the real window: the video sits at y=200 and the title
bar occupies the 32 px above it. Nothing is hidden and nothing overlaps the frame's screen.

While pinned, dragging the app window re-fits the mirror half a second after you let go.
That restarts scrcpy, so the video blinks for about a second. **Re-fit** forces it at once.
Un-tick the pin to stop the re-fitting entirely and keep a free-floating window.

## 5. Controls

The Controls card sends real key events to the phone, so they work with any app on screen.

| Button | Key |
|---|---|
| Home | `KEYCODE_HOME` |
| Back | `KEYCODE_BACK` |
| Recents | `KEYCODE_APP_SWITCH` |
| Wake | `KEYCODE_WAKEUP` |
| Rotate | device orientation toggle |
| Vol − / Vol + | volume up/down |
| Shot | `screencap` saved to the Mac |

Typing and touch happen in the mirror window itself: click to tap, drag to swipe, and type
with the keyboard. That is scrcpy's doing, not MirrorDock's.

---

## 6. Quality presets

| Preset | Max size | Bitrate | FPS | Use for |
|---|---|---|---|---|
| Fast | 720 | 4 Mbps | 30 | weak Wi-Fi, old phones |
| Balanced | 1024 | 8 Mbps | 60 | default |
| Sharp | 1280 | 16 Mbps | 60 | USB, text-heavy screens |

The individual dropdowns override the preset, and every change is remembered between
launches.

**Turn the phone screen off** is on by default: the panel goes dark but the video keeps
flowing, which saves a lot of battery on long sessions. It is verified to keep streaming —
motion produced ~966 KB of frames in a few seconds versus ~38 KB for a static screen, so the
stream is live rather than a frozen last frame.

**Forward audio** is on by default. MirrorDock uses scrcpy's default audio source. Do not
force the `playback` source on Android 11: scrcpy reports that source unsupported before
Android 13. On Android 11, audio capture requires the phone to be unlocked with the screen
on; MirrorDock keeps it on when forwarding audio. Android apps continue to use the phone's
camera and microphone; MirrorDock does not make Mac peripherals available to Android.

---

## 7. The companion APK

`MirrorDockLink.apk` is optional. It shows the phone's LAN address with a copy button and
opens the Wireless debugging screen directly.

Install it from the phone (allow "install unknown apps" when prompted) or over ADB:

```bash
adb install MirrorDockLink.apk
```

**What it cannot do, and why.** Turning Wireless debugging on from an app requires writing
the protected setting `adb_wifi_enabled`. The system reverts writes that don't come from the
system itself, and `WRITE_SECURE_SETTINGS` is a signature permission that neither
`pm grant` nor `appops` will hand to a third-party app. This was tested on the Galaxy A20:

```
$ adb shell settings put global adb_wifi_enabled 1
$ adb shell settings get global adb_wifi_enabled
0                                        # reverted
$ adb shell appops set app.mirrordock.link WRITE_SECURE_SETTINGS allow
Error: Unknown operation string: WRITE_SECURE_SETTINGS
```

So the honest workflow is: one USB session to enable Wi-Fi, and the companion app removes
the menu hunting afterwards.

---

## 8. Troubleshooting

**"scrcpy not found"**
Install it: `brew install scrcpy`. MirrorDock looks in `/opt/homebrew/bin` and
`/usr/local/bin`.

**The phone never appears**
Run `adb devices` in a terminal. `unauthorized` → tap Allow on the phone. Empty → try another
cable; charge-only cables cannot carry ADB.

**"more than one device/emulator"**
MirrorDock picks one device (USB first). If you run adb by hand, pass `-s <serial>`.

**The mirror is offset by a few pixels**
Press **Re-fit**. If it persists, tell me the screen arrangement — multi-display setups
convert coordinates per-display.

**Wi-Fi connect fails with "Connection refused"**
The phone is not serving on that port any more, usually after a reboot. Re-enable with the
cable, or use Wireless debugging.

**It disconnects when the screen locks**
Some Samsung builds drop Wi-Fi when the screen sleeps. Keep **Keep device awake** on, and
exclude the phone from battery optimisation.

---

## 9. Security notes

- `adb tcpip 5555` exposes ADB to your local network without re-authenticating. Anyone with
  your ADB key can connect. Use **Back to USB** when finished, and avoid public networks.
- Wireless debugging with pairing is the safer route: TLS plus a one-time code.
- MirrorDock stores only its own preferences. It never uploads anything, and it reads no
  files from the phone beyond the screenshots you explicitly take.

---

## 10. What MirrorDock will not do

It will not root the phone, bypass an app's licence checks, or get around paid tiers. Those
are deliberate omissions, not missing features.
