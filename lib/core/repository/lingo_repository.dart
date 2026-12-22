import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'package:lingox/core/models/ai_word_info.dart';
import 'package:lingox/core/models/card_kind.dart';
import 'package:lingox/core/models/maimemo_session_record.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/practice/practice_progress.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/models/sync_models.dart';
import 'package:lingox/core/storage/local_store.dart';

/// Abstract storage repository backed by Rust + SQLite in production.
/// Two card fronts are the same card when their keys match: case, surrounding
/// spaces and repeated whitespace are ignored.
final _frontWhitespace = RegExp(r'\s+');

String studyCardFrontKey(String front) =>
    front.trim().replaceAll(_frontWhitespace, ' ').toLowerCase();

/// Per-instance cache of [studyCardFrontKey]: cards are immutable (every
/// edit replaces the instance), so a card's key never changes. Answering
/// looks cards up by front on the tap path; without this each lookup
/// re-ran trim/regex/lowercase over the whole library.
final Expando<String> _frontKeyCache = Expando<String>();

String _cardFrontKey(StudyCard card) =>
    _frontKeyCache[card] ??= studyCardFrontKey(card.front);

/// Thrown by [LingoRepository.addStudyCard] when a card with the same front
/// already exists.
class DuplicateStudyCardException implements Exception {
  DuplicateStudyCardException(this.existing);

  final StudyCard existing;

  @override
  String toString() =>
      'A card with the front "${existing.front}" already exists';
}

abstract class LingoRepository {
  Future<void> init();

  /// Waits until every queued save has reached the store. Synchronous
  /// stores are already durable; async stores (Rust) resolve when their
  /// write queue drains. Called when the app backgrounds/exits.
  Future<void> flushSaves();

  /// Bumped whenever stored AI word info changes, so listeners can skip
  /// re-aggregating every record after unrelated card changes (e.g. a
  /// review rating, which does not touch AI info).
  int get aiInfoVersion;

  // Chat
  Future<ChatSession> createChatSession(
    String title,
    String scenario, {
    String groupName = '默认分组',
    String systemPrompt = '',
  });
  Future<ChatSession> updateChatSession(ChatSession session);
  Future<List<ChatSession>> listChatSessions();
  Future<void> deleteChatSession(int sessionId);
  Future<List<ChatMessage>> getChatMessages(int sessionId);
  Future<ChatMessage> addChatMessage({
    required int sessionId,
    required String role,
    required String content,
    String? feedback,
    List<WritingIssue> issues = const [],
  });

  // Translation
  Future<TranslationRecord> saveTranslationRecord({
    required String direction,
    required String sourceText,
    required String userTranslation,
    required String referenceTranslation,
    String correctedText = '',
    required String feedback,
    List<WritingIssue> issues = const [],
  });
  Future<List<TranslationRecord>> listTranslationRecords();
  Future<bool> toggleFavoriteTranslation(int id);
  Future<void> deleteTranslationRecord(int id);

  /// AI-generated translation questions, newest first. Local to this device.
  Future<List<TranslationPrompt>> listGeneratedPrompts();

  /// Adds prompts to the front of the bank (skipping ones whose normalized
  /// source already exists), keeps at most 300 (drops oldest), persists.
  Future<void> addGeneratedPrompts(List<TranslationPrompt> prompts);
  Future<void> deleteGeneratedPrompt(String id);

  // AI query history (local only, not synced)
  /// Newest first.
  Future<List<AiQueryRecord>> listAiQueries();

  /// Replaces the record with the same id, or inserts it at the front.
  Future<AiQueryRecord> saveAiQuery(AiQueryRecord record);
  Future<void> deleteAiQuery(int id);
  Future<void> clearAiQueries();

  // 墨墨难词 (STICKING) — cloud-synced via PocketBase (maimemo_sticking).
  Future<List<MaiMemoStudyRecord>> listMaiMemoStickingWords();

  /// Replaces the whole stored list (words no longer sticking disappear).
  Future<void> replaceMaiMemoStickingWords(
    List<MaiMemoStudyRecord> words, {
    required DateTime fetchedAt,
  });

  /// 墨墨难词停车场 (sticking triage): vocIds parked out of practice,
  /// cloud-synced via PocketBase (maimemo_parked) like the sticking list.
  Future<Set<String>> listMaiMemoParkedVocIds();
  Future<void> setMaiMemoParked(String vocId, bool parked);

  // AI word info — the three AI data kinds are stored and synced separately
  // (word_ai_enrich / word_ai_mnemonic / word_ai_supplement), keyed by the
  // normalized word. getAiWordInfo/listAiWordInfos return the read aggregate.
  Future<AiWordInfo?> getAiWordInfo(String word);
  Future<List<AiWordInfo>> listAiWordInfos();

  /// Compatibility full-record save: replaces all three AI kinds at once.
  /// Prefer the per-kind save methods below.
  Future<void> saveAiWordInfo(AiWordInfo info);

  /// Saves AI完善 for [word], replacing the previous AI完善 data.
  Future<void> saveAiEnrich(
    String word,
    Map<String, dynamic> enrich, {
    String? updatedAt,
  });

  /// Saves AI助记 for [word], replacing the previous AI助记 data.
  Future<void> saveAiMnemonic(
    String word,
    List<String> mnemonics, {
    bool manual = false,
    String? updatedAt,
  });

  /// Saves AI补充 for [word], replacing the previous AI补充 data.
  Future<void> saveAiSupplement(
    String word,
    String supplement, {
    String? updatedAt,
  });

  /// Saves AI补充 entries for [word], replacing the previous AI补充 data.
  /// An empty list clears the record (tombstoned for sync).
  Future<void> saveAiSupplements(
    String word,
    List<String> supplements, {
    String? updatedAt,
  });

  /// The last-saved timestamp of one AI kind for [word] ('' when absent).
  Future<String> aiKindUpdatedAt(String word, AiInfoKind kind);

  /// Stamps an automatic generation attempt (success or failure) so the
  /// auto-generation cooldown survives restarts and syncs across devices.
  Future<void> recordAiAttempt(
    String word, {
    bool enrich = false,
    bool mnemonic = false,
    DateTime? at,
  });

  /// Deletes a word's AI info locally and syncs the deletion (tombstones).
  Future<void> deleteAiWordInfo(String word);

  // MaiMemo practice session snapshots — device-local only (never synced):
  // an unfinished review round resumes after an app restart.
  Future<MaiMemoSessionSnapshot?> getMaiMemoSession(String source);
  Future<void> saveMaiMemoSession(MaiMemoSessionSnapshot snapshot);
  Future<void> deleteMaiMemoSession(String source);

  // Vocabulary (MaiMemo-style SRS)
  Future<List<VocabWord>> getTodayVocabQueue({int limit = 20});
  Future<ReviewResult> submitVocabReview(int wordId, ReviewRating rating);
  Future<VocabWord> addVocabWord({
    required String word,
    required String phonetic,
    required String partOfSpeech,
    required String meaningZh,
    required String exampleEn,
    required String exampleZh,
  });
  Future<List<VocabWord>> listVocabWords({String? query});
  Future<VocabStats> getVocabStats();

  // Settings
  Future<AppSettings> getSettings();
  Future<AppSettings> updateSettings(AppSettings settings);

  // Anki Study Cards
  Future<List<StudyCard>> listStudyCards();
  Future<StudyCard> addStudyCard({
    required String source,
    required String sourceLabel,
    required WritingIssueCategory category,
    required String front,
    required String back,
    String? typingAnswer,
    String originalText = '',
    String suggestionText = '',
    List<String> tags = const [],
    int? ankiNoteId,
    String? kind,
    String originApp = '',
    String originTitle = '',
    String originContext = '',
    String originUrl = '',
  });
  Future<StudyCard> updateStudyCard(StudyCard card);
  Future<void> deleteStudyCard(int id, {bool deleteInAnki = true});

  /// The card whose front matches [front] (see [studyCardFrontKey]), or null.
  /// [addStudyCard] refuses a second card with the same front.
  Future<StudyCard?> findStudyCardByFront(String front);

  // Card review (FSRS). These only touch the review state: the card's content
  // timestamp and its Anki sync status stay as they are, so reviewing never
  // re-uploads a note to Anki.
  /// Stores the card's new FSRS state and appends [log] to its review logs.
  Future<StudyCard?> saveCardReview(
    int cardId, {
    required CardSchedule schedule,
    required CardReviewLog log,
  });

  /// Undoes an answer: restores [previous] (null = new card) and drops [logId].
  Future<StudyCard?> undoCardReview(
    int cardId, {
    required CardSchedule? previous,
    required String logId,
  });

  /// Forgets the FSRS state so the card is new again (its logs are kept).
  Future<StudyCard?> resetCardSchedule(int cardId);

  /// Replaces the schedules of many cards at once (reschedule on settings
  /// change). Returns how many cards were found and changed.
  Future<int> applyCardSchedules(Map<int, CardSchedule> schedules);

  // Anki sync bookkeeping
  /// Anki note ids of deleted cards that still have to be removed from Anki.
  Future<List<int>> listPendingAnkiDeletions();
  Future<void> clearPendingAnkiDeletions(Iterable<int> noteIds);

  /// Sets the Anki note id and sync status without touching updatedAt.
  Future<StudyCard?> setStudyCardAnkiState(
    int id, {
    int? noteId,
    bool clearNoteId = false,
    required String status,
  });

  /// Marks every 'synced' card as 'dirty'. Returns how many cards changed.
  Future<int> markAllSyncedCardsDirty();

  // Confusable word groups: only the progress is stored (the content is bundled
  // with the app), keyed by group id.
  Future<List<ConfusableProgress>> listConfusableProgress();
  Future<ConfusableProgress> saveConfusableProgress(
    ConfusableProgress progress,
  );

  // Phrases (短语): the same progress model, its own sync entity type.
  Future<List<PracticeProgress>> listPhraseProgress();
  Future<PracticeProgress> savePhraseProgress(PracticeProgress progress);

  // Irregular verbs (不规则动词): the same progress model, its own sync type.
  Future<List<PracticeProgress>> listIrregularProgress();
  Future<PracticeProgress> saveIrregularProgress(PracticeProgress progress);

  // Grammar (语法): the same progress model, its own sync type.
  Future<List<PracticeProgress>> listGrammarProgress();
  Future<PracticeProgress> saveGrammarProgress(PracticeProgress progress);

  // Cloud sync (PocketBase)
  set onLocalMutation(void Function()? callback);
  Future<SyncLocalState> exportSyncState();
  Future<SyncApplyResult> applyRemoteSyncItems(
    List<SyncItemRecord> items, {
    String? newCursor,
    required bool syncSettings,
  });
  Future<void> markSyncResult({
    String? cursor,
    Map<String, String>? pushedVersions,
  });
  Future<void> resetSyncState();
}

/// In-memory fallback repository so the UI runs out-of-the-box before
/// `flutter_rust_bridge_codegen generate` is executed.
class LocalFallbackRepository implements LingoRepository {
  static const _kGeneratedPromptsLimit = 300;
  static const _kAiQueryLimit = 300;

  /// Persists every change to [store] (SQLite in the app). Without a store the
  /// state lives in memory only, as in tests.
  LocalFallbackRepository({LocalStore? store}) : _store = store;

  /// Keeps all state in memory only. Never reads or writes any file.
  LocalFallbackRepository.inMemory() : _store = null;

  final LocalStore? _store;

  int _nextId = 100;
  final List<ChatSession> _sessions = [];
  final List<ChatMessage> _messages = [];
  final List<TranslationRecord> _translations = [];
  final List<TranslationPrompt> _generatedPrompts = [];
  final List<AiQueryRecord> _aiQueries = [];
  final List<VocabWord> _words = [];
  final List<StudyCard> _cards = [];
  final List<ConfusableProgress> _confusableProgress = [];
  final List<PracticeProgress> _phraseProgress = [];
  final List<PracticeProgress> _irregularProgress = [];
  final List<PracticeProgress> _grammarProgress = [];
  final List<MaiMemoStudyRecord> _maimemoSticking = [];
  final Set<String> _maimemoParked = {};
  final Map<String, AiWordInfo> _aiEnrich = {};
  final Map<String, AiWordInfo> _aiMnemonic = {};
  final Map<String, AiWordInfo> _aiSupplement = {};

  int _aiInfoVersion = 0;

