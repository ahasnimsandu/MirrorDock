package app.mirrordock.link;

import android.app.Activity;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.Typeface;
import android.net.wifi.WifiInfo;
import android.net.wifi.WifiManager;
import android.content.SharedPreferences;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.util.TypedValue;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.NetworkInterface;
import java.util.Collections;

/**
 * Phone-side companion for MirrorDock.
 *
 * Android does not let an ordinary app turn on Wireless debugging: the toggle is the
 * protected setting {@code adb_wifi_enabled}, whose writes are reverted unless they come
 * from the system, and {@code WRITE_SECURE_SETTINGS} is a signature permission that
 * {@code pm grant} and {@code appops} both refuse. So this app does the next best things -
 * it shows the address to type, opens the exact screen, packs the phone's addresses into one
 * short key, and forwards notifications to the Mac.
 */
public class MainActivity extends Activity {

    /**
     * No 0 and no 1: on a phone screen "0" reads as "O" and "1" as "I" or "l", which is
     * exactly how a key ends up mistyped. Every symbol here is distinct at a glance.
     */
    private static final String ALPHABET = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ";

    private TextView ipValue;
    private TextView vpnIpValue;
    private TextView portValue;
    private TextView stateValue;
    private TextView keyValue;
    private TextView notifyValue;
    private TextView statusValue;
    private TextView linkValue;

