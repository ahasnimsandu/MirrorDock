package app.mirrordock.link;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/**
 * Records the fact that a Mac is attached to this phone.
 *
 * MirrorDock sends this broadcast over the existing ADB link every few seconds while it is
 * mirroring. The activity reads the timestamp, so the phone can honestly say "Connected to
 * <Mac>" instead of leaving the user to guess whether the link is still alive.
 */
public class StatusReceiver extends BroadcastReceiver {

    static final String ACTION = "app.mirrordock.link.STATUS";
    static final String PREFS = "mirrordock";

    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent == null || !ACTION.equals(intent.getAction())) return;
        String host = intent.getStringExtra("host");
        String state = intent.getStringExtra("state");
        String transport = intent.getStringExtra("transport");
        String fps = intent.getStringExtra("fps");
        String latency = intent.getStringExtra("latency");
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit()
                .putString("host", host == null ? "" : host)
                .putString("state", state == null ? "" : state)
                .putString("transport", transport == null ? "" : transport)
                .putString("fps", fps == null ? "" : fps)
                .putString("latency", latency == null ? "" : latency)
                .putLong("at", System.currentTimeMillis())
                .apply();
    }
}
