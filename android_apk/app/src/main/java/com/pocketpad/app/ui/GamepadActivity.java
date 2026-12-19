package com.pocketpad.app.ui;

import android.app.AlertDialog;
import android.content.pm.ActivityInfo;
import android.os.Bundle;
import android.view.View;
import android.view.WindowManager;
import android.widget.LinearLayout;
import android.widget.PopupMenu;
import android.widget.SeekBar;
import android.widget.Switch;
import android.widget.TextView;

import androidx.appcompat.app.AppCompatActivity;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsCompat;
import androidx.core.view.WindowInsetsControllerCompat;

import com.pocketpad.app.R;
import com.pocketpad.app.net.ControllerClient;

public class GamepadActivity extends AppCompatActivity implements ControllerClient.StateListener {

    private ControllerClient client;
    private GamepadView gamepadView;
    private View hudDot;
    private TextView tvPing;
    private TextView tvProfile;
    private TextView tvVigembusWarn;
    private View disconnectOverlay;
    private TextView tvDisconnectReason;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        enableImmersiveMode();

        setContentView(R.layout.activity_gamepad);
        client = ControllerClient.getInstance(this);

        gamepadView = findViewById(R.id.gamepad_view);
        gamepadView.setControllerClient(client);

        hudDot = findViewById(R.id.hud_dot);
        tvPing = findViewById(R.id.tv_hud_ping);
        tvProfile = findViewById(R.id.tv_hud_profile);
        tvVigembusWarn = findViewById(R.id.tv_vigembus_warn);
        disconnectOverlay = findViewById(R.id.disconnect_overlay);
        tvDisconnectReason = findViewById(R.id.tv_disconnect_reason);

