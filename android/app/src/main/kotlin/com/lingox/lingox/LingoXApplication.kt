package com.lingox.lingox

import android.app.Application

/// Installs process-wide crash capture as early as possible, before any
/// activity or Flutter engine runs (the main app and CaptureActivity share a
/// process).
class LingoXApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        CrashLogging.install(this)
    }
}
