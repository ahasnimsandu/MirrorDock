package app.mirrordock.link;

import android.app.Notification;
import android.content.pm.PackageManager;
import android.os.Bundle;
import android.service.notification.NotificationListenerService;
import android.service.notification.StatusBarNotification;
import android.util.Log;

/**
 * Forwards Android notifications to the Mac.
 *
 * Android only exposes notifications to an app the user has granted Notification access to.
 * Once that is switched on in Settings, the system starts and restarts this service by
 * itself, so nothing has to be running for notifications to keep flowing.
 */
public class NotifListener extends NotificationListenerService {

    @Override
    public void onNotificationPosted(StatusBarNotification sbn) {
        if (sbn == null) return;
        if (getPackageName().equals(sbn.getPackageName())) return;

        Notification notification = sbn.getNotification();
        if (notification == null) return;
        Bundle extras = notification.extras;
        if (extras == null) return;
        Log.d("MirrorDockLink", "notification from " + sbn.getPackageName());

        String title = text(extras.getCharSequence(Notification.EXTRA_TITLE));
        String body = text(extras.getCharSequence(Notification.EXTRA_TEXT));
        if (body.isEmpty()) body = text(extras.getCharSequence(Notification.EXTRA_BIG_TEXT));
        if (body.isEmpty()) body = text(extras.getCharSequence(Notification.EXTRA_SUMMARY_TEXT));
        if (title.isEmpty() && body.isEmpty()) return;

        NotifBridge.get().send(json(sbn.getKey(), appName(sbn.getPackageName()), title, body));
    }

    @Override
    public void onListenerConnected() {
        // Nothing to do: the bridge connects lazily on the first notification.
    }

    private String appName(String packageName) {
        try {
            PackageManager pm = getPackageManager();
            return pm.getApplicationLabel(pm.getApplicationInfo(packageName, 0)).toString();
        } catch (Exception e) {
            return packageName;
        }
    }

    private static String text(CharSequence value) {
        return value == null ? "" : value.toString().trim();
    }

    private static String json(String key, String app, String title, String body) {
        StringBuilder out = new StringBuilder(160);
        out.append('{');
        field(out, "key", key);
        out.append(',');
        field(out, "app", app);
        out.append(',');
        field(out, "title", title);
        out.append(',');
        field(out, "text", body);
        out.append('}');
        return out.toString();
    }

    private static void field(StringBuilder out, String name, String value) {
        out.append('"').append(name).append("\":\"").append(escape(value)).append('"');
    }

    private static String escape(String value) {
        StringBuilder escaped = new StringBuilder(value.length() + 8);
        for (int i = 0; i < value.length(); i++) {
            char c = value.charAt(i);
            switch (c) {
                case '"': escaped.append("\\\""); break;
                case '\\': escaped.append("\\\\"); break;
                case '\n': escaped.append("\\n"); break;
                case '\r': escaped.append("\\r"); break;
                case '\t': escaped.append("\\t"); break;
                default:
                    if (c < 0x20) {
                        escaped.append(String.format("\\u%04x", (int) c));
                    } else {
                        escaped.append(c);
                    }
            }
        }
        return escaped.toString();
    }
}
