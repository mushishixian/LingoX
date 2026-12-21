package com.lingox.lingox

import android.app.Application
import android.os.Build
import android.os.Process
import org.json.JSONObject
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID

/// Writes Android Java crashes to `<filesDir>/crashes/`; the Dart reporter in
/// the main app uploads them on the next launch. Native crashes are handled
/// by crash_handler.cpp into the same folder.
internal object CrashLogging {
    private const val MAX_ERROR_CHARS = 2 * 1024
    private const val MAX_STACK_CHARS = 32 * 1024

    @Volatile
    private var installed = false

    fun install(app: Application) {
        if (installed) return
        installed = true
        val dir = File(app.filesDir, "crashes")
        try {
            dir.mkdirs()
        } catch (_: Throwable) {
        }
        installJavaHandler(app, dir)
        try {
            NativeCrash.install(dir.absolutePath)
        } catch (_: Throwable) {
            // Native library unavailable: Java and Dart capture still work.
        }
    }

    private fun installJavaHandler(app: Application, dir: File) {
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, error ->
            try {
                writeJavaCrash(app, dir, thread, error)
            } catch (_: Throwable) {
            }
            if (previous != null) {
                previous.uncaughtException(thread, error)
            } else {
                Process.killProcess(Process.myPid())
                kotlin.system.exitProcess(10)
            }
        }
    }

    private fun writeJavaCrash(
        app: Application,
        dir: File,
        thread: Thread,
        error: Throwable,
    ) {
        val now = Date()
        val id = "android_java_${now.time}_${UUID.randomUUID().toString().take(8)}"
        val report = JSONObject()
            .put("reportId", id)
            .put("source", "android_java")
            .put("fatal", true)
            .put("timestamp", isoUtc(now))
            .put("platform", "android")
            .put("osVersion", "Android ${Build.VERSION.RELEASE} (SDK ${Build.VERSION.SDK_INT})")
            .put(
                "error",
                truncate("${error.javaClass.name}: ${error.message ?: ""}", MAX_ERROR_CHARS),
            )
            .put("stack", truncate(error.stackTraceToString(), MAX_STACK_CHARS))
            .put(
                "context",
                "thread=${thread.name} pid=${Process.myPid()} tid=${Process.myTid()}",
            )
        try {
            val info = app.packageManager.getPackageInfo(app.packageName, 0)
            info.versionName?.let { report.put("appVersion", it) }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                report.put("buildNumber", info.longVersionCode.toString())
            } else {
                @Suppress("DEPRECATION")
                report.put("buildNumber", info.versionCode.toString())
            }
        } catch (_: Throwable) {
        }

        copyBreadcrumbs(dir, id)
        val tmp = File(dir, "$id.json.tmp")
        tmp.writeText(report.toString(), Charsets.UTF_8)
        val target = File(dir, "$id.json")
        if (!tmp.renameTo(target)) {
            tmp.copyTo(target, overwrite = true)
            tmp.delete()
        }
    }

    private fun copyBreadcrumbs(dir: File, reportId: String) {
        try {
            val source = File(dir, "breadcrumbs.json")
            if (source.exists()) {
                source.copyTo(File(dir, "$reportId.breadcrumbs.json"), overwrite = true)
            }
        } catch (_: Throwable) {
        }
    }

    private fun isoUtc(date: Date): String =
        SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply {
            timeZone = TimeZone.getTimeZone("UTC")
        }.format(date)

    private fun truncate(value: String, max: Int): String {
        if (value.length <= max) return value
        var end = max
        if (end > 0 && Character.isHighSurrogate(value[end - 1])) end -= 1
        return value.substring(0, end) + "…[truncated]"
    }
}
