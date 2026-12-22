import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/widgets.dart';
import 'package:lingox/core/dictionary/ai_info_sync.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/services/anki_connect_client.dart';
import 'package:lingox/core/services/anki_sync_service.dart';
import 'package:lingox/core/services/browser_bridge_service.dart';
import 'package:lingox/core/services/maimemo_client.dart';
import 'package:lingox/core/services/pocketbase_client.dart';
import 'package:lingox/core/services/pocketbase_sync_service.dart';
import 'package:lingox/core/update/update_service.dart';
import 'package:lingox/features/capture/capture_inbox.dart';
import 'package:lingox/features/capture/capture_service.dart';

/// Tab indexes of the shell (order of the nav items).
abstract final class LxTabs {
  static const chat = 0,
      translation = 1,
      query = 2,
      cards = 3,
      review = 4,
      settings = 5;
  static const count = 6;
}

/// Intervals of PocketBase auto-sync. It only runs when pbAutoSync is on and
/// the user is logged in. The intervals are short so that changes made on
/// another device arrive without restarting the app.
abstract final class AutoSyncIntervals {
  /// Quiet time after a local change before it is pushed.
  static const debounce = Duration(seconds: 2);

  /// Background pull while the app is in the foreground. Counted from the end
  /// of the last sync of any kind.
  static const period = Duration(seconds: 60);

  /// Minimum time since the last sync before a resume/focus syncs.
  static const resumeMinGap = Duration(seconds: 15);

  /// How long app exit waits for a pending local change to be pushed.
  static const exitFlushTimeout = Duration(seconds: 2);

  /// If a running sync makes no progress for this long (e.g. mobile OS froze
  /// the process or dropped a socket), resuming the app or tapping sync aborts
  /// it and starts fresh instead of staying stuck on "同步中".
  static const staleSyncTimeout = Duration(seconds: 25);

  /// Foreground stall watchdog: guarantees `_isSyncing` can never stay stuck
  /// forever even if an OS socket stalls without triggering HTTP timeouts.
  static const stallWatchdog = Duration(seconds: 30);
}

class AppController extends ChangeNotifier {
  final LingoRepository repository;
  final AiClient aiClient;
  final MaiMemoClient maimemoClient;
  final AnkiConnectClient ankiClient;
  final PocketBaseClient pbClient;
  final UpdateService update;
  late final AnkiSyncService ankiSync;
  late final PocketBaseSyncService pbSync;
  late final CaptureService capture = CaptureService(this);
  late final BrowserBridgeService browserBridge = BrowserBridgeService(this);

  int _currentTab = 0;
  AppSettings _settings = const AppSettings();
  bool _initialized = false;
  bool _phonePreview = false;

  bool _isSyncing = false;
  PocketBaseSyncProgress? _syncProgress;
  String? _lastSyncError;
  PocketBaseSyncReport? _lastSyncReport;
  int _syncGeneration = 0;
  DateTime? _syncLastProgressAt;
  Timer? _syncWatchdog;
  int _dataVersion = 0;
  int _cardsVersion = 0;

  /// Debounce for local changes (see [AutoSyncIntervals.debounce]).
  Timer? _autoSyncTimer;

  /// Background pull while the app is in the foreground.
  Timer? _periodicSyncTimer;
  bool _foreground = true;

  /// When the last sync of any kind finished.
  DateTime? _lastSyncAt;
  final DateTime Function() _clock;

  bool _syncQueuedWhileRunning = false;
  bool _disposed = false;
  bool _importRunning = false;
  AppLifecycleListener? _lifecycle;

  /// [pbSyncService] and [clock] are seams for tests.
  AppController({
    required this.repository,
    AiClient? aiClient,
    MaiMemoClient? maimemoClient,
    AnkiConnectClient? ankiClient,
    PocketBaseClient? pbClient,
    UpdateService? updateService,
    PocketBaseSyncService? pbSyncService,
    DateTime Function()? clock,
  }) : aiClient = aiClient ?? AiClient(),
       maimemoClient = maimemoClient ?? MaiMemoClient(),
       ankiClient = ankiClient ?? AnkiConnectClient(),
       pbClient = pbClient ?? PocketBaseClient(),
       update = updateService ?? UpdateService(),
       _clock = clock ?? DateTime.now {
    ankiSync = AnkiSyncService(repository: repository, client: this.ankiClient);
    pbSync =
        pbSyncService ??
        PocketBaseSyncService(repository: repository, client: this.pbClient);
  }

