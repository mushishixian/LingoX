package com.lingox.lingox

import android.app.Activity
import android.content.Intent
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Opened from the system text selection menu ("LingoX 翻译", ACTION_PROCESS_TEXT).
 * It runs its own Flutter engine (entry point `captureMain`), separate from
 * MainActivity's, and does not use a cached engine.
 */
class CaptureActivity : FlutterActivity() {
    override fun getDartEntrypointFunctionName(): String = "captureMain"

    override fun getBackgroundMode(): FlutterActivityLaunchConfigs.BackgroundMode =
        FlutterActivityLaunchConfigs.BackgroundMode.transparent

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "lingox/capture_android")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getText" -> result.success(
                        intent?.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)?.toString() ?: ""
                    )
                    "finish" -> {
                        finishWithoutAnimation()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun finishWithoutAnimation() {
        finish()
        if (Build.VERSION.SDK_INT >= 34) {
            overrideActivityTransition(Activity.OVERRIDE_TRANSITION_CLOSE, 0, 0)
        } else {
            @Suppress("DEPRECATION")
            overridePendingTransition(0, 0)
        }
    }
}
