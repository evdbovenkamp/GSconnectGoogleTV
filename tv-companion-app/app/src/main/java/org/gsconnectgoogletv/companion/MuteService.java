package org.gsconnectgoogletv.companion;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Service;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.graphics.PixelFormat;
import android.media.AudioAttributes;
import android.media.AudioFocusRequest;
import android.media.AudioManager;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.provider.Settings;
import android.util.Log;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.WindowManager;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;

/**
 * Runs for as long as the TV is on: listens on a local TCP port for two
 * commands from GSConnect ("a call started", "a call ended") and mutes or
 * restores this TV's audio (and optionally pauses/resumes playback)
 * accordingly.
 *
 * All "did we actually need to do anything" decisions are made here, against
 * AudioManager's real state, not assumed by the caller -- see Protocol.java.
 */
public class MuteService extends Service {
    private static final String TAG = "MuteService";
    private static final String CHANNEL_ID = "mute_service";
    private static final int NOTIFICATION_ID = 1;
    private static final String CALL_CHANNEL_ID = "call_mute_alert";
    private static final int CALL_NOTIFICATION_ID = 2;

    /**
     * If neither a CALL_END nor a manual override has arrived within this
     * long after a CALL_START, restore everything anyway. A safety net
     * against a lost/failed CALL_END leaving the TV muted indefinitely.
     */
    private static final long SAFETY_TIMEOUT_MS = 3 * 60 * 60 * 1000; // 3 hours

    // AudioManager sends these on every Android version this app supports,
    // but they're not part of the public SDK (no Java constant to reference,
    // @hide'd from the stub android.jar) -- so the literal strings, which
    // have been stable for over a decade, are used directly instead.
    private static final String ACTION_VOLUME_CHANGED = "android.media.VOLUME_CHANGED_ACTION";
    private static final String ACTION_STREAM_MUTE_CHANGED = "android.media.STREAM_MUTE_CHANGED_ACTION";
    private static final String EXTRA_VOLUME_STREAM_TYPE = "android.media.EXTRA_VOLUME_STREAM_TYPE";
    private static final String EXTRA_VOLUME_STREAM_VALUE = "android.media.EXTRA_VOLUME_STREAM_VALUE";
    private static final String EXTRA_PREV_VOLUME_STREAM_VALUE = "android.media.EXTRA_PREV_VOLUME_STREAM_VALUE";
    private static final String EXTRA_STREAM_VOLUME_MUTED = "android.media.EXTRA_STREAM_VOLUME_MUTED";

    private ServerSocket serverSocket;
    private Thread acceptThread;
    private volatile boolean running = false;

    private AudioManager audioManager;
    private Prefs prefs;

    // Only touched while holding `this` as a lock.
    private boolean mutedByUs = false;
    private boolean pausedByUs = false;
    private AudioFocusRequest focusRequest = null;

    // Only touched on the main thread (see showOverlay()/hideOverlay()).
    private WindowManager windowManager;
    private android.view.View overlayView;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final Runnable safetyTimeout = () ->
            restoreNow("no CALL_END within " + (SAFETY_TIMEOUT_MS / 60_000) + " minutes");

