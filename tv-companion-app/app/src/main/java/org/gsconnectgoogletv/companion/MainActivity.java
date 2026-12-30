package org.gsconnectgoogletv.companion;

import android.Manifest;
import android.app.Activity;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Bundle;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.TextView;

import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.NetworkInterface;
import java.util.Collections;
import java.util.Enumeration;

public class MainActivity extends Activity {
    private Prefs prefs;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setContentView(R.layout.activity_main);

        prefs = new Prefs(this);

        if (Build.VERSION.SDK_INT >= 33) {
            if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS)
                    != PackageManager.PERMISSION_GRANTED) {
                requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, 1);
            }
        }

        startForegroundService(new Intent(this, MuteService.class));

        render();

        findViewById(R.id.regenerate_token_button).setOnClickListener(v -> {
            prefs.regenerateToken();
            render();
        });

        CheckBox pauseMedia = findViewById(R.id.pause_media_checkbox);
        pauseMedia.setChecked(prefs.getPauseMedia());
        pauseMedia.setOnCheckedChangeListener((btn, checked) -> prefs.setPauseMedia(checked));
    }

    private void render() {
        ((TextView) findViewById(R.id.status_text)).setText("Running");
        ((TextView) findViewById(R.id.address_text))
                .setText("IP address (\"host\"): " + localIpAddress());
        ((TextView) findViewById(R.id.port_text))
                .setText("Port (\"port\"): " + Protocol.PORT);
        ((TextView) findViewById(R.id.token_text))
                .setText("Token (\"token\"): " + prefs.getOrCreateToken());
    }

    private String localIpAddress() {
        try {
            Enumeration<NetworkInterface> interfaces = NetworkInterface.getNetworkInterfaces();
            for (NetworkInterface intf : Collections.list(interfaces)) {
                for (InetAddress addr : Collections.list(intf.getInetAddresses())) {
                    if (!addr.isLoopbackAddress() && addr instanceof Inet4Address)
                        return addr.getHostAddress();
                }
            }
        } catch (Exception ignored) {
        }
        return "(unknown -- check Settings > Network on this TV)";
    }
}
