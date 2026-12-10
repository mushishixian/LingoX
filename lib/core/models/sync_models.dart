/// Entity type constants stored in PocketBase `sync_items.entity_type`.
abstract final class SyncEntityType {
  static const chatSession = 'chat_session';
  static const chatMessage = 'chat_message';
  static const translation = 'translation';
  static const vocab = 'vocab';
  static const studyCard = 'study_card';
  static const settings = 'settings';
  static const confusableProgress = 'confusable_progress';
  static const phraseProgress = 'phrase_progress';
  static const irregularProgress = 'irregular_progress';
  static const grammarProgress = 'grammar_progress';
  static const maimemoSticking = 'maimemo_sticking';

  /// One parked (triaged-out) sticking word; syncKey = vocId (or the
  /// spelling fallback key), payload {'vocId': syncKey}.
  static const maimemoParked = 'maimemo_parked';

  /// AI-generated word info (AI完善 categories + AI助记 mnemonics);
  /// syncKey = normalized word, payload = AiWordInfo.toJson().
  static const wordAiInfo = 'word_ai_info';

  static const ordered = <String>[
    settings,
    chatSession,
    chatMessage,
    translation,
    vocab,
    studyCard,
    confusableProgress,
    phraseProgress,
    irregularProgress,
    grammarProgress,
    maimemoSticking,
    maimemoParked,
    wordAiInfo,
  ];
}

/// Unified sync record exchanged between local repository and PocketBase.
class SyncItemRecord {
  final String entityType;
  final String syncKey;
  final String clientUpdatedAt;
  final bool deleted;
  final Map<String, dynamic> payload;
  final String deviceId;
  final String? remoteId;
  final String? remoteUpdated;

  const SyncItemRecord({
    required this.entityType,
    required this.syncKey,
    required this.clientUpdatedAt,
    this.deleted = false,
    required this.payload,
    this.deviceId = '',
    this.remoteId,
    this.remoteUpdated,
  });

  String get compositeKey => '$entityType|$syncKey';

  factory SyncItemRecord.fromPocketBase(Map<String, dynamic> json) {
    final rawPayload = json['payload'];
    final payload = rawPayload is Map<String, dynamic>
        ? rawPayload
        : (rawPayload is Map
              ? rawPayload.map((k, v) => MapEntry(k.toString(), v))
              : <String, dynamic>{});
    return SyncItemRecord(
      entityType: json['entity_type'] as String? ?? '',
      syncKey: json['sync_key'] as String? ?? '',
      clientUpdatedAt: json['client_updated_at'] as String? ?? '',
      deleted: json['deleted'] == true,
      payload: payload,
      deviceId: json['device_id'] as String? ?? '',
      remoteId: json['id'] as String?,
      remoteUpdated: json['updated'] as String?,
    );
  }
}

/// Snapshot of local syncable items and incremental sync metadata.
class SyncLocalState {
  final String deviceId;
  final String lastRemoteCursor;
  final Map<String, String> syncedVersions;
  final List<SyncItemRecord> items;

  const SyncLocalState({
    required this.deviceId,
    required this.lastRemoteCursor,
    required this.syncedVersions,
    required this.items,
  });
}

/// Summary of remote changes applied to the local repository.
class SyncApplyResult {
  final int pulled;
  final int deleted;
  final bool settingsUpdated;

  const SyncApplyResult({
    this.pulled = 0,
    this.deleted = 0,
    this.settingsUpdated = false,
  });

  bool get hasChanges => pulled > 0 || deleted > 0 || settingsUpdated;
}
