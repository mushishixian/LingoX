import 'dart:convert';
import 'dart:math';

import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/storage/kv_store.dart';

/// Abstract storage repository backed by Rust + SQLite in production.
abstract class LingoRepository {
  Future<void> init();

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
  });
  Future<StudyCard> updateStudyCard(StudyCard card);
  Future<void> deleteStudyCard(int id, {bool deleteInAnki = true});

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
}

/// In-memory fallback repository so the UI runs out-of-the-box before
/// `flutter_rust_bridge_codegen generate` is executed.
class LocalFallbackRepository implements LingoRepository {
  static const _kSettingsKey = 'lingox_settings_v1';
  static const _kSessionsKey = 'lingox_sessions_v1';
  static const _kMessagesKey = 'lingox_messages_v1';
  static const _kTranslationsKey = 'lingox_translations_v1';
  static const _kVocabKey = 'lingox_vocab_v1';
  static const _kCardsKey = 'lingox_cards_v1';
  static const _kNextIdKey = 'lingox_next_id_v1';
  static const _kAnkiDeletionsKey = 'lingox_anki_deletions_v1';

  /// Default instance: state is persisted through the kv store (~/.lingox).
  LocalFallbackRepository() : _persist = true;

  /// Keeps all state in memory only. Never reads or writes ~/.lingox.
  LocalFallbackRepository.inMemory() : _persist = false;

  final bool _persist;

  String? _readKv(String key) => _persist ? readKv(key) : null;

  void _writeKv(String key, String value) {
    if (_persist) writeKv(key, value);
  }

  int _nextId = 100;
  final List<ChatSession> _sessions = [];
  final List<ChatMessage> _messages = [];
  final List<TranslationRecord> _translations = [];
  final List<VocabWord> _words = [];
  final List<StudyCard> _cards = [];
  final Set<int> _reviewedTodayIds = {};
  final List<int> _ankiDeletions = [];
  AppSettings _settings = const AppSettings();

  void _saveAll() {
    _writeKv(_kNextIdKey, _nextId.toString());
    _writeKv(_kSettingsKey, jsonEncode(_settings.toJson()));
    _writeKv(
      _kSessionsKey,
      jsonEncode([for (final s in _sessions) s.toJson()]),
    );
    _writeKv(
      _kMessagesKey,
      jsonEncode([for (final m in _messages) m.toJson()]),
    );
    _writeKv(
      _kTranslationsKey,
      jsonEncode([for (final r in _translations) r.toJson()]),
    );
    _writeKv(_kVocabKey, jsonEncode([for (final w in _words) w.toJson()]));
    _writeKv(_kCardsKey, jsonEncode([for (final c in _cards) c.toJson()]));
    _writeKv(_kAnkiDeletionsKey, jsonEncode(_ankiDeletions));
  }