  int get currentTab => _currentTab;

  String? _queryDraft;

  /// Text for the AI查询 input, set by 划词翻译's 深入查询. AiQueryPage fills
  /// its input from it and calls [consumeQueryDraft].
  String? get queryDraft => _queryDraft;

  void setQueryDraft(String text) {
    _queryDraft = text;
    notifyListeners();
  }

  void consumeQueryDraft() {
    _queryDraft = null;
  }

  int? _pendingQueryRecordId;

  /// Id of an AI查询 history record to select, set by the popup's 深入查询
  /// (with a saved record). AiQueryPage selects it and calls
  /// [consumeQueryRecordId].
  int? get pendingQueryRecordId => _pendingQueryRecordId;

  void showQueryRecord(int id) {
    _pendingQueryRecordId = id;
    notifyListeners();
  }

  void consumeQueryRecordId() {
    _pendingQueryRecordId = null;
  }

  int _queriesRevision = 0;

  /// Bumped when AiQueryRecords are saved outside the AI查询 page (the
  /// popup). AiQueryPage reloads its history when it changes.
  int get queriesRevision => _queriesRevision;

  void notifyQueriesChanged() {
    _queriesRevision++;
    notifyListeners();
  }

  AppSettings get settings => _settings;
  bool get initialized => _initialized;
  bool get phonePreview => _phonePreview;

  bool get isSyncing => _isSyncing;
  PocketBaseSyncProgress? get syncProgress => _syncProgress;
  String? get lastSyncError => _lastSyncError;
  PocketBaseSyncReport? get lastSyncReport => _lastSyncReport;
  int get dataVersion => _dataVersion;

  /// Bumped when StudyCards are added outside a sync (chat, translation and AI
  /// query pages). Lets the cards page reload without bumping [dataVersion],
  /// which would reload every page.
  int get cardsVersion => _cardsVersion;

  /// Set at startup when the local data could not move to SQLite (see
  /// openLocalStorage). The shell takes it once and shows it.
  String? _storageWarning;
  set storageWarning(String? value) => _storageWarning = value;

  /// Returns the pending storage warning once, then null.
  String? takeStorageWarning() {
    final warning = _storageWarning;
    _storageWarning = null;
    return warning;
  }

  bool get isPbLoggedIn =>
      _settings.pbToken.trim().isNotEmpty &&
      _settings.pbUserId.trim().isNotEmpty;

  Future<void> initialize() async {
    await repository.init();
    _settings = await repository.getSettings();
    repository.onLocalMutation = _scheduleAutoSync;
    _initialized = true;
    notifyListeners();

    if (_settings.pbAutoSync && isPbLoggedIn) {
      // Opening the app syncs right away; the 60 s period only governs
      // foreground polling afterwards, never the first pull after launch.
      unawaited(syncNow(silent: true));
    }

    // Not awaited: hotkey registration talks to the native side and must not
    // hold up startup.
    unawaited(capture.start());
    unawaited(browserBridge.start());

    // Cards saved from the Android 划词翻译 popup wait in the capture inbox.
    _lifecycle ??= AppLifecycleListener(
      onResume: () {
        unawaited(_importCaptureInbox());
        _onForeground(syncIfStale: true);
      },
      // Visible again without focus (or before resume): re-arm the pull only.
      // Resume follows, and its check covers the sync.
      onShow: () => _onForeground(syncIfStale: false),
      onHide: _onBackground,
      onPause: _onBackground,
      onExitRequested: _onExitRequested,
    );
    await _importCaptureInbox();

    // Backfill stored AI info into dictionary examples and card backs
    // (idempotent; copy-on-save keeps new generations in sync, this
    // repairs data saved before that). Not awaited so startup is not
    // held by the scan.
    unawaited(() async {
      try {
        final result = await repairAiInfo(repository);
        if (result.dictionaryWords > 0 || result.cardsUpdated > 0) {
          debugPrint(
            '[aiinfo] repair: dictionary ${result.dictionaryWords} words, '
            'cards ${result.cardsUpdated} updated',
          );
        }
      } catch (e) {
        debugPrint('[aiinfo] repair failed: $e');
      }
    }());
  }

  /// Re-reads every store after the local data file was replaced (import).
  /// Bumps all the data versions so each page reloads its lists.
  Future<void> reloadFromStorage() async {
    final repo = repository;
    if (repo is LocalFallbackRepository) {
      await repo.reloadFromStorage();
    } else {
      await repo.init();
    }
    _settings = await repository.getSettings();
    _dataVersion++;
    _cardsVersion++;
    _queriesRevision++;
    notifyListeners();
  }