  @override
  int get aiInfoVersion => _aiInfoVersion;
  final List<MaiMemoSessionSnapshot> _maimemoSessions = [];
  final Set<int> _reviewedTodayIds = {};
  final List<int> _ankiDeletions = [];
  AppSettings _settings = const AppSettings();

  void Function()? _onLocalMutation;
  final Random _syncRng = Random();
  String _deviceId = '';
  String _lastRemoteCursor = '';
  final Map<String, String> _entityKeys = {};
  final Map<String, String> _entityUpdatedAt = {};
  final Map<String, String> _tombstones = {};
  final Map<String, String> _syncedVersions = {};

  @override
  set onLocalMutation(void Function()? callback) {
    _onLocalMutation = callback;
  }

  void _notifyMutation() {
    _onLocalMutation?.call();
  }

  String _nowIso() => DateTime.now().toUtc().toIso8601String();

  String _ensureDeviceId() {
    if (_deviceId.isEmpty) {
      final rand = _syncRng.nextInt(0xFFFFFF).toRadixString(16).padLeft(6, '0');
      _deviceId = 'dev_${DateTime.now().toUtc().millisecondsSinceEpoch}_$rand';
    }
    return _deviceId;
  }

  String _newSyncKey(String prefix) {
    final micros = DateTime.now().toUtc().microsecondsSinceEpoch;
    final rand = _syncRng.nextInt(0xFFFF).toRadixString(16).padLeft(4, '0');
    return '${prefix}_${micros}_$rand';
  }

  String _composite(String entityType, String syncKey) =>
      '$entityType|$syncKey';

  String _vocabSyncKey(String word) => 'word:${word.trim().toLowerCase()}';

  String _ensureEntityKey(String entityType, int localId, {String? fallback}) {
    final mapKey = '$entityType:$localId';
    final existing = _entityKeys[mapKey];
    if (existing != null && existing.isNotEmpty) return existing;
    final assigned = fallback ?? '${entityType}_legacy_$localId';
    _entityKeys[mapKey] = assigned;
    return assigned;
  }

  int? _findLocalIdBySyncKey(String entityType, String syncKey) {
    final prefix = '$entityType:';
    for (final entry in _entityKeys.entries) {
      if (entry.key.startsWith(prefix) && entry.value == syncKey) {
        return int.tryParse(entry.key.substring(prefix.length));
      }
    }
    return null;
  }

  bool _isRemoteNewer(String remoteIso, String? localIso) {
    if (localIso == null || localIso.isEmpty) return true;
    final remoteDt = DateTime.tryParse(remoteIso);
    final localDt = DateTime.tryParse(localIso);
    if (remoteDt != null && localDt != null) {
      return remoteDt.isAfter(localDt);
    }
    return remoteIso.compareTo(localIso) > 0;
  }

  LocalSnapshot _snapshot() => LocalSnapshot(
    settings: _settings.toJson(),
    nextId: _nextId,
    collections: {
      LocalCollection.sessions: [for (final s in _sessions) s.toJson()],
      LocalCollection.messages: [for (final m in _messages) m.toJson()],
      LocalCollection.translations: [for (final r in _translations) r.toJson()],
      LocalCollection.translationPrompts: [
        for (final p in _generatedPrompts) p.toJson(),
      ],
      LocalCollection.aiQueries: [for (final r in _aiQueries) r.toJson()],
      LocalCollection.vocab: [for (final w in _words) w.toJson()],
      LocalCollection.cards: [for (final c in _cards) c.toJson()],
      LocalCollection.confusableProgress: [
        for (final p in _confusableProgress) p.toJson(),
      ],
      LocalCollection.phraseProgress: [
        for (final p in _phraseProgress) p.toJson(),
      ],
      LocalCollection.irregularProgress: [
        for (final p in _irregularProgress) p.toJson(),
      ],
      LocalCollection.grammarProgress: [
        for (final p in _grammarProgress) p.toJson(),
      ],
      LocalCollection.maimemoSticking: [
        for (final w in _maimemoSticking) w.toJson(),
      ],
      LocalCollection.maimemoParked: [
        for (final vocId in _maimemoParked) {'id': vocId},
      ],
      LocalCollection.wordAiInfo: const [],
      LocalCollection.wordAiEnrich: [
        for (final info in _aiEnrich.values) info.toEnrichJson(),
      ],
      LocalCollection.wordAiMnemonic: [
        for (final info in _aiMnemonic.values) info.toMnemonicJson(),
      ],
      LocalCollection.wordAiSupplement: [
        for (final info in _aiSupplement.values) info.toSupplementJson(),
      ],
      LocalCollection.maimemoSessions: [
        for (final s in _maimemoSessions) s.toJson(),
      ],
    },
    ankiDeletions: _ankiDeletions,
    deviceId: _ensureDeviceId(),
    lastRemoteCursor: _lastRemoteCursor,
    entityKeys: _entityKeys,
    entityUpdatedAt: _entityUpdatedAt,
    tombstones: _tombstones,
    syncedVersions: _syncedVersions,
  );

  /// Persists the whole state. The store writes only what changed since the
  /// last save, so every mutation can call this.
  void _saveAll() {
    final store = _store;
    if (store == null) return;
    store.saveSnapshot(_snapshot());
  }

  @override
  Future<void> flushSaves() => _store?.flushSaves() ?? Future.value();

  /// Persists only [rows] of [collection] (plus sync-meta deltas) via the
  /// store's incremental path — answering a question must not re-serialize
  /// the whole library on the UI thread. Falls back to a full save when the
  /// backend has no incremental write (or it fails).
  void _saveRowsIncremental(
    String collection,
    List<Map<String, dynamic>> rows, {
    Map<String, String> entityKeys = const {},
    Map<String, String> entityUpdatedAt = const {},
    Set<String> tombstoneRemovals = const {},
  }) {
    final store = _store;
    if (store == null) return;
    final ok = _trySaveRowsIncremental(
      collection,
      rows,
      entityKeys: entityKeys,
      entityUpdatedAt: entityUpdatedAt,
      tombstoneRemovals: tombstoneRemovals,
    );
    if (!ok) _saveAll();
  }

  /// Like [_saveRowsIncremental] but reports whether the incremental write
  /// happened, so multi-collection saves can fall back once instead of per
  /// collection.
  bool _trySaveRowsIncremental(
    String collection,
    List<Map<String, dynamic>> rows, {
    Map<String, String> entityKeys = const {},
    Map<String, String> entityUpdatedAt = const {},
    Set<String> tombstoneRemovals = const {},
  }) {
    final store = _store;
    if (store == null) return false;
    try {
      return store.writeRowsIncremental(
        collection: collection,
        rows: rows,
        entityKeys: entityKeys,
        entityUpdatedAt: entityUpdatedAt,
        tombstoneRemovals: tombstoneRemovals,
      );
    } catch (e) {
      debugPrint('[storage] incremental save failed, full save instead: $e');
      return false;
    }
  }

  /// Re-reads all state from the store, e.g. after an import replaced it.
  /// Clears the in-memory state first so nothing from before survives.
  Future<void> reloadFromStorage() async {
    _nextId = 100;
    _sessions.clear();
    _messages.clear();
    _translations.clear();
    _generatedPrompts.clear();
    _aiQueries.clear();
    _words.clear();
    _cards.clear();
    _confusableProgress.clear();
    _phraseProgress.clear();
    _irregularProgress.clear();
    _grammarProgress.clear();
    _maimemoSticking.clear();
    _maimemoParked.clear();
    _aiEnrich.clear();
    _aiMnemonic.clear();
    _aiSupplement.clear();
    _maimemoSessions.clear();
    _reviewedTodayIds.clear();
    _ankiDeletions.clear();
    _settings = const AppSettings();
    _deviceId = '';
    _lastRemoteCursor = '';
    _entityKeys.clear();
    _entityUpdatedAt.clear();
    _tombstones.clear();
    _syncedVersions.clear();
    await init();
  }

  /// Loads the persisted state into memory. A collection the store does not
  /// hold is left as it is.
  void _applySnapshot(LocalSnapshot snap) {
    final savedNextId = snap.nextId;
    if (savedNextId != null && savedNextId > _nextId) {
      _nextId = savedNextId;
    }

    final rawSettings = snap.settings;
    if (rawSettings != null) {
      try {
        _settings = AppSettings.fromJson(rawSettings);
      } catch (_) {}
    }

    // A collection that fails to parse is left as it was.
    void loadRows<T>(
      String collection,
      T Function(Map<String, dynamic>) fromJson,
      List<T> target, {
      int? limit,
    }) {
      if (!snap.collections.containsKey(collection)) return;
      try {
        final parsed = [
          for (final r in snap.collections[collection]!) fromJson(r),
        ];
        target
          ..clear()
          ..addAll(limit == null ? parsed : parsed.take(limit));
      } catch (_) {}
    }

    loadRows(LocalCollection.sessions, ChatSession.fromJson, _sessions);
    loadRows(LocalCollection.messages, ChatMessage.fromJson, _messages);
    loadRows(
      LocalCollection.translations,
      TranslationRecord.fromJson,
      _translations,
    );
    loadRows(
      LocalCollection.translationPrompts,
      TranslationPrompt.fromJson,
      _generatedPrompts,
      limit: _kGeneratedPromptsLimit,
    );
    loadRows(LocalCollection.aiQueries, AiQueryRecord.fromJson, _aiQueries);
    loadRows(LocalCollection.vocab, VocabWord.fromJson, _words);
    loadRows(LocalCollection.cards, StudyCard.fromJson, _cards);
    loadRows(
      LocalCollection.confusableProgress,
      ConfusableProgress.fromJson,
      _confusableProgress,
    );
    loadRows(
      LocalCollection.phraseProgress,
      PracticeProgress.fromJson,
      _phraseProgress,
    );
    loadRows(
      LocalCollection.irregularProgress,
      PracticeProgress.fromJson,
      _irregularProgress,
    );
    loadRows(
      LocalCollection.grammarProgress,
      PracticeProgress.fromJson,
      _grammarProgress,
    );
    loadRows(
      LocalCollection.maimemoSticking,
      MaiMemoStudyRecord.fromJson,
      _maimemoSticking,
    );
    _maimemoParked
      ..clear()
      ..addAll(
        snap
            .rows(LocalCollection.maimemoParked)
            .map((r) => r['id']?.toString() ?? '')
            .where((id) => id.isNotEmpty),
      );
    loadRows(
      LocalCollection.maimemoSessions,
      MaiMemoSessionSnapshot.fromJson,
      _maimemoSessions,
    );
    if (snap.collections.containsKey(LocalCollection.wordAiEnrich)) {
      try {
        _aiEnrich.clear();
        for (final r in snap.rows(LocalCollection.wordAiEnrich)) {
          final p = AiWordInfo.fromJson(r);
          if (p.word.isEmpty) continue;
          _aiEnrich[p.word] = AiWordInfo(
            word: p.word,
            enrich: p.enrich,
            updatedAt: p.updatedAt,
            enrichAttemptedAt: p.enrichAttemptedAt,
          );
        }
      } catch (_) {}
    }
    if (snap.collections.containsKey(LocalCollection.wordAiMnemonic)) {
      try {
        _aiMnemonic.clear();
        for (final r in snap.rows(LocalCollection.wordAiMnemonic)) {
          final p = AiWordInfo.fromJson(r);
          if (p.word.isEmpty) continue;
          _aiMnemonic[p.word] = AiWordInfo(
            word: p.word,
            mnemonics: p.mnemonics,
            mnemonicsManual: p.mnemonicsManual,
            updatedAt: p.updatedAt,
            mnemonicAttemptedAt: p.mnemonicAttemptedAt,
          );
        }
      } catch (_) {}
    }
    if (snap.collections.containsKey(LocalCollection.wordAiSupplement)) {
      try {
        _aiSupplement.clear();
        for (final r in snap.rows(LocalCollection.wordAiSupplement)) {
          final p = AiWordInfo.fromJson(r);
          if (p.word.isEmpty) continue;
          _aiSupplement[p.word] = AiWordInfo(
            word: p.word,
            supplements: p.supplements,
            updatedAt: p.updatedAt,
          );
        }
      } catch (_) {}
    }
    // Migrate the legacy combined word_ai_info rows into the three separate
    // collections (new-collection rows win when both exist).
    if (snap.collections.containsKey(LocalCollection.wordAiInfo)) {
      try {
        for (final r in snap.rows(LocalCollection.wordAiInfo)) {
          final p = AiWordInfo.fromJson(r);
          if (p.word.isEmpty) continue;
          if (p.enrich.isNotEmpty && !_aiEnrich.containsKey(p.word)) {
            _aiEnrich[p.word] = AiWordInfo(
              word: p.word,
              enrich: p.enrich,
              updatedAt: p.updatedAt,
              enrichAttemptedAt: p.enrichAttemptedAt,
            );
          }
          if ((p.mnemonics.isNotEmpty || p.mnemonicsManual) &&
              !_aiMnemonic.containsKey(p.word)) {
            _aiMnemonic[p.word] = AiWordInfo(
              word: p.word,
              mnemonics: p.mnemonics,
              mnemonicsManual: p.mnemonicsManual,
              updatedAt: p.updatedAt,
              mnemonicAttemptedAt: p.mnemonicAttemptedAt,
            );
          }
          if (p.supplements.isNotEmpty && !_aiSupplement.containsKey(p.word)) {
            _aiSupplement[p.word] = AiWordInfo(
              word: p.word,
              supplements: p.supplements,
              updatedAt: p.updatedAt,
            );
          }
        }
      } catch (_) {}
    }

    _ankiDeletions
      ..clear()
      ..addAll(snap.ankiDeletions);

    _deviceId = snap.deviceId;
    _lastRemoteCursor = snap.lastRemoteCursor;
    _entityKeys
      ..clear()
      ..addAll(snap.entityKeys);
    _entityUpdatedAt
      ..clear()
      ..addAll(snap.entityUpdatedAt);
    _tombstones
      ..clear()
      ..addAll(snap.tombstones);
    _syncedVersions
      ..clear()
      ..addAll(snap.syncedVersions);
  }

