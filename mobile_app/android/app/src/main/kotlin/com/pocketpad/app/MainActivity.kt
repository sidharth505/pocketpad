package com.pocketpad.app

import android.content.Context
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.math.max
import kotlin.math.min

class MainActivity : FlutterActivity() {
    private val hapticsChannel = "com.pocketpad.app/haptics"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, hapticsChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "rumble" -> {
                        val large = (call.argument<Number>("large")?.toInt() ?: 0).coerceIn(0, 255)
                        val small = (call.argument<Number>("small")?.toInt() ?: 0).coerceIn(0, 255)
                        val durationMs = (call.argument<Number>("durationMs")?.toInt() ?: 120).coerceIn(20, 500)
                        triggerRumble(large, small, durationMs)
                        result.success(null)
                    }
                    "cancel" -> {
                        try {
                            getVibrator()?.cancel()
                        } catch (_: SecurityException) {}
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun getVibrator(): Vibrator? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val manager = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
            manager?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
    }

    private fun triggerRumble(large: Int, small: Int, durationMs: Int) {
        val vibrator = getVibrator() ?: return
        if (!vibrator.hasVibrator()) return

        try {
            if (large == 0 && small == 0) {
                vibrator.cancel()
                return
            }

            // Combine large (low-freq) and small (high-freq) Xbox motors into Android amplitude (1..255)
            val combinedAmplitude = max(large, min(255, (small * 0.85).toInt())).coerceIn(1, 255)

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val amplitude = if (vibrator.hasAmplitudeControl()) {
                    combinedAmplitude
                } else {
                    VibrationEffect.DEFAULT_AMPLITUDE
                }
                vibrator.vibrate(VibrationEffect.createOneShot(durationMs.toLong(), amplitude))
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(durationMs.toLong())
            }
        } catch (_: SecurityException) {
            // Ignore if vibration permission is revoked by OS policy.
        }
    }
}