  /// Imports cards saved from the Android 划词翻译 popup. Never throws: a
  /// failed import must not break startup or resume.
  Future<void> _importCaptureInbox() async {
    if (_disposed || _importRunning) return;
    _importRunning = true;
    try {
      final count = await importCaptureInbox(repository);
      final aiCount = await importCaptureAiInbox(repository);
      if ((count > 0 || aiCount > 0) && !_disposed) notifyCardsChanged();
    } catch (e) {
      debugPrint('Capture inbox import failed: $e');
    } finally {
      _importRunning = false;
    }
  }

  bool get _autoSyncEnabled =>
      !_disposed && _settings.pbAutoSync && isPbLoggedIn;

  void _runAutoSync() {
    if (_autoSyncEnabled) unawaited(syncNow(silent: true));
  }

  void _scheduleAutoSync() {
    if (!_autoSyncEnabled) return;
    _autoSyncTimer?.cancel();
    _autoSyncTimer = Timer(AutoSyncIntervals.debounce, () {
      _autoSyncTimer = null;
      _runAutoSync();
    });
  }

  /// (Re)arms the background pull. It only runs while auto-sync is enabled and
  /// the app is in the foreground. With [restart] false an armed timer is kept,
  /// so a settings change does not push the next pull back.
  void _armPeriodicSync({bool restart = true}) {
    if (!_autoSyncEnabled || !_foreground) {
      _periodicSyncTimer?.cancel();
      _periodicSyncTimer = null;
      return;
    }
    if (!restart && (_periodicSyncTimer?.isActive ?? false)) return;
    // Counted from the last sync of any kind, so a pause does not extend it.
    var delay = AutoSyncIntervals.period;
    final last = _lastSyncAt;
    if (last != null) {
      delay = AutoSyncIntervals.period - _clock().difference(last);
      if (delay.isNegative) delay = Duration.zero;
    }
    _periodicSyncTimer?.cancel();
    _periodicSyncTimer = Timer(delay, () {
      _periodicSyncTimer = null;
      _runAutoSync();
    });
  }

  bool get _isSyncStale {
    if (!_isSyncing) return false;
    final last = _syncLastProgressAt;
    return last != null &&
        _clock().difference(last) >= AutoSyncIntervals.staleSyncTimeout;
  }

  void _resetSyncWatchdog(int generation) {
    _syncWatchdog?.cancel();
    _syncWatchdog = Timer(AutoSyncIntervals.stallWatchdog, () {
      if (_disposed || !_isSyncing || _syncGeneration != generation) return;
      _abortStuckSync(
        errorMessage: '同步超时，请检查网络后重试',
        recordLastSync: true,
      );
      _armPeriodicSync();
      notifyListeners();
    });
  }

  void _abortStuckSync({String? errorMessage, bool recordLastSync = false}) {
    _syncGeneration++;
    _syncWatchdog?.cancel();
    _syncWatchdog = null;
    _isSyncing = false;
    _syncProgress = null;
    _syncLastProgressAt = null;
    _syncQueuedWhileRunning = false;
    if (recordLastSync) {
      _lastSyncAt = _clock();
    }
    if (errorMessage != null) {
      _lastSyncError = errorMessage;
    }
    pbClient.resetConnection();
  }

  void _onForeground({required bool syncIfStale}) {
    if (_disposed) return;
    final returningFromBackground = !_foreground;
    _foreground = true;
    // A sync already running (e.g. the one initialize() fired on launch)
    // covers this resume: syncNow queues one follow-up when it finishes,
    // and re-arming here would leave the 60 s timer as the next pull.
    // However, if that sync has made no progress for too long (common after
    // mobile background/sleep), abort it and drop dead sockets so the UI does
    // not remain stuck on "同步中".
    if (_isSyncing) {
      if (syncIfStale && _isSyncStale) {
        _abortStuckSync();
      } else {
        if (syncIfStale) {
          _syncQueuedWhileRunning = true;
        }
        return;
      }
    } else if (returningFromBackground) {
      pbClient.resetConnection();
    }
    final last = _lastSyncAt;
    final stale =
        last == null ||
        _clock().difference(last) >= AutoSyncIntervals.resumeMinGap;
    if (syncIfStale && _autoSyncEnabled && stale) {
      // The sync re-arms the pull when it finishes.
      _runAutoSync();
    } else {
      _armPeriodicSync(restart: false);
    }
  }