  /// Rewrites stored `word` kinds whose front is not a pure English word
  /// to `phrase` (see [normalizeCardKind]). Cards without a stored kind
  /// need nothing: [StudyCard.effectiveKind] infers them under the same
  /// rule. Like the FSRS-only writes, only the sync timestamp is bumped:
  /// `updatedAt` and the Anki status stay, so nothing is re-uploaded to
  /// Anki, while cloud sync still picks the corrected kind up because the
  /// entity timestamp is newer. Returns whether anything changed.
  bool _demoteStoredWordKinds() {
    var changed = false;
    final now = _nowIso();
    for (var i = 0; i < _cards.length; i++) {
      final card = _cards[i];
      final fixed = normalizeCardKind(card.kind, card.front);
      if (fixed == card.kind) continue;
      _cards[i] = card.copyWith(kind: fixed);
      final key = _ensureEntityKey(
        SyncEntityType.studyCard,
        card.id,
        fallback: _newSyncKey('sc'),
      );
      final comp = _composite(SyncEntityType.studyCard, key);
      _entityUpdatedAt[comp] = now;
      _tombstones.remove(comp);
      changed = true;
    }
    return changed;
  }

  /// Tags stored review logs written by 墨墨 practice before logs
  /// carried a source (see [isLegacyMaiMemoLogId]), so they stop
  /// counting against the card-review daily budgets. Only the sync
  /// timestamp is bumped, like [_demoteStoredWordKinds]. Returns
  /// whether anything changed.
  bool _tagLegacyMaiMemoLogs() {
    var changed = false;
    final now = _nowIso();
    for (var i = 0; i < _cards.length; i++) {
      final card = _cards[i];
      bool legacy(CardReviewLog l) =>
          l.source.isEmpty && isLegacyMaiMemoLogId(l.id);
      if (!card.reviewLogs.any(legacy)) continue;
      _cards[i] = card.copyWith(
        reviewLogs: [
          for (final l in card.reviewLogs)
            if (legacy(l))
              CardReviewLog(
                id: l.id,
                rating: l.rating,
                stateBefore: l.stateBefore,
                reviewedAt: l.reviewedAt,
                elapsedDays: l.elapsedDays,
                scheduledSeconds: l.scheduledSeconds,
                durationMs: l.durationMs,
                source: kCardReviewLogSourceMaiMemo,
              )
            else
              l,
        ],
      );
      final key = _ensureEntityKey(
        SyncEntityType.studyCard,
        card.id,
        fallback: _newSyncKey('sc'),
      );
      final comp = _composite(SyncEntityType.studyCard, key);
      _entityUpdatedAt[comp] = now;
      _tombstones.remove(comp);
      changed = true;
    }
    return changed;
  }

  @override
  Future<void> init() async {
    final store = _store;
    // Without a store there is nothing to load: the state stays as it is.
    if (store != null) _applySnapshot(store.loadSnapshot());
    _ensureDeviceId();
    final demotedKinds = _demoteStoredWordKinds();
    final taggedLogs = _tagLegacyMaiMemoLogs();
    if (demotedKinds || taggedLogs) _saveAll();

    if (_words.isEmpty) {
      final now = DateTime.now().toUtc().toIso8601String();
      _words.addAll([
        VocabWord(
          id: 1,
          word: 'articulate',
          phonetic: '/ɑːrˈtɪkjuleɪt/',
          partOfSpeech: 'v. / adj.',
          meaningZh: '清晰地表达；善于表达的',
          exampleEn:
              'She was able to articulate her ideas clearly during the meeting.',
          exampleZh: '她在会议期间能够清晰地表达自己的想法。',
          familiarity: 0,
          easeFactor: 2.5,
          intervalDays: 0,
          repetitions: 0,
          lapseCount: 0,
          nextReviewAt: now,
        ),
        VocabWord(
          id: 2,
          word: 'resilient',
          phonetic: '/rɪˈzɪliənt/',
          partOfSpeech: 'adj.',
          meaningZh: '有韧性的；能迅速恢复的',
          exampleEn:
              'Building a resilient learning habit takes patience and consistency.',
          exampleZh: '养成有韧性的学习习惯需要耐心和坚持。',
          familiarity: 0,
          easeFactor: 2.5,
          intervalDays: 0,
          repetitions: 0,
          lapseCount: 0,
          nextReviewAt: now,
        ),
        VocabWord(
          id: 3,
          word: 'nuance',
          phonetic: '/ˈnjuːɑːns/',
          partOfSpeech: 'n.',
          meaningZh: '细微差别；微妙之处',
          exampleEn:
              'Understanding cultural nuances helps you sound much more natural.',
          exampleZh: '理解文化上的细微差别能让你说话更地道。',
          familiarity: 0,
          easeFactor: 2.5,
          intervalDays: 0,
          repetitions: 0,
          lapseCount: 0,
          nextReviewAt: now,
        ),
        VocabWord(
          id: 4,
          word: 'pragmatic',
          phonetic: '/præɡˈmætɪk/',
          partOfSpeech: 'adj.',
          meaningZh: '务实的；实用主义的',
          exampleEn:
              "Let's take a pragmatic approach to solving this performance issue.",
          exampleZh: '让我们用务实的方法来解决这个性能问题。',
          familiarity: 0,
          easeFactor: 2.5,
          intervalDays: 0,
          repetitions: 0,
          lapseCount: 0,
          nextReviewAt: now,
        ),
        VocabWord(
          id: 5,
          word: 'coherent',
          phonetic: '/koʊˈhɪrənt/',
          partOfSpeech: 'adj.',
          meaningZh: '连贯的；条理清晰的',
          exampleEn:
              'Your essay needs a more coherent structure between paragraphs.',
          exampleZh: '你的文章段落之间需要更连贯的结构。',
          familiarity: 0,
          easeFactor: 2.5,
          intervalDays: 0,
          repetitions: 0,
          lapseCount: 0,
          nextReviewAt: now,
        ),
        VocabWord(
          id: 6,
          word: 'elaborate',
          phonetic: '/ɪˈlæbəreɪt/',
          partOfSpeech: 'v. / adj.',
          meaningZh: '详细阐述；精心制作的',
          exampleEn:
              'Could you elaborate on how your team handled that deadline?',
          exampleZh: '你能详细说明你们团队当时是如何应对那个截止日期的吗？',
          familiarity: 0,
          easeFactor: 2.5,
          intervalDays: 0,
          repetitions: 0,
          lapseCount: 0,
          nextReviewAt: now,
        ),
      ]);
    }
  }