    /**
     * Detects the TV's volume/mute being changed by anything other than this
     * service -- the remote's own volume keys, another app, the Settings UI
     * -- while we're holding it muted/paused for a call, and treats that as
     * "the user wants it back", regardless of whether CALL_END ever arrives.
     * Both are system-protected broadcasts AudioManager sends on every
     * Android TV / Google TV device, not something tied to a specific
     * remote or OEM skin (ACTION_STREAM_MUTE_CHANGED since API 28;
     * ACTION_VOLUME_CHANGED on every version this app supports).
     */
    private final BroadcastReceiver volumeOverrideReceiver = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent intent) {
            String action = intent.getAction();
            int stream = intent.getIntExtra(EXTRA_VOLUME_STREAM_TYPE, -1);
            if (stream != AudioManager.STREAM_MUSIC)
                return;

            if (ACTION_STREAM_MUTE_CHANGED.equals(action)) {
                boolean muted = intent.getBooleanExtra(EXTRA_STREAM_VOLUME_MUTED, true);
                if (!muted)
                    onManualOverride();
            } else if (ACTION_VOLUME_CHANGED.equals(action)) {
                int value = intent.getIntExtra(EXTRA_VOLUME_STREAM_VALUE, -1);
                int prev = intent.getIntExtra(EXTRA_PREV_VOLUME_STREAM_VALUE, -1);
                if (value > prev)
                    onManualOverride();
            }
        }
    };

    @Override
    public void onCreate() {
        super.onCreate();
        audioManager = (AudioManager) getSystemService(AUDIO_SERVICE);
        prefs = new Prefs(this);
        windowManager = (WindowManager) getSystemService(WINDOW_SERVICE);

        IntentFilter filter = new IntentFilter();
        filter.addAction(ACTION_STREAM_MUTE_CHANGED);
        filter.addAction(ACTION_VOLUME_CHANGED);
        registerReceiver(volumeOverrideReceiver, filter);

        startForeground(NOTIFICATION_ID, buildNotification());
        startListening();
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        return START_STICKY;
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public void onDestroy() {
        running = false;
        if (serverSocket != null) {
            try {
                serverSocket.close();
            } catch (IOException ignored) {
            }
        }
        try {
            unregisterReceiver(volumeOverrideReceiver);
        } catch (RuntimeException ignored) {
        }
        mainHandler.removeCallbacks(safetyTimeout);
        hideOverlay();
        super.onDestroy();
    }

    private Notification buildNotification() {
        NotificationManager nm = getSystemService(NotificationManager.class);
        NotificationChannel channel = new NotificationChannel(
                CHANNEL_ID, "GSConnect TV Companion", NotificationManager.IMPORTANCE_LOW);
        channel.setDescription("Shows when this TV is listening for call mute commands");
        nm.createNotificationChannel(channel);

        return new Notification.Builder(this, CHANNEL_ID)
                .setContentTitle("GSConnect TV Companion")
                .setContentText("Listening for call mute commands on port " + Protocol.PORT)
                .setSmallIcon(android.R.drawable.ic_lock_silent_mode)
                .setOngoing(true)
                .build();
    }

    /** Shown only while this service actually muted/paused something for a call. */
    private void showCallAlert() {
        NotificationManager nm = getSystemService(NotificationManager.class);
        NotificationChannel channel = new NotificationChannel(
                CALL_CHANNEL_ID, "Call mute alert", NotificationManager.IMPORTANCE_HIGH);
        channel.setDescription("Shown while this TV is muted because the phone is ringing or in a call");
        nm.createNotificationChannel(channel);

        Notification notification = new Notification.Builder(this, CALL_CHANNEL_ID)
                .setContentTitle("Phone call")
                .setContentText("TV muted" + (pausedByUs ? " and paused" : ""))
                .setSmallIcon(android.R.drawable.ic_lock_silent_mode)
                .setOngoing(true)
                .setCategory(Notification.CATEGORY_CALL)
                .build();
        nm.notify(CALL_NOTIFICATION_ID, notification);
    }

    private void hideCallAlert() {
        getSystemService(NotificationManager.class).cancel(CALL_NOTIFICATION_ID);
    }

    /**
     * An on-screen icon in the corner while muted, for TVs where a
     * notification isn't drawn over a fullscreen app. Needs the "display
     * over other apps" permission (Settings > Apps > Special app access);
     * if it isn't granted, this silently does nothing -- muting itself
     * never depends on it.
     */
    private void showOverlay() {
        if (!Settings.canDrawOverlays(this))
            return;

        mainHandler.post(() -> {
            if (overlayView != null)
                return;

            float density = getResources().getDisplayMetrics().density;

            ImageView icon = new ImageView(this);
            icon.setImageResource(android.R.drawable.sym_action_call);
            icon.setColorFilter(0xFFFFFFFF, android.graphics.PorterDuff.Mode.SRC_IN);
            int iconSize = (int) (64 * density);
            icon.setLayoutParams(new LinearLayout.LayoutParams(iconSize, iconSize));

            TextView label = new TextView(this);
            label.setText("Call");
            label.setTextColor(0xFFFFFFFF);
            label.setTextSize(20);
            label.setGravity(Gravity.CENTER);
            label.setPadding(0, (int) (4 * density), 0, 0);

            LinearLayout layout = new LinearLayout(this);
            layout.setOrientation(LinearLayout.VERTICAL);
            layout.setGravity(Gravity.CENTER);
            layout.addView(icon);
            layout.addView(label);

            WindowManager.LayoutParams params = new WindowManager.LayoutParams(
                    WindowManager.LayoutParams.WRAP_CONTENT,
                    WindowManager.LayoutParams.WRAP_CONTENT,
                    WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                    WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE |
                            WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
                    PixelFormat.TRANSLUCENT);
            params.gravity = Gravity.CENTER;

            try {
                windowManager.addView(layout, params);
                overlayView = layout;
            } catch (RuntimeException e) {
                Log.w(TAG, "could not show overlay icon", e);
            }
        });
    }

    private void hideOverlay() {
        mainHandler.post(() -> {
            if (overlayView == null)
                return;

            try {
                windowManager.removeView(overlayView);
            } catch (RuntimeException ignored) {
            }
            overlayView = null;
        });
    }

    private void startListening() {
        if (running)
            return;
        running = true;

        acceptThread = new Thread(() -> {
            try {
                serverSocket = new ServerSocket(Protocol.PORT);
                Log.i(TAG, "Listening on port " + Protocol.PORT);

                while (running) {
                    try {
                        Socket client = serverSocket.accept();
                        Thread handler = new Thread(() -> handleClient(client));
                        handler.setDaemon(true);
                        handler.start();
                    } catch (IOException e) {
                        if (running)
                            Log.w(TAG, "accept() failed", e);
                    }
                }
            } catch (IOException e) {
                Log.e(TAG, "Could not open server socket on port " + Protocol.PORT, e);
            }
        }, "MuteService-accept");
        acceptThread.setDaemon(true);
        acceptThread.start();
    }

    private void handleClient(Socket client) {
        try (Socket socket = client) {
            socket.setSoTimeout(Protocol.SOCKET_TIMEOUT_MS);

            String line = readOneLine(socket.getInputStream());
            String reply = handleLine(line);

            OutputStream out = socket.getOutputStream();
            out.write((reply + "\n").getBytes(StandardCharsets.UTF_8));
            out.flush();
        } catch (IOException e) {
            Log.w(TAG, "Client handling failed", e);
        }
    }

    /** Reads a single newline-terminated line, bounded by MAX_LINE_LENGTH. */
    private String readOneLine(java.io.InputStream in) throws IOException {
        BufferedReader reader = new BufferedReader(
                new InputStreamReader(in, StandardCharsets.UTF_8), Protocol.MAX_LINE_LENGTH);
        char[] buf = new char[Protocol.MAX_LINE_LENGTH];
        int total = 0;

        while (total < buf.length) {
            int c = reader.read();
            if (c == -1 || c == '\n')
                break;
            buf[total++] = (char) c;
        }

        return new String(buf, 0, total).trim();
    }

    private String handleLine(String line) {
        int space = line.indexOf(' ');
        if (space < 0)
            return "ERR malformed request";

        String token = line.substring(0, space);
        String command = line.substring(space + 1).trim();

        String expected = prefs.getOrCreateToken();
        if (!constantTimeEquals(token, expected))
            return "ERR bad token";

        switch (command) {
            case Protocol.COMMAND_CALL_START:
                onCallStart();
                return Protocol.REPLY_OK;
            case Protocol.COMMAND_CALL_END:
                onCallEnd();
                return Protocol.REPLY_OK;
            default:
                return "ERR unknown command";
        }
    }

    private boolean constantTimeEquals(String a, String b) {
        return MessageDigest.isEqual(
                a.getBytes(StandardCharsets.UTF_8),
                b.getBytes(StandardCharsets.UTF_8));
    }

    private synchronized void onCallStart() {
        try {
            if (!audioManager.isStreamMute(AudioManager.STREAM_MUSIC)) {
                audioManager.adjustStreamVolume(
                        AudioManager.STREAM_MUSIC, AudioManager.ADJUST_MUTE, 0);
                mutedByUs = true;
            }

            if (prefs.getPauseMedia()) {
                // dispatchMediaKeyEvent() only reaches an app that has
                // registered an active MediaSession; request audio focus
                // too (the standard way Android asks an app to pause for an
                // interruption like an incoming call) so apps that don't
                // use a MediaSession, but do handle focus loss, also pause.
                if (audioManager.isMusicActive()) {
                    sendMediaKey(KeyEvent.KEYCODE_MEDIA_PAUSE);
                    pausedByUs = true;
                }

                if (focusRequest == null) {
                    AudioFocusRequest request = new AudioFocusRequest.Builder(
                            AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                            .setAudioAttributes(new AudioAttributes.Builder()
                                    .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                                    .build())
                            .build();

                    if (audioManager.requestAudioFocus(request) ==
                            AudioManager.AUDIOFOCUS_REQUEST_GRANTED)
                        focusRequest = request;
                }
            }

            if (mutedByUs || pausedByUs) {
                showCallAlert();
                showOverlay();
                mainHandler.removeCallbacks(safetyTimeout);
                mainHandler.postDelayed(safetyTimeout, SAFETY_TIMEOUT_MS);
            }
        } catch (RuntimeException e) {
            Log.w(TAG, "onCallStart failed", e);
        }
    }

    private synchronized void onCallEnd() {
        restoreNow("CALL_END received");
    }

    /** See volumeOverrideReceiver. */
    private synchronized void onManualOverride() {
        if (mutedByUs || pausedByUs)
            restoreNow("volume/mute changed by something other than this app");
    }

    /**
     * Undoes only what this service actually changed (mutedByUs/pausedByUs),
     * whatever the reason: a real CALL_END, the safety timeout, or the user
     * overriding it manually. Safe to call redundantly -- eg. if the volume
     * was already raised manually and the real CALL_END arrives afterwards,
     * the adjustStreamVolume/sendMediaKey calls below are then harmless
     * no-ops.
     */
    private synchronized void restoreNow(String reason) {
        try {
            mainHandler.removeCallbacks(safetyTimeout);

            if (mutedByUs) {
                audioManager.adjustStreamVolume(
                        AudioManager.STREAM_MUSIC, AudioManager.ADJUST_UNMUTE, 0);
                mutedByUs = false;
            }

            if (pausedByUs) {
                sendMediaKey(KeyEvent.KEYCODE_MEDIA_PLAY);
                pausedByUs = false;
            }

            if (focusRequest != null) {
                audioManager.abandonAudioFocusRequest(focusRequest);
                focusRequest = null;
            }

            hideCallAlert();
            hideOverlay();
            Log.i(TAG, "restored (" + reason + ")");
        } catch (RuntimeException e) {
            Log.w(TAG, "restoreNow failed", e);
        }
    }

    private void sendMediaKey(int keyCode) {
        long now = android.os.SystemClock.uptimeMillis();
        audioManager.dispatchMediaKeyEvent(new KeyEvent(now, now, KeyEvent.ACTION_DOWN, keyCode, 0));
        audioManager.dispatchMediaKeyEvent(new KeyEvent(now, now, KeyEvent.ACTION_UP, keyCode, 0));
    }
}