    private final Handler ticker = new Handler(Looper.getMainLooper());
    private final Runnable statusTick = new Runnable() {
        @Override
        public void run() {
            updateStatus();
            ticker.postDelayed(this, 3000);
        }
    };


    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(buildUi());
        refresh();
    }

    @Override
    protected void onResume() {
        super.onResume();
        refresh();
        updateStatus();
        ticker.removeCallbacks(statusTick);
        ticker.post(statusTick);
    }

    @Override
    protected void onPause() {
        super.onPause();
        ticker.removeCallbacks(statusTick);
    }

    // ------------------------------------------------------------------- UI

    private int dp(float value) {
        return (int) TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value,
                getResources().getDisplayMetrics());
    }

    private TextView text(String value, float size, int color, boolean bold) {
        TextView t = new TextView(this);
        t.setText(value);
        t.setTextSize(size);
        t.setTextColor(color);
        if (bold) t.setTypeface(Typeface.DEFAULT_BOLD);
        t.setLineSpacing(dp(2), 1f);
        return t;
    }

    private TextView heading(String value, int color) {
        TextView t = text(value, 11, color, true);
        t.setLetterSpacing(0.12f);
        return t;
    }

    private LinearLayout card(LinearLayout content) {
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setPadding(dp(16), dp(14), dp(16), dp(14));
        box.setBackgroundColor(Color.parseColor("#141821"));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        lp.bottomMargin = dp(12);
        box.setLayoutParams(lp);
        box.addView(content);
        return box;
    }

    private Button button(String label, View.OnClickListener listener) {
        Button b = new Button(this);
        b.setText(label);
        b.setAllCaps(false);
        b.setTextSize(15);
        b.setOnClickListener(listener);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, dp(50));
        lp.topMargin = dp(8);
        b.setLayoutParams(lp);
        return b;
    }

    private View buildUi() {
        int dim = Color.parseColor("#8A93A6");
        int bright = Color.parseColor("#FFFFFF");

        ScrollView scroll = new ScrollView(this);
        scroll.setBackgroundColor(Color.parseColor("#0A0D13"));

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(dp(18), dp(28), dp(18), dp(28));

        root.addView(text("MirrorDock Link", 26, bright, true));
        root.addView(text("Connect your Mac without the cable", 14, dim, false));

        // Live link card - the first thing the user needs to know.
        LinearLayout hero = new LinearLayout(this);
        hero.setOrientation(LinearLayout.VERTICAL);
        hero.setPadding(dp(18), dp(18), dp(18), dp(18));
        hero.setBackgroundColor(Color.parseColor("#141821"));
        LinearLayout.LayoutParams heroLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        heroLp.topMargin = dp(20);
        heroLp.bottomMargin = dp(12);
        hero.setLayoutParams(heroLp);
        statusValue = text("Not connected to a Mac", 19, bright, true);
        hero.addView(statusValue);
        linkValue = text("Open MirrorDock on the Mac and connect with this phone's key.",
                12, dim, false);
        linkValue.setPadding(0, dp(6), 0, 0);
        hero.addView(linkValue);
        root.addView(hero);

        // Connection card
        LinearLayout conn = new LinearLayout(this);
        conn.setOrientation(LinearLayout.VERTICAL);
        conn.addView(heading("THIS PHONE", dim));

        ipValue = text("—", 20, bright, true);
        ipValue.setPadding(0, dp(6), 0, 0);
        conn.addView(ipValue);

        portValue = text("", 13, dim, false);
        conn.addView(portValue);

        conn.addView(heading("PRIVATE VPN ADDRESS", dim));
        vpnIpValue = text("Not connected to a VPN", 15, bright, true);
        vpnIpValue.setPadding(0, dp(4), 0, 0);
        conn.addView(vpnIpValue);

        stateValue = text("", 13, dim, false);
        stateValue.setPadding(0, dp(6), 0, 0);
        conn.addView(stateValue);
        root.addView(card(conn));

        // Pairing key card
        LinearLayout keyCard = new LinearLayout(this);
        keyCard.setOrientation(LinearLayout.VERTICAL);
        keyCard.addView(heading("PAIRING KEY", dim));
        keyValue = text("—", 17, bright, true);
        keyValue.setTypeface(Typeface.MONOSPACE);
        keyValue.setPadding(0, dp(8), 0, dp(4));
        keyValue.setTextIsSelectable(true);
        keyCard.addView(keyValue);
        keyCard.addView(text("Type this once on the Mac: Wireless & remote → paste → Connect with key. "
                + "It carries this phone's network addresses, so the Mac needs nothing else.", 12, dim, false));
        root.addView(card(keyCard));

        // Notifications card
        LinearLayout notif = new LinearLayout(this);
        notif.setOrientation(LinearLayout.VERTICAL);
        notif.addView(heading("NOTIFICATIONS", dim));
        notifyValue = text("", 13, dim, false);
        notifyValue.setPadding(0, dp(6), 0, 0);
        notif.addView(notifyValue);
        root.addView(card(notif));

        // Actions
        root.addView(button("Copy pairing key", v -> copyKey()));
        root.addView(button("Copy address", v -> copyAddress()));
        root.addView(button("Copy private VPN address", v -> copyVpnAddress()));
        root.addView(button("Allow notifications", v -> openNotificationAccess()));
        root.addView(button("Open Wireless debugging", v -> openWirelessDebugging()));
        root.addView(button("Refresh", v -> refresh()));

        // Explanation card
        LinearLayout help = new LinearLayout(this);
        help.setOrientation(LinearLayout.VERTICAL);
        help.addView(heading("HOW THIS WORKS", dim));
        help.addView(text(
                "Local: plug the phone into the Mac once and press “Enable over Wi-Fi” in MirrorDock. "
                        + "No phone app is required for local mirroring.\n\n"
                        + "2. Unplug. The Mac finds the phone on the network by itself.\n\n"
                        + "3. After a reboot the phone forgets the port. Turn on Wireless debugging "
                        + "below and the Mac will find that instead — a pairing code is only "
                        + "needed the first time.\n\n"
                        + "Android does not allow an ordinary app to switch Wireless debugging on "
                        + "by itself, so this button opens the exact screen. That is a platform "
                        + "restriction, not a missing feature.\n\n"
                        + "Far away: install Tailscale on both devices and sign into the same private "
                        + "network. The pairing key then carries this phone's Tailscale address, and the "
                        + "Mac reaches it directly over WireGuard with no router setup and no relay. "
                        + "Keep the VPN connected and never publish port 5555 to the internet.\n\n"
                        + "Notifications: “Allow notifications” opens Android's notification access "
                        + "screen. Once switched on, notifications appear on the Mac while MirrorDock "
                        + "is connected over USB or Wi-Fi.", 13, dim, false));
        root.addView(card(help));

        root.addView(text("MirrorDock Link 2.0 · MIT", 11, Color.parseColor("#5A6272"), false));
        root.addView(text("Made by Ahas with love for IU", 11, Color.parseColor("#7C5CFF"), false));

        scroll.addView(root);
        return scroll;
    }

    // -------------------------------------------------------------- actions

    private void copyKey() {
        String key = keyValue.getText().toString();
        if (key == null || key.isEmpty() || "—".equals(key)) {
            toast("No key yet — join Wi-Fi first.");
            return;
        }
        copy("pairing key", key);
    }

    private void copyAddress() {
        String ip = localIp();
        if (ip == null) {
            toast("No Wi-Fi address — join a network first.");
            return;
        }
        copy("adb address", ip + ":5555");
    }

    private void copyVpnAddress() {
        String ip = vpnIp();
        if (ip == null) {
            toast("Connect the phone to Tailscale first.");
            return;
        }
        copy("private VPN ADB address", ip + ":5555");
    }

    private void copy(String label, String value) {
        ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
        if (cm != null) cm.setPrimaryClip(ClipData.newPlainText(label, value));
        toast("Copied " + value);
    }

    private void openNotificationAccess() {
        try {
            Intent intent = new Intent("android.settings.ACTION_NOTIFICATION_LISTENER_SETTINGS");
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(intent);
            toast("Turn on MirrorDock Link, then go back.");
        } catch (Exception e) {
            try {
                startActivity(new Intent(Settings.ACTION_SETTINGS));
                toast("Open Notifications → Device & app notifications → MirrorDock Link");
            } catch (Exception ignored) {
                toast("Could not open settings: " + e.getMessage());
            }
        }
    }

    private void openWirelessDebugging() {
        String[] candidates = {
                "com.android.settings.WIRELESS_DEBUGGING",
                "android.settings.APPLICATION_DEVELOPMENT_SETTINGS"
        };
        for (String action : candidates) {
            try {
                Intent intent = new Intent(action);
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
                startActivity(intent);
                return;
            } catch (Exception ignored) {
                // try the next one
            }
        }
        try {
            Intent intent = new Intent(Settings.ACTION_SETTINGS);
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(intent);
            toast("Open System → Developer options → Wireless debugging");
        } catch (Exception e) {
            toast("Could not open settings: " + e.getMessage());
        }
    }

    // ---------------------------------------------------------------- state

    private void refresh() {
        String ip = localIp();
        String port = adbPort();
        int adbPort = 5555;
        try {
            if (port != null && !port.isEmpty() && !"0".equals(port)) {
                adbPort = Integer.parseInt(port.trim());
            }
        } catch (NumberFormatException ignored) {
        }

        ipValue.setText(ip == null ? "No Wi-Fi" : ip);
        portValue.setText(ip == null ? "" : ip + ":5555");
        String vpn = vpnIp();
        vpnIpValue.setText(vpn == null ? "Not connected to a VPN" : vpn + ":5555");

        if (port != null && !port.isEmpty() && !"0".equals(port)) {
            stateValue.setText("ADB over Wi-Fi is listening on port " + port);
            stateValue.setTextColor(Color.parseColor("#4ADE80"));
        } else {
            stateValue.setText("Not serving over Wi-Fi yet — run “Enable over Wi-Fi” in MirrorDock once.");
            stateValue.setTextColor(Color.parseColor("#F59E0B"));
        }

        keyValue.setText(pairKey(ip, vpn, adbPort));

        boolean notifications = notificationsAllowed();
        notifyValue.setText(notifications
                ? "On — new notifications appear on the Mac while MirrorDock is connected."
                : "Off — tap “Allow notifications” below and switch MirrorDock Link on.");
        notifyValue.setTextColor(Color.parseColor(notifications ? "#4ADE80" : "#F59E0B"));
    }

    /** Shows whether a Mac is attached right now, using the timestamp the Mac broadcasts. */
    private void updateStatus() {
        SharedPreferences shared = getSharedPreferences(StatusReceiver.PREFS, MODE_PRIVATE);
        long at = shared.getLong("at", 0);
        String host = shared.getString("host", "");
        String state = shared.getString("state", "");
        boolean live = System.currentTimeMillis() - at < 30_000 && "connected".equals(state);
        if (statusValue == null || linkValue == null) return;
        statusValue.setText(live && !host.isEmpty()
                ? "Connected to " + host
                : "Not connected to a Mac");
        statusValue.setTextColor(Color.parseColor(live ? "#4ADE80" : "#FFFFFF"));

        if (live) {
            String transport = shared.getString("transport", "");
            String fps = shared.getString("fps", "");
            String latency = shared.getString("latency", "");
            StringBuilder detail = new StringBuilder();
            if (!transport.isEmpty()) detail.append(transport);
            if (!latency.isEmpty() && !"0".equals(latency)) {
                if (detail.length() > 0) detail.append("  ·  ");
                detail.append(latency).append(" ms");
            }
            if (!fps.isEmpty() && !"0".equals(fps)) {
                if (detail.length() > 0) detail.append("  ·  ");
                detail.append(fps).append(" fps");
            }
            linkValue.setText(detail.length() > 0
                    ? "Mirroring now  ·  " + detail
                    : "Mirroring now");
        } else {
            linkValue.setText("Open MirrorDock on the Mac and connect with this phone's key.");
        }
    }

    private boolean notificationsAllowed() {
        try {
            String enabled = Settings.Secure.getString(getContentResolver(),
                    "enabled_notification_listeners");
            return enabled != null && enabled.contains(getPackageName());
        } catch (Exception e) {
            return false;
        }
    }

    // ------------------------------------------------------------- pairing key

    /**
     * Packs the addresses this phone can be reached at into one short key.
     *
     *   [0]      version (2)
     *   [1...4]  LAN address      (0.0.0.0 when absent)
     *   [5...8]  private VPN address (0.0.0.0 when absent)
     *   [9][10]  ADB port
     *   [11]     CRC-8 of the first eleven bytes
     *
     * Twelve bytes is twenty characters of base32, so the whole key is 20 characters and
     * can be typed from a phone screen. MirrorDock decodes it locally; there is no server.
     */
    static String pairKey(String lan, String vpn, int port) {
        byte[] body = new byte[12];
        body[0] = 2;
        System.arraycopy(octets(lan), 0, body, 1, 4);
        System.arraycopy(octets(vpn), 0, body, 5, 4);
        body[9] = (byte) (port >> 8);
        body[10] = (byte) (port & 0xFF);
        body[11] = (byte) crc8(body);

        String encoded = base32(body);
        StringBuilder out = new StringBuilder("MD-");
        for (int i = 0; i < encoded.length(); i += 4) {
            if (i > 0) out.append('-');
            out.append(encoded, i, Math.min(i + 4, encoded.length()));
        }
        return out.toString();
    }

    private static byte[] octets(String address) {
        if (address != null) {
            String[] parts = address.split("\\.");
            if (parts.length == 4) {
                try {
                    byte[] out = new byte[4];
                    for (int i = 0; i < 4; i++) out[i] = (byte) Integer.parseInt(parts[i]);
                    return out;
                } catch (NumberFormatException ignored) {
                    // fall through to an empty address
                }
            }
        }
        return new byte[4];
    }

    private static int crc8(byte[] data) {
        int crc = 0;
        for (int i = 0; i < 11; i++) {
            crc ^= (data[i] & 0xFF);
            for (int bit = 0; bit < 8; bit++) {
                crc = ((crc & 0x80) != 0) ? ((crc << 1) ^ 0x07) : (crc << 1);
                crc &= 0xFF;
            }
        }
        return crc;
    }

    private static String base32(byte[] data) {
        StringBuilder out = new StringBuilder((data.length * 8 + 4) / 5);
        int buffer = 0;
        int bits = 0;
        for (byte value : data) {
            buffer = (buffer << 8) | (value & 0xFF);
            bits += 8;
            while (bits >= 5) {
                bits -= 5;
                out.append(ALPHABET.charAt((buffer >> bits) & 31));
            }
            buffer &= (1 << bits) - 1;
        }
        if (bits > 0) {
            out.append(ALPHABET.charAt((buffer << (5 - bits)) & 31));
        }
        return out.toString();
    }

    // ------------------------------------------------------------- addresses

    private String vpnIp() {
        try {
            for (NetworkInterface ni : Collections.list(NetworkInterface.getNetworkInterfaces())) {
                if (ni.isLoopback() || !ni.isUp()) continue;
                for (InetAddress address : Collections.list(ni.getInetAddresses())) {
                    if (!(address instanceof Inet4Address)) continue;
                    String ip = address.getHostAddress();
                    String[] octets = ip.split("\\.");
                    if (octets.length != 4) continue;
                    int first = Integer.parseInt(octets[0]);
                    int second = Integer.parseInt(octets[1]);
                    if (first == 100 && second >= 64 && second <= 127) return ip;
                }
            }
        } catch (Exception ignored) {
        }
        return null;
    }

    private String localIp() {
        // WifiManager is the reliable route on Samsung builds: enumerating interfaces can
        // report wlan0 as down to a non-system app.
        try {
            WifiManager wifi = (WifiManager) getApplicationContext()
                    .getSystemService(Context.WIFI_SERVICE);
            if (wifi != null) {
                WifiInfo info = wifi.getConnectionInfo();
                if (info != null && info.getIpAddress() != 0) {
                    int value = info.getIpAddress();
                    byte[] quad = {
                            (byte) (value & 0xff), (byte) ((value >> 8) & 0xff),
                            (byte) ((value >> 16) & 0xff), (byte) ((value >> 24) & 0xff)
                    };
                    return InetAddress.getByAddress(quad).getHostAddress();
                }
            }
        } catch (Exception ignored) {
        }

        String fallback = null;
        try {
            for (NetworkInterface ni : Collections.list(NetworkInterface.getNetworkInterfaces())) {
                if (ni.isLoopback()) continue;
                String name = ni.getName();
                if (name.startsWith("tun") || name.startsWith("rmnet")) continue;
                for (InetAddress address : Collections.list(ni.getInetAddresses())) {
                    if (!(address instanceof Inet4Address)) continue;
                    if (name.startsWith("wlan")) return address.getHostAddress();
                    if (fallback == null) fallback = address.getHostAddress();
                }
            }
        } catch (Exception ignored) {
        }
        return fallback;
    }

    /** Reads the port adbd is serving on. Empty means USB-only. */
    private String adbPort() {
        Process process = null;
        try {
            process = new ProcessBuilder("getprop", "service.adb.tcp.port").start();
            BufferedReader reader = new BufferedReader(new InputStreamReader(process.getInputStream()));
            String line = reader.readLine();
            return line == null ? "" : line.trim();
        } catch (Exception e) {
            return "";
        } finally {
            if (process != null) process.destroy();
        }
    }

    private void toast(String message) {
        Toast.makeText(this, message, Toast.LENGTH_SHORT).show();
    }
}
