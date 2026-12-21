/// One queued crash report read from a [CrashStore].
class PendingCrash {
  const PendingCrash({required this.id, required this.data, this.breadcrumbs});

  /// Store-specific handle passed back to delete.
  final String id;

  /// Decoded report, or null when the queued file is corrupt/unreadable.
  final Map<String, dynamic>? data;

  /// Session breadcrumbs copied next to a native crash report, if any.
  final List<Map<String, dynamic>>? breadcrumbs;
}

/// Persistent crash-report inbox. Implementations exist for the filesystem
/// (IO platforms, shared with the Android/Windows native handlers) and for
/// browser localStorage (web preview).
abstract class CrashStore {
  String installId();

  List<String> pendingIds();

  PendingCrash? readPending(String id);

  /// Writes a Dart crash report synchronously so it survives a terminating
  /// isolate. Should never throw for unexpected IO errors.
  void writeReportSync(Map<String, dynamic> report);

  void deletePending(String id);

  /// Removes every queued report and breadcrumb snapshot (keeps install id).
  void clear();

  /// Persists the current session breadcrumbs for a native crash handler.
  void writeBreadcrumbsSync(List<Map<String, dynamic>> breadcrumbs);
}
