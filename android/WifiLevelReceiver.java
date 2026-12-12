package local.airtel.dashboard.signal;

import android.content.BroadcastReceiver;
import android.content.ContentResolver;
import android.content.ContentUris;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.net.wifi.SupplicantState;
import android.net.wifi.WifiInfo;
import android.net.wifi.WifiManager;
import android.provider.MediaStore;
import android.util.Log;

import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;

public final class WifiLevelReceiver extends BroadcastReceiver {
    private static final String DIRECTORY = "Download/AirtelDashboard/";
    private static final String FILENAME = "wifi-level.txt";

    @Override
    public void onReceive(Context context, Intent intent) {
        if (!"local.airtel.dashboard.signal.READ_LEVEL".equals(intent.getAction())) return;
        String token = intent.getStringExtra("token");
        String level = readLevel(context);
        if (token == null || !token.matches("[a-f0-9]{32}")) {
            setResultData("airtel-wifi:" + level);
            return;
        }
        PendingResult pending = goAsync();
        new Thread(() -> {
            try {
                ContentResolver resolver = context.getContentResolver();
                Uri record = findOrCreate(resolver);
                try (OutputStream output = resolver.openOutputStream(record, "rwt")) {
                    if (output != null) output.write((token + " " + level + "\n").getBytes(StandardCharsets.US_ASCII));
                }
            } catch (IOException | RuntimeException error) {
                Log.w("DashboardWiFi", "Could not write local signal reading", error);
            } finally {
                pending.finish();
            }
        }, "airtel-wifi-reply").start();
    }

    private Uri findOrCreate(ContentResolver resolver) throws IOException {
        Uri downloads = MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY);
        String[] columns = {MediaStore.Downloads._ID};
        String filter = MediaStore.Downloads.DISPLAY_NAME + "=? AND " + MediaStore.Downloads.RELATIVE_PATH + "=?";
        try (Cursor files = resolver.query(downloads, columns, filter, new String[]{FILENAME, DIRECTORY}, null)) {
            if (files != null && files.moveToFirst()) return ContentUris.withAppendedId(downloads, files.getLong(0));
        }
        ContentValues metadata = new ContentValues();
        metadata.put(MediaStore.Downloads.DISPLAY_NAME, FILENAME);
        metadata.put(MediaStore.Downloads.RELATIVE_PATH, DIRECTORY);
        metadata.put(MediaStore.Downloads.MIME_TYPE, "text/plain");
        Uri created = resolver.insert(downloads, metadata);
        if (created == null) throw new IOException("MediaStore did not create the signal file");
        return created;
    }

    @SuppressWarnings("deprecation")
    private String readLevel(Context context) {
        WifiManager wifi = context.getApplicationContext().getSystemService(WifiManager.class);
        if (wifi == null) return "unavailable";
        WifiInfo info = wifi.getConnectionInfo();
        if (!wifi.isWifiEnabled() || info == null || info.getSupplicantState() != SupplicantState.COMPLETED) {
            return "disconnected";
        }
        int rssi = info.getRssi();
        int maximum = wifi.getMaxSignalLevel();
        return rssi > -127 && maximum > 0 ? wifi.calculateSignalLevel(rssi) + "/" + maximum : "unavailable";
    }
}
