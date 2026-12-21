package com.lingox.lingox

/// Loads the small NDK signal handler that writes native crashes to
/// `<filesDir>/crashes/`. Kept separate so a missing library never prevents
/// the Java/Dart crash handlers from working.
internal object NativeCrash {
    init {
        System.loadLibrary("lingox_crash")
    }

    external fun install(dir: String)
}