  void _onBackground() {
    if (_disposed) return;
    _foreground = false;
    _periodicSyncTimer?.cancel();
    _periodicSyncTimer = null;
    unawaited(repository.flushSaves());
    unawaited(_flushPendingAutoSync());
  }

  /// Runs a pending debounced local change now instead of waiting for the
  /// debounce. Returns null when nothing was pending.
  Future<PocketBaseSyncReport>? _flushPendingAutoSync() {
    final pending = _autoSyncTimer;
    if (pending == null) return null;
    pending.cancel();
    _autoSyncTimer = null;
    if (!_autoSyncEnabled) return null;
    return syncNow(silent: true);
  }

  /// Desktop close: pushes a pending change, but never blocks exit for longer
  /// than [AutoSyncIntervals.exitFlushTimeout].
  Future<AppExitResponse> _onExitRequested() async {
    // Queued (async-store) saves must land before the process goes away.
    await repository.flushSaves().timeout(
      AutoSyncIntervals.exitFlushTimeout,
      onTimeout: () {},
    );
    final sync = _flushPendingAutoSync();
    if (sync != null) {
      await sync.timeout(
        AutoSyncIntervals.exitFlushTimeout,
        onTimeout: () => const PocketBaseSyncReport(ok: false, message: '同步超时'),
      );
    }
    return AppExitResponse.exit;
  }

  /// Notifies listeners that StudyCards changed locally, so the cards page
  /// reloads. Call it after every `addStudyCard`.
  void notifyCardsChanged() {
    _cardsVersion++;
    notifyListeners();
  }

  void setTab(int index) {
    if (_currentTab == index) return;
    _tabHistory
      ..remove(index)
      ..remove(_currentTab)
      ..add(_currentTab);
    if (_tabHistory.length > LxTabs.count) _tabHistory.removeAt(0);
    _currentTab = index;
    notifyListeners();
  }

  /// Tabs visited before the current one, most recent last (each tab once).
  final List<int> _tabHistory = [];

  /// In-page back steps (a settings section, a detail view). The newest
  /// handler is asked first; it returns true when it consumed the back.
  final List<bool Function()> _backHandlers = [];

  void addBackHandler(bool Function() handler) => _backHandlers.add(handler);

  void removeBackHandler(bool Function() handler) =>
      _backHandlers.remove(handler);

  /// System back (Android gesture/button) on the shell: first an in-page step,
  /// then the previously visited tab. Returns false when there is nothing to
  /// go back to, so the caller may leave the app.
  bool handleBack() {
    for (final handler in _backHandlers.reversed.toList()) {
      if (handler()) return true;
    }
    if (_tabHistory.isEmpty) return false;
    _currentTab = _tabHistory.removeLast();
    notifyListeners();
    return true;
  }

  void setPhonePreview(bool enabled) {
    if (_phonePreview == enabled) return;
    _phonePreview = enabled;
    notifyListeners();
  }

  Future<void> updateSettings(AppSettings next) async {
    _settings = await repository.updateSettings(next);
    _armPeriodicSync(restart: false);
    notifyListeners();
  }

  /// Startup update check (main.dart runs it 5 s after launch). Skipped when
  /// the platform has no in-app update, autoCheckUpdates is off, or the last
  /// check was less than 12 h ago. Errors are silent; a newer version is left
  /// in [UpdateService.pendingPrompt] for the shell to show.
  Future<void> checkForUpdatesOnStartup({DateTime? now}) async {
    if (!update.supported || !_settings.autoCheckUpdates) return;
    final at = now ?? DateTime.now();
    if (!shouldAutoCheckUpdate(_settings.lastUpdateCheck, at)) return;
    await updateSettings(
      _settings.copyWith(lastUpdateCheck: at.toIso8601String()),
    );
    await update.check();
  }

