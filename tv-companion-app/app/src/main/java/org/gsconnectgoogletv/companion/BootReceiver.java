package org.gsconnectgoogletv.companion;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/**
 * Starts MuteService after the TV reboots, or right after this app itself
 * is updated, without needing the app's own activity to be opened. Starting
 * a foreground service while handling BOOT_COMPLETED or
 * MY_PACKAGE_REPLACED is one of the exemptions Android grants from its
 * background-start restrictions.
 */
public class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        String action = intent.getAction();

        if (!Intent.ACTION_BOOT_COMPLETED.equals(action) &&
                !Intent.ACTION_MY_PACKAGE_REPLACED.equals(action))
            return;

        context.startForegroundService(new Intent(context, MuteService.class));
    }
}