  @override
  Future<void> init() async {
    final savedNextId = int.tryParse(_readKv(_kNextIdKey) ?? '');
    if (savedNextId != null && savedNextId > _nextId) {
      _nextId = savedNextId;
    }

    final rawSettings = _readKv(_kSettingsKey);
    if (rawSettings != null && rawSettings.isNotEmpty) {
      try {
        _settings = AppSettings.fromJson(
          jsonDecode(rawSettings) as Map<String, dynamic>,
        );
      } catch (_) {}
    }

    final rawSessions = _readKv(_kSessionsKey);
    if (rawSessions != null && rawSessions.isNotEmpty) {
      try {
        final list = jsonDecode(rawSessions) as List;
        _sessions
          ..clear()
          ..addAll(
            list.map((e) => ChatSession.fromJson(e as Map<String, dynamic>)),
          );
      } catch (_) {}
    }

    final rawMessages = _readKv(_kMessagesKey);
    if (rawMessages != null && rawMessages.isNotEmpty) {
      try {
        final list = jsonDecode(rawMessages) as List;
        _messages
          ..clear()
          ..addAll(
            list.map((e) => ChatMessage.fromJson(e as Map<String, dynamic>)),
          );
      } catch (_) {}
    }

    final rawTranslations = _readKv(_kTranslationsKey);
    if (rawTranslations != null && rawTranslations.isNotEmpty) {
      try {
        final list = jsonDecode(rawTranslations) as List;
        _translations
          ..clear()
          ..addAll(
            list.map(
              (e) => TranslationRecord.fromJson(e as Map<String, dynamic>),
            ),
          );
      } catch (_) {}
    }

    final rawVocab = _readKv(_kVocabKey);
    if (rawVocab != null && rawVocab.isNotEmpty) {
      try {
        final list = jsonDecode(rawVocab) as List;
        _words
          ..clear()
          ..addAll(
            list.map((e) => VocabWord.fromJson(e as Map<String, dynamic>)),
          );
      } catch (_) {}
    }

    final rawCards = _readKv(_kCardsKey);
    if (rawCards != null && rawCards.isNotEmpty) {
      try {
        final list = jsonDecode(rawCards) as List;
        _cards
          ..clear()
          ..addAll(
            list.map((e) => StudyCard.fromJson(e as Map<String, dynamic>)),
          );
      } catch (_) {}
    }

    final rawAnkiDeletions = _readKv(_kAnkiDeletionsKey);
    if (rawAnkiDeletions != null && rawAnkiDeletions.isNotEmpty) {
      try {
        final list = jsonDecode(rawAnkiDeletions) as List;
        _ankiDeletions
          ..clear()
          ..addAll(list.map((e) => (e as num).toInt()));
      } catch (_) {}
    }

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
    _saveAll();
    return session;
  }

  @override
  Future<ChatSession> updateChatSession(ChatSession session) async {
    final idx = _sessions.indexWhere((s) => s.id == session.id);
    final updated = session.copyWith(
      updatedAt: DateTime.now().toUtc().toIso8601String(),
    );
    if (idx != -1) {
      _sessions[idx] = updated;
    } else {
      _sessions.insert(0, updated);
    }
    _saveAll();
    return updated;
  }

  @override
  Future<List<ChatSession>> listChatSessions() async =>
      List.unmodifiable(_sessions);

  @override
  Future<void> deleteChatSession(int sessionId) async {
    _sessions.removeWhere((s) => s.id == sessionId);
    _messages.removeWhere((m) => m.sessionId == sessionId);
    _saveAll();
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
    _saveAll();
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
    _saveAll();
    return record;
  }

  @override
  Future<List<TranslationRecord>> listTranslationRecords() async =>
      List.unmodifiable(_translations);

  @override
  Future<bool> toggleFavoriteTranslation(int id) async {
    final index = _translations.indexWhere((r) => r.id == id);
    if (index == -1) return false;
    final next = !_translations[index].isFavorite;
    _translations[index] = _translations[index].copyWith(isFavorite: next);
    _saveAll();
    return next;
  }

  @override
  Future<void> deleteTranslationRecord(int id) async {
    _translations.removeWhere((r) => r.id == id);
    _saveAll();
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
    _saveAll();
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
    _saveAll();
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
    _settings = settings;
    _saveAll();
    return _settings;
  }

  @override
  Future<List<StudyCard>> listStudyCards() async => List.unmodifiable(_cards);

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
  }) async {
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
    );
    _cards.insert(0, card);
    _saveAll();
    return card;
  }

  @override
  Future<StudyCard> updateStudyCard(StudyCard card) async {
    final idx = _cards.indexWhere((c) => c.id == card.id);
    final now = DateTime.now().toUtc().toIso8601String();
    final nextStatus =
        card.ankiNoteId != null && card.ankiSyncStatus == 'synced'
        ? 'dirty'
        : card.ankiSyncStatus;
    final updated = card.copyWith(ankiSyncStatus: nextStatus, updatedAt: now);
    if (idx != -1) {
      _cards[idx] = updated;
    } else {
      _cards.insert(0, updated);
    }
    _saveAll();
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
    _cards.removeWhere((c) => c.id == id);
    _saveAll();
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
}
