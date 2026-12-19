package com.pocketpad.app.haptics;

import android.content.Context;
import android.os.Build;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.os.VibratorManager;

/** Bridges Xbox large/small motor rumble values (0..255) to Android Vibrator / VibratorManager. */
public final class HapticsHelper {
    private static volatile long lastRumbleAtMs = 0L;

    private HapticsHelper() {}

    private static Vibrator getVibrator(Context context) {
        if (context == null) return null;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            VibratorManager vm = (VibratorManager) context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE);
            return vm != null ? vm.getDefaultVibrator() : null;
        } else {
            @SuppressWarnings("deprecation")
            Vibrator v = (Vibrator) context.getSystemService(Context.VIBRATOR_SERVICE);
            return v;
        }
    }

    public static void rumble(Context context, int large, int small) {
        Vibrator vibrator = getVibrator(context);
        if (vibrator == null || !vibrator.hasVibrator()) return;

        int l = Math.max(0, Math.min(255, large));
        int s = Math.max(0, Math.min(255, small));

        try {
            if (l == 0 && s == 0) {
                vibrator.cancel();
                return;
            }
            long now = System.currentTimeMillis();
            if (now - lastRumbleAtMs < 45L) {
                return;
            }
            lastRumbleAtMs = now;

            int amplitude = Math.max(1, Math.min(255, Math.max(l, (int) (s * 0.85f))));
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                int effAmp = vibrator.hasAmplitudeControl() ? amplitude : VibrationEffect.DEFAULT_AMPLITUDE;
                vibrator.vibrate(VibrationEffect.createOneShot(110L, effAmp));
            } else {
                @SuppressWarnings("deprecation")
                long dur = 110L;
                vibrator.vibrate(dur);
            }
        } catch (SecurityException ignored) {
        }
    }

    public static void tapPulse(Context context, boolean enabled) {
        if (!enabled) return;
        Vibrator vibrator = getVibrator(context);
        if (vibrator == null || !vibrator.hasVibrator()) return;
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                vibrator.vibrate(VibrationEffect.createPredefined(VibrationEffect.EFFECT_TICK));
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator.vibrate(VibrationEffect.createOneShot(12L, 64));
            }
        } catch (SecurityException ignored) {
        }
    }

    public static void cancel(Context context) {
        Vibrator vibrator = getVibrator(context);
        if (vibrator == null) return;
        try {
            vibrator.cancel();
        } catch (SecurityException ignored) {
        }
    }
}
