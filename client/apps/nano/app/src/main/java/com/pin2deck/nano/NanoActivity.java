package com.pin2deck.nano;

import com.pin2deck.adb.PairingProvider;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.ActivityInfo;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.os.Build;
import android.os.Bundle;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import com.google.zxing.integration.android.IntentIntegrator;
import com.google.zxing.integration.android.IntentResult;
import org.json.JSONException;

import java.io.IOException;
import java.io.InputStreamReader;


public final class NanoActivity extends Activity implements NanoConnection.Observer {
    static final int BACKGROUND = Color.rgb(20, 32, 28);
    private static final int TEXT = Color.rgb(238, 247, 242);
    private static final int SECONDARY_TEXT = Color.rgb(175, 206, 193);
    private static final String ORIENTATION_KEY = "screen-orientation";
    private static final int[] ORIENTATIONS = {
            ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED,
            Build.VERSION.SDK_INT >= 18 ? ActivityInfo.SCREEN_ORIENTATION_USER_PORTRAIT
                    : ActivityInfo.SCREEN_ORIENTATION_PORTRAIT,
            Build.VERSION.SDK_INT >= 18 ? ActivityInfo.SCREEN_ORIENTATION_USER_LANDSCAPE
                    : ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE
    };

    private NanoConnection connection;
    private SharedPreferences preferences;
    private Pairing pairing;
    private String preferred;
    private NanoScreen screen;
    private ScrollView setup;
    private TextView status;
    private Button reconnect;
    private boolean pausedByUser;

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        preferences = getSharedPreferences("nano-pairing", MODE_PRIVATE);
        setRequestedOrientation(ORIENTATIONS[screenOrientation()]);
        try {
            pairing = Pairing.parse(preferences.getString("pairing", null));
            preferred = preferences.getString("address", null);
        } catch (JSONException ignored) {
            pairing = null;
        }
        connection = new NanoConnection(this, getApplicationContext());
        FrameLayout root = new FrameLayout(this);
        root.setBackgroundColor(BACKGROUND);
        screen = new NanoScreen(this, connection);
        root.addView(screen, new FrameLayout.LayoutParams(-1, -1));
        setup = buildSetup();
        root.addView(setup, new FrameLayout.LayoutParams(-1, -1));
        setContentView(root);
        onStatus(pairing == null ? getString(R.string.deck_open_the_pairing_qr_code_in_pin2deck_on_windows) : getString(R.string.deck_connecting_to_host));
    }

    private ScrollView buildSetup() {
        ScrollView scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        LinearLayout content = new LinearLayout(this);
        content.setOrientation(LinearLayout.VERTICAL);
        content.setGravity(Gravity.CENTER);
        content.setPadding(dp(24), dp(24), dp(24), dp(24));
        scroll.addView(content, new ScrollView.LayoutParams(-1, -2));

        TextView title = new TextView(this);
        title.setText("Pin2Deck Nano");
        title.setTextSize(30);
        title.setTextColor(TEXT);
        title.setGravity(Gravity.CENTER);
        content.addView(title);

        status = new TextView(this);
        status.setTextColor(SECONDARY_TEXT);
        status.setTextSize(16);
        status.setGravity(Gravity.CENTER);
        status.setPadding(0, dp(12), 0, dp(16));
        content.addView(status);

        reconnect = addButton(content, getString(R.string.deck_connect_to_saved_host), () -> {
            pausedByUser = false;
            connect();
        });
        addButton(content, getString(R.string.deck_scan_host_qr_code), () -> new IntentIntegrator(this)
                .setDesiredBarcodeFormats(IntentIntegrator.QR_CODE)
                .setPrompt(getString(R.string.deck_scan_the_pairing_qr_code_in_pin2deck_on_windows))
                .setOrientationLocked(false)
                .setBeepEnabled(false)
                .initiateScan());
        addButton(content, getString(R.string.deck_paste_pairing_info), this::pastePairing);
        addButton(content, getString(R.string.deck_screen_orientation), this::showScreenOrientation);
        addButton(content, getString(R.string.deck_open_source_licenses), this::showLicenses);
        return scroll;
    }

    private int screenOrientation() {
        int index = preferences.getInt(ORIENTATION_KEY, 0);
        return index >= 0 && index < ORIENTATIONS.length ? index : 0;
    }

    private void showScreenOrientation() {
        new AlertDialog.Builder(this)
                .setTitle(getString(R.string.deck_screen_orientation))
                .setSingleChoiceItems(new String[] {getString(R.string.deck_use_device_settings), getString(R.string.deck_portrait), getString(R.string.deck_landscape)}, screenOrientation(), (dialog, which) -> {
                    preferences.edit().putInt(ORIENTATION_KEY, which).apply();
                    dialog.dismiss();
                    setRequestedOrientation(ORIENTATIONS[which]);
                })
                .setNegativeButton(getString(R.string.deck_close), null)
                .show();
    }

    private Button addButton(LinearLayout content, String label, Runnable action) {
        Button button = new Button(this);
        button.setText(label);
        button.setAllCaps(false);
        button.setOnClickListener(view -> action.run());
        content.addView(button, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, -2));
        return button;
    }

    private int dp(int value) {
        return Math.round(getResources().getDisplayMetrics().density * value);
    }

    private void pastePairing() {
        EditText text = new EditText(this);
        text.setHint(getString(R.string.deck_pin2deck_qr_pairing_info));
        text.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_MULTI_LINE |
                InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        text.setMaxLines(5);
        FrameLayout input = new FrameLayout(this);
        input.setPadding(dp(20), dp(8), dp(20), 0);
        input.addView(text, new FrameLayout.LayoutParams(-1, -2));
        new AlertDialog.Builder(this)
                .setTitle(getString(R.string.deck_paste_pairing_info))
                .setView(input)
                .setNegativeButton(getString(R.string.deck_cancel), null)
                .setPositiveButton(getString(R.string.deck_connect), (dialog, which) -> usePairing(text.getText().toString().trim()))
                .show();
    }

    private void showLicenses() {
        StringBuilder notices = new StringBuilder();
        try (InputStreamReader reader = new InputStreamReader(
                getAssets().open("third-party-notices.txt"), "UTF-8")) {
            char[] buffer = new char[4096];
            int length;
            while ((length = reader.read(buffer)) != -1) notices.append(buffer, 0, length);
        } catch (IOException error) {
            notices.append(getString(R.string.deck_cannot_read_license_information));
        }
        TextView text = new TextView(this);
        text.setText(notices);
        text.setPadding(dp(20), dp(8), dp(20), dp(12));
        ScrollView scroll = new ScrollView(this);
        scroll.addView(text);
        new AlertDialog.Builder(this)
                .setTitle(getString(R.string.deck_open_source_licenses))
                .setView(scroll)
                .setPositiveButton(getString(R.string.deck_close), null)
                .show();
    }

    private void usePairing(String text) {
        try {
            Pairing updated = Pairing.parse(text);
            pairing = updated;
            preferred = null;
            pausedByUser = false;
            connect();
        } catch (JSONException error) {
            onStatus(getString(R.string.deck_check_pin2deck_pairing_information));
        }
    }

    private void connect() {
        if (pairing != null) connection.start(pairing, preferred);
    }

    private String adbRequest;
    private final PairingProvider.Receiver adbReceiver = (id, payload) -> {
        try {
            Pairing next = Pairing.parse(payload);
            if (connection.isAuthenticated() && pairing != null && pairing.hostId.equals(next.hostId)
                    && pairing.fingerprint.equals(next.fingerprint)) {
                PairingProvider.finish(id, true);
                return;
            }
            adbRequest = id;
            usePairing(payload);
        } catch (JSONException error) {
            PairingProvider.finish(id, false);
        }
    };

    @Override protected void onResume() {
        super.onResume();
        PairingProvider.listen(adbReceiver);
    }

    @Override protected void onPause() {
        PairingProvider.remove(adbReceiver);
        super.onPause();
    }

    @Override protected void onStart() {
        super.onStart();
        if (!pausedByUser) connect();
    }

    @Override protected void onStop() {
        connection.stop();
        screen.clear();
        super.onStop();
    }

    @Override public void onBackPressed() {
        if (setup.getVisibility() != View.VISIBLE) {
            pausedByUser = true;
            connection.stop();
            onStatus(getString(R.string.deck_host_connection_paused));
        } else {
            super.onBackPressed();
        }
    }

    @Override public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus && Build.VERSION.SDK_INT >= 19) {
            getWindow().getDecorView().setSystemUiVisibility(
                    View.SYSTEM_UI_FLAG_FULLSCREEN | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION |
                            View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY |
                            View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN |
                            View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION |
                            View.SYSTEM_UI_FLAG_LAYOUT_STABLE);
        }
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
        IntentResult scan = IntentIntegrator.parseActivityResult(request, result, data);
        if (scan == null) {
            super.onActivityResult(request, result, data);
        } else if (scan.getContents() != null) {
            usePairing(scan.getContents());
        }
    }

    @Override public void onStatus(String message) {
        screen.clear();
        status.setText(message);
        reconnect.setVisibility(pairing == null ? View.GONE : View.VISIBLE);
        setup.setVisibility(View.VISIBLE);
    }

    @Override public void onAuthenticated(Pairing pairing, String address) {
        if (adbRequest != null) {
            PairingProvider.finish(adbRequest, true);
            adbRequest = null;
        }
        this.pairing = pairing;
        preferred = address;
        preferences.edit().putString("pairing", pairing.encode()).putString("address", address).apply();
    }

    @Override public void onFrame(Bitmap bitmap) {
        setup.setVisibility(View.GONE);
        screen.display(bitmap);
    }
}