        findViewById(R.id.btn_hud_profile).setOnClickListener(this::showProfileMenu);
        findViewById(R.id.btn_hud_settings).setOnClickListener(v -> showSettingsDialog());
        findViewById(R.id.btn_hud_disconnect).setOnClickListener(v -> disconnectAndExit());
        findViewById(R.id.btn_back_to_hosts).setOnClickListener(v -> disconnectAndExit());
        findViewById(R.id.btn_reconnect).setOnClickListener(v -> {
            if (client.getConnectedHost() != null) {
                client.connect(client.getConnectedHost());
            }
        });
    }

    private void enableImmersiveMode() {
        WindowCompat.setDecorFitsSystemWindows(getWindow(), false);
        WindowInsetsControllerCompat controller = WindowCompat.getInsetsController(getWindow(), getWindow().getDecorView());
        if (controller != null) {
            controller.setSystemBarsBehavior(WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
            controller.hide(WindowInsetsCompat.Type.systemBars());
        }
    }

    @Override
    public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus) {
            enableImmersiveMode();
        }
    }

    @Override
    protected void onStart() {
        super.onStart();
        client.addListener(this);
        renderHud();
    }

    @Override
    protected void onResume() {
        super.onResume();
        enableImmersiveMode();
    }

    @Override
    protected void onPause() {
        if (gamepadView != null) {
            gamepadView.clearAllTouches();
        }
        if (client != null) {
            client.sendResetAll();
        }
        super.onPause();
    }

    @Override
    protected void onStop() {
        if (client != null) {
            client.sendResetAll();
            client.removeListener(this);
        }
        super.onStop();
    }

    @Override
    public void onBackPressed() {
        disconnectAndExit();
    }

    private void disconnectAndExit() {
        if (gamepadView != null) {
            gamepadView.clearAllTouches();
        }
        client.disconnect(true);
        finish();
    }

    private void showProfileMenu(View anchor) {
        PopupMenu menu = new PopupMenu(this, anchor);
        for (String p : client.getAvailableProfiles()) {
            menu.getMenu().add(profileLabel(p)).setOnMenuItemClickListener(item -> {
                client.setProfile(p);
                return true;
            });
        }
        menu.show();
    }

    private String profileLabel(String p) {
        switch (p) {
            case "xbox_default":
                return "Xbox 360";
            case "kbm_fps":
                return "KBM FPS";
            case "kbm_platformer":
                return "KBM Plat";
            default:
                return p;
        }
    }

    private void showSettingsDialog() {
        float density = getResources().getDisplayMetrics().density;
        int pad = (int) (18 * density);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(pad, pad / 2, pad, pad / 2);

        TextView tvDz = new TextView(this);
        tvDz.setText("Stick Deadzone: " + Math.round(client.getDeadzone() * 100) + "%");
        tvDz.setTextColor(0xFFE2E8F0);
        root.addView(tvDz);

        SeekBar sbDz = new SeekBar(this);
        sbDz.setMax(35);
        sbDz.setProgress(Math.round(client.getDeadzone() * 100));
        sbDz.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override
            public void onProgressChanged(SeekBar seekBar, int progress, boolean fromUser) {
                tvDz.setText("Stick Deadzone: " + progress + "%");
                if (fromUser) {
                    client.updateSettings(progress / 100.0f, client.isHapticsEnabled(),
                            client.isTriggerAnalogDrag(), client.isDpadSwipeMode());
                }
            }
            @Override public void onStartTrackingTouch(SeekBar seekBar) {}
            @Override public void onStopTrackingTouch(SeekBar seekBar) {}
        });
        root.addView(sbDz);

        Switch swHaptics = new Switch(this);
        swHaptics.setText("Xbox Rumble & Touch Haptics");
        swHaptics.setTextColor(0xFFE2E8F0);
        swHaptics.setChecked(client.isHapticsEnabled());
        swHaptics.setPadding(0, (int) (12 * density), 0, (int) (8 * density));
        swHaptics.setOnCheckedChangeListener((b, checked) ->
                client.updateSettings(client.getDeadzone(), checked,
                        client.isTriggerAnalogDrag(), client.isDpadSwipeMode()));
        root.addView(swHaptics);

        Switch swTrig = new Switch(this);
        swTrig.setText("Analog Trigger Slide (LT/RT)");
        swTrig.setTextColor(0xFFE2E8F0);
        swTrig.setChecked(client.isTriggerAnalogDrag());
        swTrig.setPadding(0, (int) (8 * density), 0, (int) (8 * density));
        swTrig.setOnCheckedChangeListener((b, checked) ->
                client.updateSettings(client.getDeadzone(), client.isHapticsEnabled(),
                        checked, client.isDpadSwipeMode()));
        root.addView(swTrig);

        TextView tvSlot = new TextView(this);
        tvSlot.setText("Player Slot: P" + (client.getPlayerId() + 1));
        tvSlot.setTextColor(0xFF94A3B8);
        tvSlot.setPadding(0, (int) (10 * density), 0, (int) (4 * density));
        root.addView(tvSlot);

        String[] slots = {"P1", "P2", "P3", "P4"};
        LinearLayout slotRow = new LinearLayout(this);
        slotRow.setOrientation(LinearLayout.HORIZONTAL);
        for (int i = 0; i < slots.length; i++) {
            final int slotIdx = i;
            TextView chip = new TextView(this);
            chip.setText(slots[i]);
            chip.setPadding((int) (14 * density), (int) (8 * density), (int) (14 * density), (int) (8 * density));
            chip.setTextColor(client.getPlayerId() == slotIdx ? 0xFF080C14 : 0xFFE2E8F0);
            chip.setBackgroundColor(client.getPlayerId() == slotIdx ? 0xFF38BDF8 : 0xFF1E293B);
            chip.setOnClickListener(v -> {
                client.setPlayerId(slotIdx);
                tvSlot.setText("Player Slot: P" + (slotIdx + 1));
            });
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT);
            lp.rightMargin = (int) (8 * density);
            slotRow.addView(chip, lp);
        }
        root.addView(slotRow);

        new AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
                .setTitle("Controller Settings")
                .setView(root)
                .setPositiveButton("Done", null)
                .show();
    }

    @Override
    public void onStateChanged() {
        renderHud();
    }

    private void renderHud() {
        Double rtt = client.getRttMs();
        if (rtt == null) {
            tvPing.setText("-- ms");
            tvPing.setTextColor(0xFF94A3B8);
            hudDot.setBackgroundColor(client.getPhase() == ControllerClient.Phase.CONNECTED ? 0xFF22C55E : 0xFFEF4444);
        } else {
            long ms = Math.round(rtt);
            tvPing.setText(ms + " ms");
            int c = ms < 20 ? 0xFF22C55E : (ms < 55 ? 0xFFEAB308 : 0xFFEF4444);
            tvPing.setTextColor(c);
            hudDot.setBackgroundColor(c);
        }

        tvProfile.setText(profileLabel(client.getActiveProfile()));
        tvVigembusWarn.setVisibility(
                !client.isVigembusAvailable() && "xbox_default".equals(client.getActiveProfile())
                        ? View.VISIBLE : View.GONE
        );

        if (client.getPhase() == ControllerClient.Phase.ERROR) {
            disconnectOverlay.setVisibility(View.VISIBLE);
            tvDisconnectReason.setText(client.getErrorMessage() != null ? client.getErrorMessage() : "Connection lost");
        } else {
            disconnectOverlay.setVisibility(View.GONE);
        }
    }
}