  Future<PocketBaseSyncReport> syncNow({
    bool fullResync = false,
    bool silent = false,
  }) async {
    if (!isPbLoggedIn) {
      const report = PocketBaseSyncReport(
        ok: false,
        message: '请先登录 PocketBase 同步账号',
      );
      if (!silent) {
        _lastSyncReport = report;
        _lastSyncError = report.message;
        notifyListeners();
      }
      return report;
    }

    if (_isSyncing) {
      if (!silent && _isSyncStale) {
        _abortStuckSync();
      } else {
        _syncQueuedWhileRunning = true;
        return const PocketBaseSyncReport(ok: true, message: '同步正在进行中');
      }
    }

    _autoSyncTimer?.cancel();
    final gen = ++_syncGeneration;
    _isSyncing = true;
    _syncProgress = const PocketBaseSyncProgress(stage: '连接中');
    _syncLastProgressAt = _clock();
    _resetSyncWatchdog(gen);
    if (!silent) {
      _lastSyncError = null;
    }
    notifyListeners();

    late final PocketBaseSyncReport report;
    try {
      report = await pbSync.sync(
        _settings,
        fullResync: fullResync,
        isCancelled: () => _disposed || _syncGeneration != gen,
        onProgress: (progress) {
          if (_disposed || _syncGeneration != gen) return;
          _syncProgress = progress;
          _syncLastProgressAt = _clock();
          _resetSyncWatchdog(gen);
          notifyListeners();
        },
      );
      if (_disposed || _syncGeneration != gen) return report;

      if (report.authExpired) {
        _settings = await repository.updateSettings(
          _settings.copyWith(pbToken: '', pbUserId: ''),
        );
      } else if (report.ok) {
        // Always re-read: the sync may have persisted changes of its own
        // (e.g. a refreshed PocketBase token), and stamping pbLastSyncAt on
        // the stale snapshot would overwrite them.
        _settings = await repository.getSettings();
        if (report.hasLocalChanges) {
          _dataVersion++;
        }
        _settings = await repository.updateSettings(
          _settings.copyWith(pbLastSyncAt: report.syncedAt),
        );
      }

      _lastSyncReport = report;
      _lastSyncError = report.ok ? null : report.message;
    } finally {
      if (_syncGeneration == gen) {
        _syncWatchdog?.cancel();
        _syncWatchdog = null;
        _isSyncing = false;
        _syncProgress = null;
        _syncLastProgressAt = null;
        _lastSyncAt = _clock();
        if (!_disposed) {
          _armPeriodicSync();
          notifyListeners();
        }
      }
    }

    if (_syncGeneration == gen &&
        _syncQueuedWhileRunning &&
        !_disposed &&
        isPbLoggedIn) {
      _syncQueuedWhileRunning = false;
      unawaited(syncNow(silent: true));
    }
    return report;
  }

  Future<void> pbLogin({
    required String baseUrl,
    required String email,
    required String password,
  }) async {
    final normalized = pbClient.normalizeBaseUrl(baseUrl);
    final auth = await pbClient.authWithPassword(
      normalized,
      email: email,
      password: password,
    );
    _settings = await repository.updateSettings(
      _settings.copyWith(
        pbUrl: normalized,
        pbEmail: auth.email,
        pbToken: auth.token,
        pbUserId: auth.userId,
      ),
    );
    _lastSyncError = null;
    notifyListeners();
    unawaited(syncNow(silent: true));
  }

  Future<void> pbRegister({
    required String baseUrl,
    required String email,
    required String password,
  }) async {
    final normalized = pbClient.normalizeBaseUrl(baseUrl);
    final auth = await pbClient.registerAndAuth(
      normalized,
      email: email,
      password: password,
    );
    _settings = await repository.updateSettings(
      _settings.copyWith(
        pbUrl: normalized,
        pbEmail: auth.email,
        pbToken: auth.token,
        pbUserId: auth.userId,
      ),
    );
    _lastSyncError = null;
    notifyListeners();
    unawaited(syncNow(silent: true));
  }

  Future<void> pbLogout() async {
    _autoSyncTimer?.cancel();
    _periodicSyncTimer?.cancel();
    _periodicSyncTimer = null;
    _syncWatchdog?.cancel();
    _syncWatchdog = null;
    _syncGeneration++;
    _isSyncing = false;
    _syncProgress = null;
    _syncLastProgressAt = null;
    _syncQueuedWhileRunning = false;
    pbClient.resetConnection();
    await repository.resetSyncState();
    _settings = await repository.updateSettings(
      _settings.copyWith(pbToken: '', pbUserId: '', pbLastSyncAt: ''),
    );
    _lastSyncReport = null;
    _lastSyncError = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _autoSyncTimer?.cancel();
    _periodicSyncTimer?.cancel();
    _syncWatchdog?.cancel();
    pbClient.close();
    repository.onLocalMutation = null;
    _lifecycle?.dispose();
    capture.dispose();
    unawaited(browserBridge.stop());
    update.dispose();
    super.dispose();
  }
}
