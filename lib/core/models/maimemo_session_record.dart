/// Persisted MaiMemo practice session (device-local; not cloud-synced):
/// the in-round queue and ratings, so an unfinished round can resume
/// after an app restart. The word list itself always comes fresh from
/// 墨墨； a snapshot is only resumed when its word set still matches the
/// freshly pulled list (and, for today's list, the same study day).
class MaiMemoSessionSnapshot {
  const MaiMemoSessionSnapshot({
    required this.source,
    required this.queueKeys,
    this.dayKey = '',
    this.latestRatings = const {},
    this.repeats = const {},
    this.finishedKeys = const [],
    this.total = 0,
    this.dictation = false,
    this.practiceMode = '',
    this.updatedAt = '',
  });

  /// 'today' or 'sticking' (the [MaiMemoWordSource] names).
  final String source;

  /// Study-day start (ISO) for today's list; '' for sticking.
  final String dayKey;

  /// Park keys (vocId or `spelling:<lower>`) still in the queue, in order.
  final List<String> queueKeys;

  /// Latest rating per park key, as 墨墨 response codes.
  final Map<String, String> latestRatings;

  /// Requeues already granted per park key.
  final Map<String, int> repeats;

  /// Park keys that left the round for good.
  final List<String> finishedKeys;

  /// Distinct words in the round when the snapshot was taken.
  final int total;

  final bool dictation;

  /// Practice mode code (`recall`/`dictation`/`zh2en` in the page's mode
  /// enum); '' on legacy snapshots, where [dictation] decides. [dictation]
  /// is still written (true for either spelling mode) so older builds
  /// resume a spelling round as 听写.
  final String practiceMode;

  /// Last save time (UTC, ISO-8601).
  final String updatedAt;

  String get id => source;

  Map<String, dynamic> toJson() => {
    'id': source,
    'source': source,
    'dayKey': dayKey,
    'queueKeys': queueKeys,
    'latestRatings': latestRatings,
    'repeats': repeats,
    'finishedKeys': finishedKeys,
    'total': total,
    'dictation': dictation,
    'practiceMode': practiceMode,
    'updatedAt': updatedAt,
  };

  factory MaiMemoSessionSnapshot.fromJson(Map<String, dynamic> m) {
    List<String> strings(Object? v) => v is List
        ? [
            for (final e in v)
              if (e.toString().isNotEmpty) e.toString(),
          ]
        : const [];
    Map<String, String> stringMap(Object? v) => v is Map
        ? {
            for (final e in v.entries)
              if (e.key.toString().isNotEmpty) e.key.toString(): '${e.value}',
          }
        : const {};
    Map<String, int> intMap(Object? v) => v is Map
        ? {
            for (final e in v.entries)
              if (e.key.toString().isNotEmpty)
                e.key.toString(): (e.value as num?)?.toInt() ?? 0,
          }
        : const {};
    return MaiMemoSessionSnapshot(
      source: (m['source'] ?? m['id'] ?? '').toString(),
      queueKeys: strings(m['queueKeys']),
      dayKey: m['dayKey']?.toString() ?? '',
      latestRatings: stringMap(m['latestRatings']),
      repeats: intMap(m['repeats']),
      finishedKeys: strings(m['finishedKeys']),
      total: (m['total'] as num?)?.toInt() ?? 0,
      dictation: m['dictation'] as bool? ?? false,
      practiceMode: m['practiceMode']?.toString() ?? '',
      updatedAt: m['updatedAt']?.toString() ?? '',
    );
  }
}
