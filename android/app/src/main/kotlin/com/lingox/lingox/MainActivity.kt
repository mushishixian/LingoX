package com.lingox.lingox

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    /** One vibration step of a haptic pattern (see [hapticPatterns]). */
    private class Pulse(
        val predefined: Int,   // VibrationEffect.EFFECT_* (API 29+)
        val amplitude: Int,    // 1..255 for waveforms (API 26-28)
        val ms: Long,          // on-time for waveforms and legacy vibrate(ms)
        val gapAfterMs: Long = 0L
    )

    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Review button haptics: lightweight vibration, see lib/core/services/haptics.dart.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "lingox/haptics")
            .setMethodCallHandler { call, result ->
                val pattern = if (call.method == "play") call.argument<String>("pattern") else null
                val pulses = pattern?.let { hapticPatterns[it] }
                if (pulses == null) {
                    result.notImplemented()
                } else {
                    playHaptic(pulses)
                    result.success(null)
                }
            }
        // Online update: hands a verified APK (in the app cache) to the
        // system package installer. See lib/core/update/update_service.dart.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "lingox/update")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.error("bad_args", "path is required", null)
                        } else {
                            try {
                                result.success(installApk(path))
                            } catch (e: Exception) {
                                result.error("install_failed", e.message, null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private val hapticPatterns: Map<String, List<Pulse>> = mapOf(
        "tick" to listOf(Pulse(VibrationEffect.EFFECT_TICK, 100, 12)),
        "click" to listOf(Pulse(VibrationEffect.EFFECT_CLICK, 180, 25)),
        "thud" to listOf(Pulse(VibrationEffect.EFFECT_HEAVY_CLICK, 255, 45)),
        "buzz" to listOf(
            Pulse(VibrationEffect.EFFECT_HEAVY_CLICK, 255, 45, gapAfterMs = 110L),
            Pulse(VibrationEffect.EFFECT_HEAVY_CLICK, 255, 45)
        ),
        "happy" to listOf(
            Pulse(VibrationEffect.EFFECT_TICK, 100, 12, gapAfterMs = 90L),
            Pulse(VibrationEffect.EFFECT_TICK, 100, 12)
        )
    )

    /** Plays [pulses] on the default vibrator; silently does nothing without one. */
    private fun playHaptic(pulses: List<Pulse>) {
        val vibrator = hapticsVibrator() ?: return
        if (!vibrator.hasVibrator()) return
        when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q ->
                playPredefined(vibrator, pulses, 0)
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O -> {
                // One waveform: [on, off, on, ...] with zero amplitude for gaps.
                val timings = ArrayList<Long>()
                val amplitudes = ArrayList<Int>()
                for (p in pulses) {
                    timings.add(p.ms)
                    amplitudes.add(p.amplitude)
                    if (p.gapAfterMs > 0) {
                        timings.add(p.gapAfterMs)
                        amplitudes.add(0)
                    }
                }
                vibrator.vibrate(
                    VibrationEffect.createWaveform(
                        timings.toLongArray(), amplitudes.toIntArray(), -1
                    )
                )
            }
            else -> playLegacy(vibrator, pulses, 0)
        }
    }

    private fun hapticsVibrator(): Vibrator? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            getSystemService(VibratorManager::class.java)?.defaultVibrator
        } else {
            getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }

    /** API 29+: each predefined effect is one vibrate call; the next starts after its gap. */
    private fun playPredefined(vibrator: Vibrator, pulses: List<Pulse>, index: Int) {
        val pulse = pulses[index]
        val effect = VibrationEffect.createPredefined(pulse.predefined)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            // Respect the system's touch-feedback setting.
            vibrator.vibrate(
                effect,
                VibrationAttributes.createForUsage(VibrationAttributes.USAGE_TOUCH)
            )
        } else {
            vibrator.vibrate(effect)
        }
        if (index + 1 < pulses.size) {
            mainHandler.postDelayed(
                { playPredefined(vibrator, pulses, index + 1) },
                pulse.gapAfterMs
            )
        }
    }

    /** API below 26: plain vibrate(ms); the next pulse starts after on-time plus gap. */
    private fun playLegacy(vibrator: Vibrator, pulses: List<Pulse>, index: Int) {
        val pulse = pulses[index]
        vibrator.vibrate(pulse.ms)
        if (index + 1 < pulses.size) {
            mainHandler.postDelayed(
                { playLegacy(vibrator, pulses, index + 1) },
                pulse.ms + pulse.gapAfterMs
            )
        }
    }

    private fun installApk(path: String): String {
        // Android 8+: installing from this app needs the per-app permission.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
            val settings = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName")
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(settings)
            return "needsPermission"
        }
        val uri = FileProvider.getUriForFile(this, "$packageName.update.fileprovider", File(path))
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            clipData = ClipData.newRawUri("", uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
        return "started"
    }
}
