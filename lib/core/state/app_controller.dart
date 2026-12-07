import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/ai_client.dart';
import 'package:lingox/core/services/anki_connect_client.dart';
import 'package:lingox/core/services/anki_sync_service.dart';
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

  int _currentTab = 0;
  AppSettings _settings = const AppSettings();
  bool _initialized = false;
  bool _phonePreview = false;

  bool _isSyncing = false;
  String? _lastSyncError;
  PocketBaseSyncReport? _lastSyncReport;
  int _dataVersion = 0;
  int _cardsVersion = 0;
  Timer? _autoSyncTimer;
  bool _syncQueuedWhileRunning = false;
  bool _disposed = false;
  bool _importRunning = false;
  AppLifecycleListener? _lifecycle;

  AppController({
    required this.repository,
    AiClient? aiClient,
    MaiMemoClient? maimemoClient,
    AnkiConnectClient? ankiClient,
    PocketBaseClient? pbClient,
    UpdateService? updateService,
  }) : aiClient = aiClient ?? AiClient(),
       maimemoClient = maimemoClient ?? MaiMemoClient(),
       ankiClient = ankiClient ?? AnkiConnectClient(),
       pbClient = pbClient ?? PocketBaseClient(),
       update = updateService ?? UpdateService() {
    ankiSync = AnkiSyncService(repository: repository, client: this.ankiClient);
    pbSync = PocketBaseSyncService(
      repository: repository,
      client: this.pbClient,
    );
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
  String? get lastSyncError => _lastSyncError;
  PocketBaseSyncReport? get lastSyncReport => _lastSyncReport;
  int get dataVersion => _dataVersion;

  /// Bumped when StudyCards are added outside a sync (chat, translation and AI
  /// query pages). Lets the cards page reload without bumping [dataVersion],
  /// which would reload every page.
  int get cardsVersion => _cardsVersion;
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
      unawaited(syncNow(silent: true));
    }

    // Not awaited: hotkey registration talks to the native side and must not
    // hold up startup.
    unawaited(capture.start());

    // Cards saved from the Android 划词翻译 popup wait in the capture inbox.
    _lifecycle ??= AppLifecycleListener(
      onResume: () => unawaited(_importCaptureInbox()),
    );
    await _importCaptureInbox();
  }

  /// Imports cards saved from the Android 划词翻译 popup. Never throws: a
  /// failed import must not break startup or resume.
  Future<void> _importCaptureInbox() async {
    if (_disposed || _importRunning) return;
    _importRunning = true;
    try {
      final count = await importCaptureInbox(repository);
      if (count > 0 && !_disposed) notifyCardsChanged();
    } catch (e) {
      debugPrint('Capture inbox import failed: $e');
    } finally {
      _importRunning = false;
    }
  }

  void _scheduleAutoSync() {
    if (_disposed || !_settings.pbAutoSync || !isPbLoggedIn) return;
    _autoSyncTimer?.cancel();
    _autoSyncTimer = Timer(const Duration(seconds: 5), () {
      if (!_disposed) {
        unawaited(syncNow(silent: true));
      }
    });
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
      _syncQueuedWhileRunning = true;
      return const PocketBaseSyncReport(ok: true, message: '同步正在进行中');
    }

    _autoSyncTimer?.cancel();
    _isSyncing = true;
    if (!silent) {
      _lastSyncError = null;
    }
    notifyListeners();

    late final PocketBaseSyncReport report;
    try {
      report = await pbSync.sync(_settings, fullResync: fullResync);
      if (_disposed) return report;

      if (report.authExpired) {
        _settings = await repository.updateSettings(
          _settings.copyWith(pbToken: '', pbUserId: ''),
        );
      } else if (report.ok) {
        if (report.hasLocalChanges) {
          _settings = await repository.getSettings();
          _dataVersion++;
        }
        _settings = await repository.updateSettings(
          _settings.copyWith(pbLastSyncAt: report.syncedAt),
        );
      }

      _lastSyncReport = report;
      _lastSyncError = report.ok ? null : report.message;
    } finally {
      _isSyncing = false;
      if (!_disposed) {
        notifyListeners();
      }
    }

    if (_syncQueuedWhileRunning && !_disposed && isPbLoggedIn) {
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
    _syncQueuedWhileRunning = false;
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
    repository.onLocalMutation = null;
    _lifecycle?.dispose();
    capture.dispose();
    update.dispose();
    super.dispose();
  }
}
