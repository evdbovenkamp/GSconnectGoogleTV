package org.gsconnectgoogletv.companion;

import android.content.Context;
import android.content.SharedPreferences;
import android.util.Base64;

import java.security.SecureRandom;

/** Small wrapper around the app's one SharedPreferences file. */
final class Prefs {
    private static final String FILE = "gsconnect_googletv_companion";
    private static final String KEY_TOKEN = "token";
    private static final String KEY_PAUSE_MEDIA = "pause_media";

    private final SharedPreferences prefs;

    Prefs(Context context) {
        prefs = context.getApplicationContext()
                .getSharedPreferences(FILE, Context.MODE_PRIVATE);
    }

    /** Returns the auth token, generating and persisting a new one if needed. */
    String getOrCreateToken() {
        String existing = prefs.getString(KEY_TOKEN, null);
        if (existing != null && !existing.isEmpty())
            return existing;

        return regenerateToken();
    }

    String regenerateToken() {
        byte[] bytes = new byte[18];
        new SecureRandom().nextBytes(bytes);
        String token = Base64.encodeToString(bytes, Base64.NO_WRAP | Base64.URL_SAFE);
        prefs.edit().putString(KEY_TOKEN, token).apply();
        return token;
    }

    boolean getPauseMedia() {
        return prefs.getBoolean(KEY_PAUSE_MEDIA, true);
    }

    void setPauseMedia(boolean value) {
        prefs.edit().putBoolean(KEY_PAUSE_MEDIA, value).apply();
    }
}
