package app.mirrordock.link;

import android.app.Activity;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.Typeface;
import android.net.wifi.WifiInfo;
import android.net.wifi.WifiManager;
import android.os.Bundle;
import android.provider.Settings;
import android.util.TypedValue;
import android.view.Gravity;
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
 * {@code pm grant} and {@code appops} both refuse. So this app does the next best thing -
 * it shows the address to type and opens the exact screen, removing the menu hunting.
 */
public class MainActivity extends Activity {

    private TextView ipValue;
    private TextView vpnIpValue;
    private TextView portValue;
    private TextView stateValue;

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

        // Connection card
        LinearLayout conn = new LinearLayout(this);
        conn.setOrientation(LinearLayout.VERTICAL);
        TextView connTitle = text("THIS PHONE", 11, dim, true);
        connTitle.setLetterSpacing(0.12f);
        conn.addView(connTitle);

        ipValue = text("—", 20, bright, true);
        ipValue.setPadding(0, dp(6), 0, 0);
        conn.addView(ipValue);

        portValue = text("", 13, dim, false);
        conn.addView(portValue);

        conn.addView(text("PRIVATE VPN ADDRESS", 11, dim, true));
        vpnIpValue = text("Not connected to a VPN", 15, bright, true);
        vpnIpValue.setPadding(0, dp(4), 0, 0);
        conn.addView(vpnIpValue);

        stateValue = text("", 13, dim, false);
        stateValue.setPadding(0, dp(6), 0, 0);
        conn.addView(stateValue);
        root.addView(card(conn));

        // Actions
        root.addView(button("Copy address", v -> copyAddress()));
        root.addView(button("Copy private VPN address", v -> copyVpnAddress()));
        root.addView(button("Open Wireless debugging", v -> openWirelessDebugging()));
        root.addView(button("Refresh", v -> refresh()));

        // Explanation card
        LinearLayout help = new LinearLayout(this);
        help.setOrientation(LinearLayout.VERTICAL);
        TextView helpTitle = text("HOW THIS WORKS", 11, dim, true);
        helpTitle.setLetterSpacing(0.12f);
        help.addView(helpTitle);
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
                        + "Remote: install Tailscale on both devices and sign into the same private network. "
                        + "Enable ADB over TCP from MirrorDock while USB-connected, then copy this phone’s "
                        + "Tailscale IP and connect to IP:5555 on the Mac. Keep the VPN connected and never "
                        + "publish port 5555 to the internet.", 13, dim, false));
        root.addView(card(help));

        root.addView(text("MirrorDock Link 1.0 · MIT", 11, Color.parseColor("#5A6272"), false));

        scroll.addView(root);
        return scroll;
    }

    // -------------------------------------------------------------- actions

    private void copyAddress() {
        String ip = localIp();
        if (ip == null) {
            toast("No Wi-Fi address — join a network first.");
            return;
        }
        String value = ip + ":5555";
        ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
        if (cm != null) cm.setPrimaryClip(ClipData.newPlainText("adb address", value));
        toast("Copied " + value);
    }

    private void copyVpnAddress() {
        String ip = vpnIp();
        if (ip == null) {
            toast("Connect the phone to Tailscale first.");
            return;
        }
        String value = ip + ":5555";
        ClipboardManager cm = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
        if (cm != null) cm.setPrimaryClip(ClipData.newPlainText("private VPN ADB address", value));
        toast("Copied private address " + value);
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
    }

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
