package app.mirrordock.link;

import android.util.Log;

import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Writes notification events to the Mac.
 *
 * The Mac runs {@code adb reverse tcp:8766 tcp:8766}, which maps this phone's loopback port
 * 8766 back to the Mac's own loopback. So a plain socket to 127.0.0.1 arrives in MirrorDock
 * over USB or Wi-Fi, with no server, no account and no extra permission. When the Mac is not
 * listening (app closed, or no reverse rule) the socket simply fails and the next event tries
 * again, so nothing has to be started or stopped by hand.
 */
final class NotifBridge {

    static final int PORT = 8766;
    private static final String TAG = "MirrorDockLink";
    private static final long RETRY_DELAY_MS = 4000;

    private static NotifBridge instance;

    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private Socket socket;
    private OutputStream out;
    private long lastAttempt;

    static synchronized NotifBridge get() {
        if (instance == null) instance = new NotifBridge();
        return instance;
    }

    void send(final String line) {
        worker.execute(() -> write(line));
    }

    private boolean connected() {
        return socket != null && socket.isConnected() && !socket.isClosed();
    }

    private boolean ensureConnected() {
        if (connected()) return true;
        long now = System.currentTimeMillis();
        if (now - lastAttempt < RETRY_DELAY_MS) return false;
        lastAttempt = now;
        try {
            Socket candidate = new Socket();
            candidate.connect(new InetSocketAddress("127.0.0.1", PORT), 1200);
            candidate.setTcpNoDelay(true);
            socket = candidate;
            out = candidate.getOutputStream();
            Log.i(TAG, "notification bridge connected to the Mac");
            return true;
        } catch (Exception e) {
            Log.w(TAG, "notification bridge offline: " + e.getMessage());
            close();
            return false;
        }
    }

    private void write(String line) {
        if (!ensureConnected()) return;
        try {
            out.write((line + "\n").getBytes(StandardCharsets.UTF_8));
            out.flush();
        } catch (Exception e) {
            // The Mac went away or the reverse rule was removed; reconnect on the next event.
            Log.w(TAG, "notification write failed: " + e.getMessage());
            close();
        }
    }

    private void close() {
        try {
            if (socket != null) socket.close();
        } catch (Exception ignored) {
        }
        socket = null;
        out = null;
    }
}