  @override
  Future<ChatSession> createChatSession(
    String title,
    String scenario, {
    String groupName = '默认分组',
    String systemPrompt = '',
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final session = ChatSession(
      id: _nextId++,
      title: title,
      scenario: scenario,
      groupName: groupName.trim().isEmpty ? '默认分组' : groupName.trim(),
      systemPrompt: systemPrompt.trim(),
      createdAt: now,
      updatedAt: now,
    );
    _sessions.insert(0, session);
    final key = _newSyncKey('cs');
    _entityKeys['${SyncEntityType.chatSession}:${session.id}'] = key;
    _entityUpdatedAt[_composite(SyncEntityType.chatSession, key)] = now;
    _tombstones.remove(_composite(SyncEntityType.chatSession, key));
    _saveAll();
    _notifyMutation();
    return session;
  }

  @override
  Future<ChatSession> updateChatSession(ChatSession session) async {
    final idx = _sessions.indexWhere((s) => s.id == session.id);
    final now = _nowIso();
    final updated = session.copyWith(updatedAt: now);
    if (idx != -1) {
      _sessions[idx] = updated;
    } else {
      _sessions.insert(0, updated);
    }
    final key = _ensureEntityKey(
      SyncEntityType.chatSession,
      updated.id,
      fallback: _newSyncKey('cs'),
    );
    _entityUpdatedAt[_composite(SyncEntityType.chatSession, key)] = now;
    _tombstones.remove(_composite(SyncEntityType.chatSession, key));
    _saveAll();
    _notifyMutation();
    return updated;
  }

  @override
  Future<List<ChatSession>> listChatSessions() async =>
      List.unmodifiable(_sessions);

  @override
  Future<void> deleteChatSession(int sessionId) async {
    final now = _nowIso();
    final sessionKey = _entityKeys.remove(
      '${SyncEntityType.chatSession}:$sessionId',
    );
    if (sessionKey != null && sessionKey.isNotEmpty) {
      final comp = _composite(SyncEntityType.chatSession, sessionKey);
      _entityUpdatedAt.remove(comp);
      _tombstones[comp] = now;
    }
    for (final m in _messages.where((m) => m.sessionId == sessionId)) {
      final msgKey = _entityKeys.remove(
        '${SyncEntityType.chatMessage}:${m.id}',
      );
      if (msgKey != null && msgKey.isNotEmpty) {
        final comp = _composite(SyncEntityType.chatMessage, msgKey);
        _entityUpdatedAt.remove(comp);
        _tombstones[comp] = now;
      }
    }
    _sessions.removeWhere((s) => s.id == sessionId);
    _messages.removeWhere((m) => m.sessionId == sessionId);
    _saveAll();
    _notifyMutation();
  }

  @override
  Future<List<ChatMessage>> getChatMessages(int sessionId) async =>
      _messages.where((m) => m.sessionId == sessionId).toList();

  @override
  Future<ChatMessage> addChatMessage({
    required int sessionId,
    required String role,
    required String content,
    String? feedback,
    List<WritingIssue> issues = const [],
  }) async {
    final now = DateTime.now().toUtc().toIso8601String();
    final msg = ChatMessage(
      id: _nextId++,
      sessionId: sessionId,
      role: role,
      content: content,
      feedback: feedback,
      issues: issues,
      createdAt: now,
    );
    _messages.add(msg);
    final key = _newSyncKey('cm');
    _entityKeys['${SyncEntityType.chatMessage}:${msg.id}'] = key;
    _entityUpdatedAt[_composite(SyncEntityType.chatMessage, key)] = now;
    _tombstones.remove(_composite(SyncEntityType.chatMessage, key));
    _saveAll();
    _notifyMutation();
    return msg;
  }

  @override
  Future<TranslationRecord> saveTranslationRecord({
    required String direction,
    required String sourceText,
    required String userTranslation,
    required String referenceTranslation,
    String correctedText = '',
    required String feedback,
    List<WritingIssue> issues = const [],
  }) async {
    final record = TranslationRecord(
      id: _nextId++,
      direction: direction,
      sourceText: sourceText,
      userTranslation: userTranslation,
      referenceTranslation: referenceTranslation,
      correctedText: correctedText,
      feedback: feedback,
      issues: issues,
      isFavorite: false,
      createdAt: DateTime.now().toUtc().toIso8601String(),
    );
    _translations.insert(0, record);
    final key = _newSyncKey('tr');
    _entityKeys['${SyncEntityType.translation}:${record.id}'] = key;
    _entityUpdatedAt[_composite(SyncEntityType.translation, key)] =
        record.createdAt;
    _tombstones.remove(_composite(SyncEntityType.translation, key));
    _saveAll();
    _notifyMutation();
    return record;
  }

  @override
  Future<List<TranslationRecord>> listTranslationRecords() async =>
      List.unmodifiable(_translations);

  @override
  Future<List<TranslationPrompt>> listGeneratedPrompts() async =>
      List.unmodifiable(_generatedPrompts);

  @override
  Future<void> addGeneratedPrompts(List<TranslationPrompt> prompts) async {
    final seen = {
      for (final p in _generatedPrompts)
        TranslationPrompt.normalizeSource(p.source),
    };
    final fresh = <TranslationPrompt>[];
    for (final p in prompts) {
      final key = TranslationPrompt.normalizeSource(p.source);
      if (key.isEmpty || !seen.add(key)) continue;
      fresh.add(p);
    }
    if (fresh.isEmpty) return;
    _generatedPrompts.insertAll(0, fresh);
    if (_generatedPrompts.length > _kGeneratedPromptsLimit) {
      _generatedPrompts.removeRange(
        _kGeneratedPromptsLimit,
        _generatedPrompts.length,
      );
    }
    _saveAll();
  }

  @override
  Future<void> deleteGeneratedPrompt(String id) async {
    _generatedPrompts.removeWhere((p) => p.id == id);
    _saveAll();
  }

  @override
  Future<List<AiQueryRecord>> listAiQueries() async =>
      List.unmodifiable(_aiQueries);

  @override
  Future<AiQueryRecord> saveAiQuery(AiQueryRecord record) async {
    final index = _aiQueries.indexWhere((r) => r.id == record.id);
    if (index != -1) {
      _aiQueries[index] = record;
    } else {
      _aiQueries.insert(0, record);
    }
    if (_aiQueries.length > _kAiQueryLimit) {
      _aiQueries.removeRange(_kAiQueryLimit, _aiQueries.length);
    }
    _saveAll();
    return record;
  }

  @override
  Future<void> deleteAiQuery(int id) async {
    _aiQueries.removeWhere((r) => r.id == id);
    _saveAll();
  }

  @override
  Future<void> clearAiQueries() async {
    _aiQueries.clear();
    _saveAll();
  }

  @override
  Future<List<MaiMemoStudyRecord>> listMaiMemoStickingWords() async {
    final sorted = [..._maimemoSticking]
      ..sort((a, b) {
        final aDate = (a.nextStudyDate?.isEmpty ?? true)
            ? null
            : DateTime.tryParse(a.nextStudyDate!);
        final bDate = (b.nextStudyDate?.isEmpty ?? true)
            ? null
            : DateTime.tryParse(b.nextStudyDate!);
        if (aDate != null && bDate != null) {
          final byDate = aDate.compareTo(bDate);
          if (byDate != 0) return byDate;
        } else if (aDate != null) {
          return -1;
        } else if (bDate != null) {
          return 1;
        }
        return a.spelling.toLowerCase().compareTo(b.spelling.toLowerCase());
      });
    return List.unmodifiable(sorted);
  }

  @override
  Future<void> replaceMaiMemoStickingWords(
    List<MaiMemoStudyRecord> words, {
    required DateTime fetchedAt,
  }) async {
    final now = _nowIso();
    final stamp = fetchedAt.toUtc().toIso8601String();
    final seen = <String>{};
    final deduped = [
      for (final w in words)
        if (seen.add(w.vocId)) w.copyWith(fetchedAt: stamp),
    ];
    var changed = false;
    String withoutFetchedAt(MaiMemoStudyRecord w) {
      final map = w.toJson()..remove('fetchedAt');
      return jsonEncode(map);
    }

    for (final w in deduped) {
      final comp = _composite(SyncEntityType.maimemoSticking, w.vocId);
      final oldIdx = _maimemoSticking.indexWhere((o) => o.vocId == w.vocId);
      if (oldIdx == -1 ||
          withoutFetchedAt(_maimemoSticking[oldIdx]) != withoutFetchedAt(w)) {
        _entityUpdatedAt[comp] = now;
        _tombstones.remove(comp);
        changed = true;
      }
    }
    final newIds = deduped.map((w) => w.vocId).toSet();
    for (final old in _maimemoSticking) {
      if (!newIds.contains(old.vocId)) {
        final comp = _composite(SyncEntityType.maimemoSticking, old.vocId);
        _entityUpdatedAt.remove(comp);
        _tombstones[comp] = now;
        changed = true;
      }
    }
    _maimemoSticking
      ..clear()
      ..addAll(deduped);
    _saveAll();
    if (changed) _notifyMutation();
  }

  @override
  Future<Set<String>> listMaiMemoParkedVocIds() async =>
      Set.unmodifiable(_maimemoParked);

  @override
  Future<void> setMaiMemoParked(String vocId, bool parked) async {
    if (vocId.trim().isEmpty) return;
    final changed = parked
        ? _maimemoParked.add(vocId)
        : _maimemoParked.remove(vocId);
    if (!changed) return;
    // Cloud-synced like the sticking list itself: parking writes a
    // maimemo_parked record, unparking leaves a tombstone.
    final comp = _composite(SyncEntityType.maimemoParked, vocId);
    if (parked) {
      _entityUpdatedAt[comp] = _nowIso();
      _tombstones.remove(comp);
    } else {
      _entityUpdatedAt.remove(comp);
      _tombstones[comp] = _nowIso();
    }
    _saveAll();
    _notifyMutation();
  }

  String _latestIso(Iterable<String?> values) {
    var best = '';
    DateTime? bestDt;
    for (final v in values) {
      if (v == null || v.isEmpty) continue;
      final dt = DateTime.tryParse(v);
      if (best.isEmpty) {
        best = v;
        bestDt = dt;
        continue;
      }
      if (dt != null && bestDt != null) {
        if (dt.isAfter(bestDt)) {
          best = v;
          bestDt = dt;
        }
      } else if (v.compareTo(best) > 0) {
        best = v;
      }
    }
    return best;
  }

  AiWordInfo _aggregateAi(String key) {
    final e = _aiEnrich[key];
    final m = _aiMnemonic[key];
    final s = _aiSupplement[key];
    return AiWordInfo(
      word: key,
      enrich: e?.enrich ?? const {},
      mnemonics: m?.mnemonics ?? const [],
      mnemonicsManual: m?.mnemonicsManual ?? false,
      supplements: s?.supplements ?? const [],
      updatedAt: _latestIso([e?.updatedAt, m?.updatedAt, s?.updatedAt]),
      enrichAttemptedAt: e?.enrichAttemptedAt ?? '',
      mnemonicAttemptedAt: m?.mnemonicAttemptedAt ?? '',
    );
  }

  void _storeAiEnrich(
    String key,
    Map<String, dynamic> enrich,
    String ts, {
    String attemptedAt = '',
  }) {
    final comp = _composite(SyncEntityType.wordAiEnrich, key);
    if (enrich.isEmpty && attemptedAt.isEmpty) {
      final had = _aiEnrich.remove(key) != null;
      _entityUpdatedAt.remove(comp);
      if (had) _tombstones[comp] = ts;
      _aiInfoVersion++;
      return;
    }
    _aiEnrich[key] = AiWordInfo(
      word: key,
      enrich: enrich,
      updatedAt: ts,
      enrichAttemptedAt: attemptedAt,
    );
    _entityUpdatedAt[comp] = ts;
    _tombstones.remove(comp);
    _aiInfoVersion++;
  }

  void _storeAiMnemonic(
    String key,
    List<String> mnemonics,
    bool manual,
    String ts, {
    String attemptedAt = '',
  }) {
    final comp = _composite(SyncEntityType.wordAiMnemonic, key);
    final cleaned = [
      for (final m in mnemonics)
        if (m.trim().isNotEmpty) m.trim(),
    ];
    if (cleaned.isEmpty && !manual && attemptedAt.isEmpty) {
      final had = _aiMnemonic.remove(key) != null;
      _entityUpdatedAt.remove(comp);
      if (had) _tombstones[comp] = ts;
      _aiInfoVersion++;
      return;
    }
    _aiMnemonic[key] = AiWordInfo(
      word: key,
      mnemonics: cleaned,
      mnemonicsManual: manual,
      updatedAt: ts,
      mnemonicAttemptedAt: attemptedAt,
    );
    _entityUpdatedAt[comp] = ts;
    _tombstones.remove(comp);
    _aiInfoVersion++;
  }

  void _storeAiSupplement(String key, List<String> supplements, String ts) {
    final comp = _composite(SyncEntityType.wordAiSupplement, key);
    final cleaned = [
      for (final s in supplements)
        if (s.trim().isNotEmpty) s.trim(),
    ];
    if (cleaned.isEmpty) {
      final had = _aiSupplement.remove(key) != null;
      _entityUpdatedAt.remove(comp);
      if (had) _tombstones[comp] = ts;
      _aiInfoVersion++;
      return;
    }
    _aiSupplement[key] = AiWordInfo(
      word: key,
      supplements: cleaned,
      updatedAt: ts,
    );
    _entityUpdatedAt[comp] = ts;
    _tombstones.remove(comp);
    _aiInfoVersion++;
  }

  @override
  Future<AiWordInfo?> getAiWordInfo(String word) async {
    final key = normalizeAiWordKey(word);
    if (key.isEmpty) return null;
    if (!_aiEnrich.containsKey(key) &&
        !_aiMnemonic.containsKey(key) &&
        !_aiSupplement.containsKey(key)) {
      return null;
    }
    return _aggregateAi(key);
  }

  @override
  Future<List<AiWordInfo>> listAiWordInfos() async {
    final keys = <String>{
      ..._aiEnrich.keys,
      ..._aiMnemonic.keys,
      ..._aiSupplement.keys,
    };
    return List.unmodifiable([for (final k in keys) _aggregateAi(k)]);
  }

  @override
  Future<void> saveAiWordInfo(AiWordInfo info) async {
    final key = normalizeAiWordKey(info.word);
    if (key.isEmpty) return;
    final ts = info.updatedAt.isNotEmpty ? info.updatedAt : _nowIso();
    _storeAiEnrich(key, info.enrich, ts, attemptedAt: info.enrichAttemptedAt);
    _storeAiMnemonic(
      key,
      info.mnemonics,
      info.mnemonicsManual,
      ts,
      attemptedAt: info.mnemonicAttemptedAt,
    );
    _storeAiSupplement(key, info.supplements, ts);
    _saveAll();
    _notifyMutation();
  }

  @override
  Future<void> saveAiEnrich(
    String word,
    Map<String, dynamic> enrich, {
    String? updatedAt,
  }) async {
    final key = normalizeAiWordKey(word);
    if (key.isEmpty) return;
    final ts = (updatedAt != null && updatedAt.isNotEmpty)
        ? updatedAt
        : _nowIso();
    _storeAiEnrich(key, enrich, ts);
    _saveAll();
    _notifyMutation();
  }

  @override
  Future<void> saveAiMnemonic(
    String word,
    List<String> mnemonics, {
    bool manual = false,
    String? updatedAt,
  }) async {
    final key = normalizeAiWordKey(word);
    if (key.isEmpty) return;
    final ts = (updatedAt != null && updatedAt.isNotEmpty)
        ? updatedAt
        : _nowIso();
    _storeAiMnemonic(key, mnemonics, manual, ts);
    _saveAll();
    _notifyMutation();
  }

  @override
  Future<void> saveAiSupplement(
    String word,
    String supplement, {
    String? updatedAt,
  }) => saveAiSupplements(word, [supplement], updatedAt: updatedAt);

  @override
  Future<void> saveAiSupplements(
    String word,
    List<String> supplements, {
    String? updatedAt,
  }) async {
    final key = normalizeAiWordKey(word);
    if (key.isEmpty) return;
    final ts = (updatedAt != null && updatedAt.isNotEmpty)
        ? updatedAt
        : _nowIso();
    _storeAiSupplement(key, supplements, ts);
    _saveAll();
    _notifyMutation();
  }

  @override
  Future<String> aiKindUpdatedAt(String word, AiInfoKind kind) async {
    final key = normalizeAiWordKey(word);
    return switch (kind) {
      AiInfoKind.enrich => _aiEnrich[key]?.updatedAt ?? '',
      AiInfoKind.mnemonic => _aiMnemonic[key]?.updatedAt ?? '',
      AiInfoKind.supplement => _aiSupplement[key]?.updatedAt ?? '',
    };
  }

  @override
  Future<void> recordAiAttempt(
    String word, {
    bool enrich = false,
    bool mnemonic = false,
    DateTime? at,
  }) async {
    final key = normalizeAiWordKey(word);
    if (key.isEmpty || (!enrich && !mnemonic)) return;
    final ts = (at ?? DateTime.now().toUtc()).toIso8601String();
    var saved = true;
    if (enrich) {
      final prev = _aiEnrich[key];
      _storeAiEnrich(key, prev?.enrich ?? const {}, ts, attemptedAt: ts);
      final info = _aiEnrich[key];
      final comp = _composite(SyncEntityType.wordAiEnrich, key);
      saved =
          info != null &&
          _trySaveRowsIncremental(
            LocalCollection.wordAiEnrich,
            [info.toEnrichJson()],
            entityUpdatedAt: {comp: ts},
            tombstoneRemovals: {comp},
          ) &&
          saved;
    }
    if (mnemonic) {
      final prev = _aiMnemonic[key];
      _storeAiMnemonic(
        key,
        prev?.mnemonics ?? const [],
        prev?.mnemonicsManual ?? false,
        ts,
        attemptedAt: ts,
      );
      final info = _aiMnemonic[key];
      final comp = _composite(SyncEntityType.wordAiMnemonic, key);
      saved =
          info != null &&
          _trySaveRowsIncremental(
            LocalCollection.wordAiMnemonic,
            [info.toMnemonicJson()],
            entityUpdatedAt: {comp: ts},
            tombstoneRemovals: {comp},
          ) &&
          saved;
    }
    if (!saved) _saveAll();
    _notifyMutation();
  }

  @override
  Future<void> deleteAiWordInfo(String word) async {
    final key = normalizeAiWordKey(word);
    if (key.isEmpty) return;
    final hadAny =
        _aiEnrich.containsKey(key) ||
        _aiMnemonic.containsKey(key) ||
        _aiSupplement.containsKey(key);
    if (!hadAny) return;
    final now = _nowIso();
    _aiEnrich.remove(key);
    _aiMnemonic.remove(key);
    _aiSupplement.remove(key);
    for (final type in const [
      SyncEntityType.wordAiEnrich,
      SyncEntityType.wordAiMnemonic,
      SyncEntityType.wordAiSupplement,
      SyncEntityType.wordAiInfo,
    ]) {
      final comp = _composite(type, key);
      _entityUpdatedAt.remove(comp);
      _tombstones[comp] = now;
    }
    _aiInfoVersion++;
    _saveAll();
    _notifyMutation();
  }

  @override
  Future<MaiMemoSessionSnapshot?> getMaiMemoSession(String source) async {
    for (final s in _maimemoSessions) {
      if (s.source == source) return s;
    }
    return null;
  }

  @override
  Future<void> saveMaiMemoSession(MaiMemoSessionSnapshot snapshot) async {
    if (snapshot.source.isEmpty) return;
    final idx = _maimemoSessions.indexWhere((s) => s.source == snapshot.source);
    if (idx != -1) {
      _maimemoSessions[idx] = snapshot;
    } else {
      _maimemoSessions.add(snapshot);
    }
    final comp = _composite(SyncEntityType.maimemoSession, snapshot.source);
    _entityUpdatedAt[comp] = _nowIso();
    _tombstones.remove(comp);
    _saveRowsIncremental(
      LocalCollection.maimemoSessions,
      [snapshot.toJson()],
      entityUpdatedAt: {comp: _entityUpdatedAt[comp]!},
      tombstoneRemovals: {comp},
    );
    _notifyMutation();
  }

  @override
  Future<void> deleteMaiMemoSession(String source) async {
    final before = _maimemoSessions.length;
    _maimemoSessions.removeWhere((s) => s.source == source);
    if (_maimemoSessions.length == before) return;
    final comp = _composite(SyncEntityType.maimemoSession, source);
    _entityUpdatedAt.remove(comp);
    _tombstones[comp] = _nowIso();
    _saveAll();
    _notifyMutation();
  }

  @override
  Future<bool> toggleFavoriteTranslation(int id) async {
    final index = _translations.indexWhere((r) => r.id == id);
    if (index == -1) return false;
    final next = !_translations[index].isFavorite;
    _translations[index] = _translations[index].copyWith(isFavorite: next);
    final key = _ensureEntityKey(
      SyncEntityType.translation,
      id,
      fallback: _newSyncKey('tr'),
    );
    _entityUpdatedAt[_composite(SyncEntityType.translation, key)] = _nowIso();
    _saveAll();
    _notifyMutation();
    return next;
  }

  @override
  Future<void> deleteTranslationRecord(int id) async {
    final key = _entityKeys.remove('${SyncEntityType.translation}:$id');
    if (key != null && key.isNotEmpty) {
      final comp = _composite(SyncEntityType.translation, key);
      _entityUpdatedAt.remove(comp);
      _tombstones[comp] = _nowIso();
    }
    _translations.removeWhere((r) => r.id == id);
    _saveAll();
    _notifyMutation();
  }

  @override
  Future<List<VocabWord>> getTodayVocabQueue({int limit = 20}) async {
    final now = DateTime.now().toUtc();
    final due = _words.where((w) {
      final dt = DateTime.tryParse(w.nextReviewAt) ?? now;
      return !dt.isAfter(now);
    }).toList()..sort((a, b) => a.familiarity.compareTo(b.familiarity));
    return due.take(limit).toList();
  }

  @override
  Future<ReviewResult> submitVocabReview(
    int wordId,
    ReviewRating rating,
  ) async {
    final idx = _words.indexWhere((w) => w.id == wordId);
    if (idx == -1) {
      throw StateError('Word $wordId not found');
    }
    final word = _words[idx];
    final now = DateTime.now().toUtc();
    _reviewedTodayIds.add(wordId);

    late final VocabWord updated;
    var requeue = false;

    switch (rating) {
      case ReviewRating.known:
        final reps = word.repetitions + 1;
        final fam = min(5, word.familiarity + 1);
        final ef = min(3.0, word.easeFactor + 0.1);
        final days = switch (reps) {
          1 => 1.0,
          2 => 3.0,
          3 => 7.0,
          _ => min(180.0, (max(1.0, word.intervalDays) * ef).roundToDouble()),
        };
        updated = word.copyWith(
          familiarity: fam,
          easeFactor: ef,
          intervalDays: days,
          repetitions: reps,
          nextReviewAt: now
              .add(Duration(seconds: (days * 86400).toInt()))
              .toIso8601String(),
          lastReviewedAt: now.toIso8601String(),
        );
      case ReviewRating.fuzzy:
        requeue = true;
        updated = word.copyWith(
          familiarity: max(1, word.familiarity),
          easeFactor: max(1.3, word.easeFactor - 0.15),
          intervalDays: 0.5,
          nextReviewAt: now.add(const Duration(hours: 12)).toIso8601String(),
          lastReviewedAt: now.toIso8601String(),
        );
      case ReviewRating.forgot:
        requeue = true;
        updated = word.copyWith(
          familiarity: max(0, word.familiarity - 1),
          easeFactor: max(1.3, word.easeFactor - 0.2),
          intervalDays: 0,
          repetitions: 0,
          lapseCount: word.lapseCount + 1,
          nextReviewAt: now.add(const Duration(minutes: 10)).toIso8601String(),
          lastReviewedAt: now.toIso8601String(),
        );
    }

    _words[idx] = updated;
    final key = _vocabSyncKey(updated.word);
    _entityKeys['${SyncEntityType.vocab}:${updated.id}'] = key;
    _entityUpdatedAt[_composite(SyncEntityType.vocab, key)] = _nowIso();
    _tombstones.remove(_composite(SyncEntityType.vocab, key));
    _saveAll();
    _notifyMutation();
    return ReviewResult(word: updated, requeueInSession: requeue);
  }

  @override
  Future<VocabWord> addVocabWord({
    required String word,
    required String phonetic,
    required String partOfSpeech,
    required String meaningZh,
    required String exampleEn,
    required String exampleZh,
  }) async {
    final item = VocabWord(
      id: _nextId++,
      word: word,
      phonetic: phonetic,
      partOfSpeech: partOfSpeech,
      meaningZh: meaningZh,
      exampleEn: exampleEn,
      exampleZh: exampleZh,
      familiarity: 0,
      easeFactor: 2.5,
      intervalDays: 0,
      repetitions: 0,
      lapseCount: 0,
      nextReviewAt: DateTime.now().toUtc().toIso8601String(),
    );
    _words.insert(0, item);
    final key = _vocabSyncKey(item.word);
    _entityKeys['${SyncEntityType.vocab}:${item.id}'] = key;
    _entityUpdatedAt[_composite(SyncEntityType.vocab, key)] = _nowIso();
    _tombstones.remove(_composite(SyncEntityType.vocab, key));
    _saveAll();
    _notifyMutation();
    return item;
  }

  @override
  Future<List<VocabWord>> listVocabWords({String? query}) async {
    final q = query?.trim().toLowerCase();
    if (q == null || q.isEmpty) return List.unmodifiable(_words);
    return _words
        .where(
          (w) => w.word.toLowerCase().contains(q) || w.meaningZh.contains(q),
        )
        .toList();
  }

  @override
  Future<VocabStats> getVocabStats() async {
    final now = DateTime.now().toUtc();
    final due = _words.where((w) {
      final dt = DateTime.tryParse(w.nextReviewAt) ?? now;
      return !dt.isAfter(now);
    }).length;
    final mastered = _words.where((w) => w.familiarity >= 4).length;
    return VocabStats(
      totalWords: _words.length,
      dueToday: due,
      masteredWords: mastered,
      reviewedToday: _reviewedTodayIds.length,
    );
  }

  @override
  Future<AppSettings> getSettings() async => _settings;

  @override
  Future<AppSettings> updateSettings(AppSettings settings) async {
    final syncChanged =
        jsonEncode(_settings.toSyncJson()) != jsonEncode(settings.toSyncJson());
    _settings = settings;
    if (syncChanged) {
      _entityUpdatedAt[_composite(SyncEntityType.settings, 'default')] =
          _nowIso();
    }
    _saveAll();
    if (syncChanged) {
      _notifyMutation();
    }
    return _settings;
  }

  @override
  Future<List<StudyCard>> listStudyCards() async => List.unmodifiable(_cards);

  @override
  Future<StudyCard?> findStudyCardByFront(String front) async =>
      _findCardByFront(front);

  StudyCard? _findCardByFront(String front) {
    final key = studyCardFrontKey(front);
    if (key.isEmpty) return null;
    for (final c in _cards) {
      if (_cardFrontKey(c) == key) return c;
    }
    return null;
  }

  @override
  Future<StudyCard> addStudyCard({
    required String source,
    required String sourceLabel,
    required WritingIssueCategory category,
    required String front,
    required String back,
    String? typingAnswer,
    String originalText = '',
    String suggestionText = '',
    List<String> tags = const [],
    int? ankiNoteId,
    String? kind,
    String originApp = '',
    String originTitle = '',
    String originContext = '',
    String originUrl = '',
  }) async {
    final existing = _findCardByFront(front);
    if (existing != null) throw DuplicateStudyCardException(existing);
    final now = DateTime.now().toUtc().toIso8601String();
    final card = StudyCard(
      id: _nextId++,
      source: source,
      sourceLabel: sourceLabel,
      category: category,
      front: front,
      back: back,
      typingAnswer: typingAnswer,
      originalText: originalText,
      suggestionText: suggestionText,
      tags: tags,
      ankiNoteId: ankiNoteId,
      ankiSyncStatus: ankiNoteId != null ? 'synced' : 'pending',
      createdAt: now,
      updatedAt: now,
      // `word` is only for a pure English word; demote anything else.
      kind: normalizeCardKind(kind, front),
      originApp: originApp,
      originTitle: originTitle,
      originContext: originContext,
      originUrl: originUrl,
    );
    _cards.insert(0, card);
    final key = _newSyncKey('sc');
    _entityKeys['${SyncEntityType.studyCard}:${card.id}'] = key;
    _entityUpdatedAt[_composite(SyncEntityType.studyCard, key)] = now;
    _tombstones.remove(_composite(SyncEntityType.studyCard, key));
    _saveAll();
    _notifyMutation();
    return card;
  }

  @override
  Future<StudyCard> updateStudyCard(StudyCard card) async {
    final idx = _cards.indexWhere((c) => c.id == card.id);
    final now = _nowIso();
    // `word` is only for a pure English word; demote anything else.
    final fixedKind = normalizeCardKind(card.kind, card.front);
    final kindFixed = fixedKind == card.kind
        ? card
        : card.copyWith(kind: fixedKind);
    final nextStatus =
        kindFixed.ankiNoteId != null && kindFixed.ankiSyncStatus == 'synced'
        ? 'dirty'
        : kindFixed.ankiSyncStatus;
    final updated = kindFixed.copyWith(
      ankiSyncStatus: nextStatus,
      updatedAt: now,
    );
    if (idx != -1) {
      _cards[idx] = updated;
    } else {
      _cards.insert(0, updated);
    }
    final key = _ensureEntityKey(
      SyncEntityType.studyCard,
      updated.id,
      fallback: _newSyncKey('sc'),
    );
    _entityUpdatedAt[_composite(SyncEntityType.studyCard, key)] = now;
    _tombstones.remove(_composite(SyncEntityType.studyCard, key));
    _saveAll();
    _notifyMutation();
    return updated;
  }

  @override
  Future<void> deleteStudyCard(int id, {bool deleteInAnki = true}) async {
    final idx = _cards.indexWhere((c) => c.id == id);
    if (deleteInAnki && idx != -1) {
      final noteId = _cards[idx].ankiNoteId;
      if (noteId != null && !_ankiDeletions.contains(noteId)) {
        _ankiDeletions.add(noteId);
      }
    }
    final key = _entityKeys.remove('${SyncEntityType.studyCard}:$id');
    if (key != null && key.isNotEmpty) {
      final comp = _composite(SyncEntityType.studyCard, key);
      _entityUpdatedAt.remove(comp);
      _tombstones[comp] = _nowIso();
    }
    _cards.removeWhere((c) => c.id == id);
    _saveAll();
    _notifyMutation();
  }

  @override
  Future<List<ConfusableProgress>> listConfusableProgress() async =>
      List.unmodifiable(_confusableProgress);

  @override
  Future<ConfusableProgress> saveConfusableProgress(
    ConfusableProgress progress,
  ) => _saveProgress(
    _confusableProgress,
    SyncEntityType.confusableProgress,
    LocalCollection.confusableProgress,
    progress,
  );

  @override
  Future<List<PracticeProgress>> listPhraseProgress() async =>
      List.unmodifiable(_phraseProgress);

  @override
  Future<PracticeProgress> savePhraseProgress(PracticeProgress progress) =>
      _saveProgress(
        _phraseProgress,
        SyncEntityType.phraseProgress,
        LocalCollection.phraseProgress,
        progress,
      );

  @override
  Future<List<PracticeProgress>> listIrregularProgress() async =>
      List.unmodifiable(_irregularProgress);

  @override
  Future<PracticeProgress> saveIrregularProgress(PracticeProgress progress) =>
      _saveProgress(
        _irregularProgress,
        SyncEntityType.irregularProgress,
        LocalCollection.irregularProgress,
        progress,
      );

  @override
  Future<List<PracticeProgress>> listGrammarProgress() async =>
      List.unmodifiable(_grammarProgress);

  @override
  Future<PracticeProgress> saveGrammarProgress(PracticeProgress progress) =>
      _saveProgress(
        _grammarProgress,
        SyncEntityType.grammarProgress,
        LocalCollection.grammarProgress,
        progress,
      );

  /// Stores [progress] in [rows] (one row per item id), stamps it and queues
  /// it for sync under [entityType].
  Future<PracticeProgress> _saveProgress(
    List<PracticeProgress> rows,
    String entityType,
    String collection,
    PracticeProgress progress,
  ) async {
    final now = _nowIso();
    final saved = progress.copyWith(updatedAt: now);
    final idx = rows.indexWhere((p) => p.itemId == saved.itemId);
    if (idx != -1) {
      rows[idx] = saved;
    } else {
      rows.add(saved);
    }
    final comp = _composite(entityType, saved.itemId);
    _entityUpdatedAt[comp] = now;
    _tombstones.remove(comp);
    _saveRowsIncremental(
      collection,
      [saved.toJson()],
      entityUpdatedAt: {comp: now},
      tombstoneRemovals: {comp},
    );
    _notifyMutation();
    return saved;
  }

  /// Max review logs kept per card (oldest dropped first).
  static const _kReviewLogsPerCard = 100;

  /// Replaces a card's review state, marks it for cloud sync and saves.
  StudyCard? _setCardReview(
    int cardId,
    StudyCard Function(StudyCard card) change,
  ) {
    final idx = _cards.indexWhere((c) => c.id == cardId);
    if (idx == -1) return null;
    final updated = change(_cards[idx]);
    _cards[idx] = updated;
    final key = _ensureEntityKey(
      SyncEntityType.studyCard,
      cardId,
      fallback: _newSyncKey('sc'),
    );
    final comp = _composite(SyncEntityType.studyCard, key);
    _entityUpdatedAt[comp] = _nowIso();
    _saveRowsIncremental(
      LocalCollection.cards,
      [updated.toJson()],
      entityKeys: {'${SyncEntityType.studyCard}:$cardId': key},
      entityUpdatedAt: {comp: _entityUpdatedAt[comp]!},
    );
    _notifyMutation();
    return updated;
  }

  @override
  Future<StudyCard?> saveCardReview(
    int cardId, {
    required CardSchedule schedule,
    required CardReviewLog log,
  }) async => _setCardReview(cardId, (card) {
    final logs = [...card.reviewLogs, log];
    final start = logs.length > _kReviewLogsPerCard
        ? logs.length - _kReviewLogsPerCard
        : 0;
    return card.copyWith(srs: schedule, reviewLogs: logs.sublist(start));
  });

  @override
  Future<StudyCard?> undoCardReview(
    int cardId, {
    required CardSchedule? previous,
    required String logId,
  }) async => _setCardReview(
    cardId,
    (card) => card.copyWith(
      srs: previous,
      clearSrs: previous == null,
      reviewLogs: [
        for (final l in card.reviewLogs)
          if (l.id != logId) l,
      ],
    ),
  );

  @override
  Future<StudyCard?> resetCardSchedule(int cardId) async =>
      _setCardReview(cardId, (card) => card.copyWith(clearSrs: true));

  @override
  Future<int> applyCardSchedules(Map<int, CardSchedule> schedules) async {
    var changed = 0;
    for (final entry in schedules.entries) {
      final idx = _cards.indexWhere((c) => c.id == entry.key);
      if (idx == -1) continue;
      _cards[idx] = _cards[idx].copyWith(srs: entry.value);
      final key = _ensureEntityKey(
        SyncEntityType.studyCard,
        entry.key,
        fallback: _newSyncKey('sc'),
      );
      _entityUpdatedAt[_composite(SyncEntityType.studyCard, key)] = _nowIso();
      changed++;
    }
    if (changed > 0) {
      _saveAll();
      _notifyMutation();
    }
    return changed;
  }

  @override
  Future<List<int>> listPendingAnkiDeletions() async =>
      List.unmodifiable(_ankiDeletions);

  @override
  Future<void> clearPendingAnkiDeletions(Iterable<int> noteIds) async {
    final ids = noteIds.toSet();
    _ankiDeletions.removeWhere(ids.contains);
    _saveAll();
  }

  @override
  Future<StudyCard?> setStudyCardAnkiState(
    int id, {
    int? noteId,
    bool clearNoteId = false,
    required String status,
  }) async {
    final idx = _cards.indexWhere((c) => c.id == id);
    if (idx == -1) return null;
    final updated = _cards[idx].copyWith(
      ankiNoteId: noteId,
      clearAnkiNoteId: clearNoteId,
      ankiSyncStatus: status,
    );
    _cards[idx] = updated;
    _saveAll();
    return updated;
  }

  @override
  Future<int> markAllSyncedCardsDirty() async {
    var count = 0;
    for (var i = 0; i < _cards.length; i++) {
      final card = _cards[i];
      if (card.ankiSyncStatus == 'synced') {
        _cards[i] = card.copyWith(ankiSyncStatus: 'dirty');
        count++;
      }
    }
    _saveAll();
    return count;
  }

  @override
  Future<SyncLocalState> exportSyncState() async {
    final devId = _ensureDeviceId();
    final items = <SyncItemRecord>[];

    final settingsTs =
        _entityUpdatedAt[_composite(SyncEntityType.settings, 'default')];
    if (settingsTs != null && settingsTs.isNotEmpty) {
      items.add(
        SyncItemRecord(
          entityType: SyncEntityType.settings,
          syncKey: 'default',
          clientUpdatedAt: settingsTs,
          deleted: false,
          payload: _settings.toSyncJson(),
          deviceId: devId,
        ),
      );
    }

    for (final s in _sessions) {
      final key = _ensureEntityKey(SyncEntityType.chatSession, s.id);
      final comp = _composite(SyncEntityType.chatSession, key);
      final ts = _entityUpdatedAt[comp] ??= s.updatedAt;
      items.add(
        SyncItemRecord(
          entityType: SyncEntityType.chatSession,
          syncKey: key,
          clientUpdatedAt: ts,
          deleted: false,
          payload: s.toJson(),
          deviceId: devId,
        ),
      );
    }

    for (final m in _messages) {
      final key = _ensureEntityKey(SyncEntityType.chatMessage, m.id);
      final comp = _composite(SyncEntityType.chatMessage, key);
      final ts = _entityUpdatedAt[comp] ??= m.createdAt;
      final sessionKey = _ensureEntityKey(
        SyncEntityType.chatSession,
        m.sessionId,
      );
      items.add(
        SyncItemRecord(
          entityType: SyncEntityType.chatMessage,
          syncKey: key,
          clientUpdatedAt: ts,
          deleted: false,
          payload: {...m.toJson(), 'sessionSyncKey': sessionKey},
          deviceId: devId,
        ),
      );
    }

    for (final r in _translations) {
      final key = _ensureEntityKey(SyncEntityType.translation, r.id);
      final comp = _composite(SyncEntityType.translation, key);
      final ts = _entityUpdatedAt[comp] ??= r.createdAt;
      items.add(
        SyncItemRecord(
          entityType: SyncEntityType.translation,
          syncKey: key,
          clientUpdatedAt: ts,
          deleted: false,
          payload: r.toJson(),
          deviceId: devId,
        ),
      );
    }

    for (final w in _words) {
      final key = _vocabSyncKey(w.word);
      _entityKeys['${SyncEntityType.vocab}:${w.id}'] = key;
      final comp = _composite(SyncEntityType.vocab, key);
      final ts = _entityUpdatedAt[comp] ??=
          (w.lastReviewedAt ?? '1970-01-01T00:00:00.000Z');
      items.add(
        SyncItemRecord(
          entityType: SyncEntityType.vocab,
          syncKey: key,
          clientUpdatedAt: ts,
          deleted: false,
          payload: w.toJson(),
          deviceId: devId,
        ),
      );
    }

    for (final c in _cards) {
      final key = _ensureEntityKey(SyncEntityType.studyCard, c.id);
      final comp = _composite(SyncEntityType.studyCard, key);
      final ts = _entityUpdatedAt[comp] ??= c.updatedAt;
      final payload = c.toJson()
        ..remove('ankiNoteId')
        ..remove('ankiSyncStatus');
      items.add(
        SyncItemRecord(
          entityType: SyncEntityType.studyCard,
          syncKey: key,
          clientUpdatedAt: ts,
          deleted: false,
          payload: payload,
          deviceId: devId,
        ),
      );
    }

    for (final (type, rows) in [
      (SyncEntityType.confusableProgress, _confusableProgress),
      (SyncEntityType.phraseProgress, _phraseProgress),
      (SyncEntityType.irregularProgress, _irregularProgress),
      (SyncEntityType.grammarProgress, _grammarProgress),
    ]) {
      for (final p in rows) {
        final comp = _composite(type, p.itemId);
        final ts = _entityUpdatedAt[comp] ??= p.updatedAt;
        items.add(
          SyncItemRecord(
            entityType: type,
            syncKey: p.itemId,
            clientUpdatedAt: ts,
            deleted: false,
            payload: p.toJson(),
            deviceId: devId,
          ),
        );
      }
    }

    for (final w in _maimemoSticking) {
      final comp = _composite(SyncEntityType.maimemoSticking, w.vocId);
      final ts = _entityUpdatedAt[comp] ??=
          (w.fetchedAt ?? '1970-01-01T00:00:00.000Z');
      items.add(
        SyncItemRecord(
          entityType: SyncEntityType.maimemoSticking,
          syncKey: w.vocId,
          clientUpdatedAt: ts,
          deleted: false,
          payload: w.toJson(),
          deviceId: devId,
        ),
      );
    }

    for (final vocId in _maimemoParked) {
      final comp = _composite(SyncEntityType.maimemoParked, vocId);
      // Parked before sync existed: no timestamp yet, epoch pushes it once.
      final ts = _entityUpdatedAt[comp] ??= '1970-01-01T00:00:00.000Z';
      items.add(
        SyncItemRecord(
          entityType: SyncEntityType.maimemoParked,
          syncKey: vocId,
          clientUpdatedAt: ts,
          deleted: false,
          payload: {'vocId': vocId},
          deviceId: devId,
        ),
      );
    }

    for (final s in _maimemoSessions) {
      final comp = _composite(SyncEntityType.maimemoSession, s.source);
      final ts = _entityUpdatedAt[comp] ??= s.updatedAt.isNotEmpty
          ? s.updatedAt
          : '1970-01-01T00:00:00.000Z';
      items.add(
        SyncItemRecord(
          entityType: SyncEntityType.maimemoSession,
          syncKey: s.source,
          clientUpdatedAt: ts,
          deleted: false,
          payload: s.toJson(),
          deviceId: devId,
        ),
      );
    }

    for (final (type, rows, toJson)
        in <
          (
            String,
            Iterable<AiWordInfo>,
            Map<String, dynamic> Function(AiWordInfo),
          )
        >[
          (
            SyncEntityType.wordAiEnrich,
            _aiEnrich.values,
            (i) => i.toEnrichJson(),
          ),
          (
            SyncEntityType.wordAiMnemonic,
            _aiMnemonic.values,
            (i) => i.toMnemonicJson(),
          ),
          (
            SyncEntityType.wordAiSupplement,
            _aiSupplement.values,
            (i) => i.toSupplementJson(),
          ),
        ]) {
      for (final info in rows) {
        final comp = _composite(type, info.word);
        final ts = _entityUpdatedAt[comp] ??= info.updatedAt.isNotEmpty
            ? info.updatedAt
            : '1970-01-01T00:00:00.000Z';
        items.add(
          SyncItemRecord(
            entityType: type,
            syncKey: info.word,
            clientUpdatedAt: ts,
            deleted: false,
            payload: toJson(info),
            deviceId: devId,
          ),
        );
      }
    }

    for (final entry in _tombstones.entries) {
      final sep = entry.key.indexOf('|');
      if (sep <= 0) continue;
      final type = entry.key.substring(0, sep);
      final key = entry.key.substring(sep + 1);
      items.add(
        SyncItemRecord(
          entityType: type,
          syncKey: key,
          clientUpdatedAt: entry.value,
          deleted: true,
          payload: const {},
          deviceId: devId,
        ),
      );
    }

    return SyncLocalState(
      deviceId: devId,
      lastRemoteCursor: _lastRemoteCursor,
      syncedVersions: Map.unmodifiable(_syncedVersions),
      items: items,
    );
  }

  @override
  Future<SyncApplyResult> applyRemoteSyncItems(
    List<SyncItemRecord> items, {
    String? newCursor,
    required bool syncSettings,
  }) async {
    var pulled = 0;
    var deleted = 0;
    var settingsUpdated = false;

    final byType = <String, List<SyncItemRecord>>{};
    for (final item in items) {
      byType.putIfAbsent(item.entityType, () => []).add(item);
    }

    for (final type in SyncEntityType.ordered) {
      final group = byType[type];
      if (group == null || group.isEmpty) continue;
      for (final item in group) {
        final comp = item.compositeKey;
        var localTs = _entityUpdatedAt[comp] ?? _tombstones[comp];

        if (type == SyncEntityType.vocab && localTs == null) {
          final normWord = (item.payload['word'] as String? ?? '')
              .trim()
              .toLowerCase();
          final existingIdx = _words.indexWhere(
            (w) => w.word.trim().toLowerCase() == normWord,
          );
          if (existingIdx != -1) {
            final existing = _words[existingIdx];
            localTs = existing.lastReviewedAt ?? '1970-01-01T00:00:00.000Z';
          }
        }
        // Snapshots saved before they were synced have no entity timestamp;
        // use their own updatedAt so an older remote copy cannot clobber a
        // newer local round on the first sync after upgrading.
        if (type == SyncEntityType.maimemoSession && localTs == null) {
          for (final s in _maimemoSessions) {
            if (s.source == item.syncKey && s.updatedAt.isNotEmpty) {
              localTs = s.updatedAt;
              break;
            }
          }
        }

        if (!_isRemoteNewer(item.clientUpdatedAt, localTs)) {
          // Local settings won, but keys this device lacks still come from
          // the cloud copy (see AppSettings.fillSecretsFrom).
          if (type == SyncEntityType.settings &&
              syncSettings &&
              !item.deleted) {
            final filled = _settings.fillSecretsFrom(
              AppSettings.fromJson(item.payload),
            );
            if (jsonEncode(filled.toJson()) != jsonEncode(_settings.toJson())) {
              _settings = filled;
              settingsUpdated = true;
            }
          }
          _syncedVersions[comp] = item.clientUpdatedAt;
          continue;
        }

        if (item.deleted) {
          if (_applyRemoteDelete(type, item.syncKey, item.clientUpdatedAt)) {
            deleted++;
          }
          _syncedVersions[comp] = item.clientUpdatedAt;
          continue;
        }

        switch (type) {
          case SyncEntityType.settings:
            if (syncSettings) {
              _settings = _settings.mergeFromSyncJson(item.payload);
              _entityUpdatedAt[comp] = item.clientUpdatedAt;
              settingsUpdated = true;
              pulled++;
            }
          case SyncEntityType.chatSession:
            final remote = ChatSession.fromJson(item.payload);
            var localId = _findLocalIdBySyncKey(type, item.syncKey);
            if (localId == null) {
              localId = _nextId++;
              _entityKeys['$type:$localId'] = item.syncKey;
            }
            final merged = ChatSession(
              id: localId,
              title: remote.title,
              scenario: remote.scenario,
              groupName: remote.groupName,
              systemPrompt: remote.systemPrompt,
              createdAt: remote.createdAt,
              updatedAt: remote.updatedAt,
            );
            final idx = _sessions.indexWhere((s) => s.id == localId);
            if (idx != -1) {
              _sessions[idx] = merged;
            } else {
              _sessions.insert(0, merged);
            }
            _entityUpdatedAt[comp] = item.clientUpdatedAt;
            _tombstones.remove(comp);
            pulled++;
          case SyncEntityType.chatMessage:
            final sessionSyncKey =
                item.payload['sessionSyncKey'] as String? ?? '';
            final sessionId = sessionSyncKey.isNotEmpty
                ? _findLocalIdBySyncKey(
                    SyncEntityType.chatSession,
                    sessionSyncKey,
                  )
                : null;
            if (sessionId == null) {
              continue;
            }
            final remote = ChatMessage.fromJson(item.payload);
            var localId = _findLocalIdBySyncKey(type, item.syncKey);
            if (localId == null) {
              localId = _nextId++;
              _entityKeys['$type:$localId'] = item.syncKey;
            }
            final merged = ChatMessage(
              id: localId,
              sessionId: sessionId,
              role: remote.role,
              content: remote.content,
              feedback: remote.feedback,
              issues: remote.issues,
              createdAt: remote.createdAt,
            );
            final idx = _messages.indexWhere((m) => m.id == localId);
            if (idx != -1) {
              _messages[idx] = merged;
            } else {
              _messages.add(merged);
            }
            _entityUpdatedAt[comp] = item.clientUpdatedAt;
            _tombstones.remove(comp);
            pulled++;
          case SyncEntityType.translation:
            final remote = TranslationRecord.fromJson(item.payload);
            var localId = _findLocalIdBySyncKey(type, item.syncKey);
            if (localId == null) {
              localId = _nextId++;
              _entityKeys['$type:$localId'] = item.syncKey;
            }
            final merged = TranslationRecord(
              id: localId,
              direction: remote.direction,
              sourceText: remote.sourceText,
              userTranslation: remote.userTranslation,
              referenceTranslation: remote.referenceTranslation,
              correctedText: remote.correctedText,
              feedback: remote.feedback,
              issues: remote.issues,
              isFavorite: remote.isFavorite,
              createdAt: remote.createdAt,
            );
            final idx = _translations.indexWhere((r) => r.id == localId);
            if (idx != -1) {
              _translations[idx] = merged;
            } else {
              _translations.insert(0, merged);
            }
            _entityUpdatedAt[comp] = item.clientUpdatedAt;
            _tombstones.remove(comp);
            pulled++;
          case SyncEntityType.vocab:
            final remote = VocabWord.fromJson(item.payload);
            final normWord = remote.word.trim().toLowerCase();
            final idx = _words.indexWhere(
              (w) => w.word.trim().toLowerCase() == normWord,
            );
            final localId = idx != -1 ? _words[idx].id : _nextId++;
            _entityKeys['$type:$localId'] = item.syncKey;
            final merged = VocabWord(
              id: localId,
              word: remote.word,
              phonetic: remote.phonetic,
              partOfSpeech: remote.partOfSpeech,
              meaningZh: remote.meaningZh,
              exampleEn: remote.exampleEn,
              exampleZh: remote.exampleZh,
              familiarity: remote.familiarity,
              easeFactor: remote.easeFactor,
              intervalDays: remote.intervalDays,
              repetitions: remote.repetitions,
              lapseCount: remote.lapseCount,
              nextReviewAt: remote.nextReviewAt,
              lastReviewedAt: remote.lastReviewedAt,
            );
            if (idx != -1) {
              _words[idx] = merged;
            } else {
              _words.insert(0, merged);
            }
            _entityUpdatedAt[comp] = item.clientUpdatedAt;
            _tombstones.remove(comp);
            pulled++;
          case SyncEntityType.studyCard:
            final remote = StudyCard.fromJson(item.payload);
            var localId = _findLocalIdBySyncKey(type, item.syncKey);
            final existingIdx = localId != null
                ? _cards.indexWhere((c) => c.id == localId)
                : -1;
            final existing = existingIdx != -1 ? _cards[existingIdx] : null;
            if (localId == null) {
              localId = _nextId++;
              _entityKeys['$type:$localId'] = item.syncKey;
            }
            // A review on another device only changes the FSRS state, so the
            // Anki note is re-uploaded only when the content itself changed.
            final contentChanged =
                existing == null || !_sameCardContent(existing, remote);
            final merged = StudyCard(
              id: localId,
              source: remote.source,
              sourceLabel: remote.sourceLabel,
              category: remote.category,
              front: remote.front,
              back: remote.back,
              typingAnswer: remote.typingAnswer,
              originalText: remote.originalText,
              suggestionText: remote.suggestionText,
              tags: remote.tags,
              ankiNoteId: existing?.ankiNoteId,
              ankiSyncStatus: existing == null
                  ? 'pending'
                  : (existing.ankiNoteId != null && contentChanged
                        ? 'dirty'
                        : existing.ankiSyncStatus),
              createdAt: remote.createdAt,
              updatedAt: remote.updatedAt,
              // An older client may still send `word` for a Chinese or
              // multi-word front; demote it on the way in.
              kind: normalizeCardKind(remote.kind, remote.front),
              originApp: remote.originApp,
              originTitle: remote.originTitle,
              originContext: remote.originContext,
              originUrl: remote.originUrl,
              suspended: remote.suspended,
              srs: remote.srs,
              reviewLogs: _mergeReviewLogs(
                existing?.reviewLogs,
                remote.reviewLogs,
              ),
            );
            if (existingIdx != -1) {
              _cards[existingIdx] = merged;
            } else {
              _cards.insert(0, merged);
            }
            _entityUpdatedAt[comp] = item.clientUpdatedAt;
            _tombstones.remove(comp);
            pulled++;
          case SyncEntityType.confusableProgress:
          case SyncEntityType.phraseProgress:
          case SyncEntityType.irregularProgress:
          case SyncEntityType.grammarProgress:
            // Progress only: the newer copy wins as a whole (see _isRemoteNewer).
            final remote = PracticeProgress.fromJson(item.payload);
            final rows = switch (type) {
              SyncEntityType.phraseProgress => _phraseProgress,
              SyncEntityType.irregularProgress => _irregularProgress,
              SyncEntityType.grammarProgress => _grammarProgress,
              _ => _confusableProgress,
            };
            final idx = rows.indexWhere((p) => p.itemId == remote.itemId);
            if (idx != -1) {
              rows[idx] = remote;
            } else {
              rows.add(remote);
            }
            _entityUpdatedAt[comp] = item.clientUpdatedAt;
            _tombstones.remove(comp);
            pulled++;
          case SyncEntityType.maimemoSticking:
            final payload = {...item.payload};
            if ((payload['vocId']?.toString() ?? '').isEmpty) {
              payload['vocId'] = item.syncKey;
            }
            final remote = MaiMemoStudyRecord.fromJson(payload);
            final idx = _maimemoSticking.indexWhere(
              (w) => w.vocId == remote.vocId,
            );
            if (idx != -1) {
              _maimemoSticking[idx] = remote;
            } else {
              _maimemoSticking.add(remote);
            }
            _entityUpdatedAt[comp] = item.clientUpdatedAt;
            _tombstones.remove(comp);
            pulled++;
          case SyncEntityType.maimemoParked:
            _maimemoParked.add(item.syncKey);
            _entityUpdatedAt[comp] = item.clientUpdatedAt;
            _tombstones.remove(comp);
            pulled++;
          case SyncEntityType.maimemoSession:
            final source = (item.payload['source'] ?? item.syncKey)
                .toString()
                .trim();
            if (source.isEmpty) continue;
            final remote = MaiMemoSessionSnapshot.fromJson({
              ...item.payload,
              'source': source,
            });
            final idx = _maimemoSessions.indexWhere((s) => s.source == source);
            if (idx != -1) {
              _maimemoSessions[idx] = remote;
            } else {
              _maimemoSessions.add(remote);
            }
            _entityUpdatedAt[comp] = item.clientUpdatedAt;
            _tombstones.remove(comp);
            pulled++;
          case SyncEntityType.wordAiEnrich:
            final payload = {...item.payload};
            if ((payload['word']?.toString() ?? '').isEmpty) {
              payload['word'] = item.syncKey;
            }
            payload['id'] = item.syncKey;
            final remote = AiWordInfo.fromJson(payload);
            if (remote.word.isNotEmpty) {
              _aiEnrich[remote.word] = AiWordInfo(
                word: remote.word,
                enrich: remote.enrich,
                updatedAt: remote.updatedAt.isNotEmpty
                    ? remote.updatedAt
                    : item.clientUpdatedAt,
                enrichAttemptedAt: remote.enrichAttemptedAt,
              );
              _entityUpdatedAt[comp] = item.clientUpdatedAt;
              _tombstones.remove(comp);
              pulled++;
            }
          case SyncEntityType.wordAiMnemonic:
            final payload = {...item.payload};
            if ((payload['word']?.toString() ?? '').isEmpty) {
              payload['word'] = item.syncKey;
            }
            payload['id'] = item.syncKey;
            final remote = AiWordInfo.fromJson(payload);
            if (remote.word.isNotEmpty) {
              _aiMnemonic[remote.word] = AiWordInfo(
                word: remote.word,
                mnemonics: remote.mnemonics,
                mnemonicsManual: remote.mnemonicsManual,
                updatedAt: remote.updatedAt.isNotEmpty
                    ? remote.updatedAt
                    : item.clientUpdatedAt,
                mnemonicAttemptedAt: remote.mnemonicAttemptedAt,
              );
              _entityUpdatedAt[comp] = item.clientUpdatedAt;
              _tombstones.remove(comp);
              pulled++;
            }
          case SyncEntityType.wordAiSupplement:
            final payload = {...item.payload};
            if ((payload['word']?.toString() ?? '').isEmpty) {
              payload['word'] = item.syncKey;
            }
            payload['id'] = item.syncKey;
            final remote = AiWordInfo.fromJson(payload);
            if (remote.word.isNotEmpty) {
              _aiSupplement[remote.word] = AiWordInfo(
                word: remote.word,
                supplements: remote.supplements,
                updatedAt: remote.updatedAt.isNotEmpty
                    ? remote.updatedAt
                    : item.clientUpdatedAt,
              );
              _entityUpdatedAt[comp] = item.clientUpdatedAt;
              _tombstones.remove(comp);
              pulled++;
            }
          case SyncEntityType.wordAiInfo:
            // Legacy combined entity from older clients: split into the
            // three separate collections without clobbering newer per-kind
            // local records.
            final payload = {...item.payload};
            if ((payload['word']?.toString() ?? '').isEmpty) {
              payload['word'] = item.syncKey;
            }
            payload['id'] = item.syncKey;
            final remote = AiWordInfo.fromJson(payload);
            final key = remote.word;
            if (key.isNotEmpty) {
              var appliedAny = false;
              String? localTs(String type) {
                final c = _composite(type, key);
                return _entityUpdatedAt[c] ?? _tombstones[c];
              }

              if (remote.enrich.isNotEmpty &&
                  _isRemoteNewer(
                    item.clientUpdatedAt,
                    localTs(SyncEntityType.wordAiEnrich),
                  )) {
                _aiEnrich[key] = AiWordInfo(
                  word: key,
                  enrich: remote.enrich,
                  updatedAt: remote.updatedAt,
                  enrichAttemptedAt: remote.enrichAttemptedAt,
                );
                final c = _composite(SyncEntityType.wordAiEnrich, key);
                _entityUpdatedAt[c] = item.clientUpdatedAt;
                _tombstones.remove(c);
                appliedAny = true;
              }
              if ((remote.mnemonics.isNotEmpty || remote.mnemonicsManual) &&
                  _isRemoteNewer(
                    item.clientUpdatedAt,
                    localTs(SyncEntityType.wordAiMnemonic),
                  )) {
                _aiMnemonic[key] = AiWordInfo(
                  word: key,
                  mnemonics: remote.mnemonics,
                  mnemonicsManual: remote.mnemonicsManual,
                  updatedAt: remote.updatedAt,
                  mnemonicAttemptedAt: remote.mnemonicAttemptedAt,
                );
                final c = _composite(SyncEntityType.wordAiMnemonic, key);
                _entityUpdatedAt[c] = item.clientUpdatedAt;
                _tombstones.remove(c);
                appliedAny = true;
              }
              if (remote.supplements.isNotEmpty &&
                  _isRemoteNewer(
                    item.clientUpdatedAt,
                    localTs(SyncEntityType.wordAiSupplement),
                  )) {
                _aiSupplement[key] = AiWordInfo(
                  word: key,
                  supplements: remote.supplements,
                  updatedAt: remote.updatedAt,
                );
                final c = _composite(SyncEntityType.wordAiSupplement, key);
                _entityUpdatedAt[c] = item.clientUpdatedAt;
                _tombstones.remove(c);
                appliedAny = true;
              }
              if (appliedAny) {
                _entityUpdatedAt[comp] = item.clientUpdatedAt;
                _tombstones.remove(comp);
                pulled++;
              }
            }
        }
        _syncedVersions[comp] = item.clientUpdatedAt;
      }
    }

    if (newCursor != null && newCursor.isNotEmpty) {
      _lastRemoteCursor = newCursor;
    }
    _saveAll();
    return SyncApplyResult(
      pulled: pulled,
      deleted: deleted,
      settingsUpdated: settingsUpdated,
    );
  }

  static bool _sameCardContent(StudyCard a, StudyCard b) =>
      a.source == b.source &&
      a.sourceLabel == b.sourceLabel &&
      a.category == b.category &&
      a.front == b.front &&
      a.back == b.back &&
      a.typingAnswer == b.typingAnswer &&
      a.originalText == b.originalText &&
      a.suggestionText == b.suggestionText &&
      a.tags.join('\u0001') == b.tags.join('\u0001');

  /// Union of both devices' review logs (by id), oldest first, capped.
  static List<CardReviewLog> _mergeReviewLogs(
    List<CardReviewLog>? local,
    List<CardReviewLog> remote,
  ) {
    if (local == null || local.isEmpty) return remote;
    final byId = <String, CardReviewLog>{
      for (final l in local) l.id: l,
      for (final l in remote) l.id: l,
    };
    final merged = byId.values.toList()
      ..sort((a, b) => a.reviewedAt.compareTo(b.reviewedAt));
    return merged.length > _kReviewLogsPerCard
        ? merged.sublist(merged.length - _kReviewLogsPerCard)
        : merged;
  }

  bool _applyRemoteDelete(String type, String syncKey, String deletedAt) {
    final comp = _composite(type, syncKey);
    _entityUpdatedAt.remove(comp);
    _tombstones[comp] = deletedAt;
    if (type == SyncEntityType.maimemoSticking) {
      final before = _maimemoSticking.length;
      _maimemoSticking.removeWhere((w) => w.vocId == syncKey);
      return _maimemoSticking.length < before;
    }
    if (type == SyncEntityType.maimemoParked) {
      return _maimemoParked.remove(syncKey);
    }
    if (type == SyncEntityType.maimemoSession) {
      final before = _maimemoSessions.length;
      _maimemoSessions.removeWhere((s) => s.source == syncKey);
      return _maimemoSessions.length < before;
    }
    if (type == SyncEntityType.wordAiEnrich) {
      return _aiEnrich.remove(normalizeAiWordKey(syncKey)) != null;
    }
    if (type == SyncEntityType.wordAiMnemonic) {
      return _aiMnemonic.remove(normalizeAiWordKey(syncKey)) != null;
    }
    if (type == SyncEntityType.wordAiSupplement) {
      return _aiSupplement.remove(normalizeAiWordKey(syncKey)) != null;
    }
    if (type == SyncEntityType.wordAiInfo) {
      final key = normalizeAiWordKey(syncKey);
      final a = _aiEnrich.remove(key) != null;
      final m = _aiMnemonic.remove(key) != null;
      final s = _aiSupplement.remove(key) != null;
      return a || m || s;
    }
    final localId = _findLocalIdBySyncKey(type, syncKey);
    if (localId == null) return false;
    _entityKeys.remove('$type:$localId');

    switch (type) {
      case SyncEntityType.chatSession:
        _sessions.removeWhere((s) => s.id == localId);
        for (final m in _messages.where((m) => m.sessionId == localId)) {
          final mKey = _entityKeys.remove(
            '${SyncEntityType.chatMessage}:${m.id}',
          );
          if (mKey != null && mKey.isNotEmpty) {
            final mComp = _composite(SyncEntityType.chatMessage, mKey);
            _entityUpdatedAt.remove(mComp);
            _tombstones[mComp] = deletedAt;
          }
        }
        _messages.removeWhere((m) => m.sessionId == localId);
        return true;
      case SyncEntityType.chatMessage:
        final before = _messages.length;
        _messages.removeWhere((m) => m.id == localId);
        return _messages.length < before;
      case SyncEntityType.translation:
        final before = _translations.length;
        _translations.removeWhere((r) => r.id == localId);
        return _translations.length < before;
      case SyncEntityType.vocab:
        final before = _words.length;
        _words.removeWhere((w) => w.id == localId);
        return _words.length < before;
      case SyncEntityType.studyCard:
        final before = _cards.length;
        _cards.removeWhere((c) => c.id == localId);
        return _cards.length < before;
      default:
        return false;
    }
  }

  @override
  Future<void> markSyncResult({
    String? cursor,
    Map<String, String>? pushedVersions,
  }) async {
    if (cursor != null && cursor.isNotEmpty) {
      _lastRemoteCursor = cursor;
    }
    if (pushedVersions != null && pushedVersions.isNotEmpty) {
      _syncedVersions.addAll(pushedVersions);
    }
    _saveAll();
  }

  @override
  Future<void> resetSyncState() async {
    _lastRemoteCursor = '';
    _syncedVersions.clear();
    _saveAll();
  }
}
