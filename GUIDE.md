# MirrorDock — user guide

Everything here is written for someone who has never used a terminal. Ten minutes, once.

---

## 1. What you need

- A Mac with macOS 13 or newer (Apple Silicon).
- An Android phone, Android 8 or newer. Android 11+ for the cable-free flow.
- A USB cable, for the first setup only.

You do **not** need: root, a bootloader unlock, a modified phone, a Google account, a
subscription, or any app from the Play Store.

---

## 2. Install MirrorDock on the Mac

1. Download `MirrorDock-2.1.0.dmg` from the Releases page.
2. Open it and drag **MirrorDock** onto the **Applications** folder in the same window.
3. Open Terminal once and paste this line, then press Return:

   ```bash
   xattr -dr com.apple.quarantine /Applications/MirrorDock.app
   ```

   This only removes the "downloaded from the internet" flag. The app is ad-hoc signed, not
   notarised, so macOS asks for it once.

Nothing else to install: `adb`, `scrcpy` and every library they need are inside the app.

---

## 3. Turn on USB debugging on the phone

This is the one step Android insists on, and no app can skip it.

1. Settings → **About phone** → tap **Build number** seven times.
2. Settings → **Developer options** → turn on **USB debugging**.
3. Plug the phone into the Mac.
4. A dialog appears on the phone: **Allow USB debugging?** Tap **Allow**.

> **If nothing appears**, pull down the notification shade, tap the USB notification and
> choose **File transfer**. USB tethering is not needed — MirrorDock only needs debugging
> access. MirrorDock shows a banner with these steps whenever the phone is waiting for you.

---

## 4. Mirror

Open MirrorDock. The phone appears in the frame.

Press **Start mirroring**. MirrorDock measures the link first — round-trip time and real
throughput — and picks **Fast**, **Balanced** or **Sharp**. After that it keeps watching the
framerate and steps the quality down if frames start being dropped, or back up when the
network recovers.

The badge under the phone frame shows the live fps, so "is it lagging?" always has an answer.

Turn **Adjust quality to the network automatically** off if you would rather set the preset
yourself.

---

## 5. Cut the cable

1. With the cable still attached, press **Enable over Wi-Fi**. This runs `adb tcpip 5555`
   once, which makes the phone serve ADB over the network from then on.
2. Unplug the cable.
3. Open **MirrorDock Link** on the phone (optional but convenient) and copy the **pairing
   key**.
4. Paste the key into **Wireless & remote** on the Mac and press **Connect with key**.

The key is 20 characters and contains the phone's addresses, so nothing else needs typing.
If you prefer, type `192.168.x.x:5555` into the address field instead.

**After a reboot** Android forgets the TCP port. Either plug in once more and press
**Enable over Wi-Fi**, or turn on **Developer options → Wireless debugging** and pair with
the six-digit code.

---

## 6. From another network, or another country

ADB needs a route from the Mac to the phone. The fastest free route is a direct one:

1. Install **Tailscale** on the phone and on the Mac, sign into the same account (free for
   personal use).
2. Open MirrorDock Link — the key now carries the phone's `100.x` private address.
3. Paste the key on the Mac and press **Connect with key**.

Traffic goes device to device over WireGuard, typically 20–60 ms. No port forwarding, no
router configuration, no relay.

Do **not** forward port 5555 to the internet. ADB over TCP does not re-authenticate, so a
public ADB port is an open door to your phone.

---

## 7. Notifications on the Mac

1. MirrorDock Link → **Allow notifications**. Android opens the notification-access screen.
2. Switch on **MirrorDock Link** and come back.
3. On the Mac, tick **Send phone notifications here** in MirrorDock.

While the phone is connected, its notifications arrive as macOS notifications, tagged with
the app that sent them. They are delivered over the existing ADB link through
`adb reverse`, so nothing leaves your devices.

macOS may ask for permission the first time. If you refuse it, notifications still appear in
a list inside MirrorDock.

---

## 8. Audio

Audio is on by default and uses **AAC** through the phone's hardware encoder with a 200 ms
buffer. Two notes:

- **Unlock the phone before starting.** Android 11 only starts audio capture in the
  foreground. If the phone is locked, MirrorDock keeps mirroring silently and says so in the
  output.
- **Crackling over Wi-Fi?** Raise **Buffer** to 400 ms in More options. That trades a little
  latency for a smooth stream. Lower it to 100 ms on a fast network.

---

## 9. The frame and moving windows

The mirror is a normal macOS window: title bar, close button, resizable, draggable.

Tick **Pin the mirror to the phone frame** to place the video over the phone shape in the app
window. While pinned, moving the MirrorDock window moves the mirror with it about half a
second after you let go. **Re-fit** does it immediately.

---

## 10. When something goes wrong

| What you see | What it means |
|---|---|
| Banner: *Allow USB access on your phone* | The phone is plugged in but has not trusted this Mac. Unlock it and tap **Allow**. |
| *Device present but unauthorized* | Same thing — the dialog is behind the lock screen. |
| *cannot reach 192.168.x.x:5555* | The phone is asleep, on another network, or ADB over TCP was reset by a reboot. Plug in once and press **Enable over Wi-Fi**. |
| *Failed to start audio capture* | The phone was locked when the mirror started. Unlock it and press **Re-fit**. |
| Mirror window is elsewhere on screen | Untick **Pin the mirror to the phone frame**, or press **Re-fit**. |
| Nothing connects after updating the phone app | Copy the key again — old 68-character keys still work, but the new one is shorter and current. |

---

## Privacy

- Video, audio, notifications and control traffic go directly between your phone and your
  Mac, or through your own private VPN.
- No telemetry, no analytics, no account, no server.
- The pairing key is decoded locally. It contains your phone's addresses, so treat it like a
  password: anyone who has it and a route to the phone can try to connect.

---

Made by **Ahas** with love for **IU**.
