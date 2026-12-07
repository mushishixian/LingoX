// Shared practice progress for the 易混词 (confusables) and 短语 (phrases)
// modules. One model, two synced entity types: the owning module decides
// which collection (and sync type) a row belongs to.
//
// PROGRESS is stored per item id and never holds the item's content.

import 'package:lingox/core/models/card_srs.dart';

/// Days of stability below which an item is fuzzy (not yet familiar).
const int kPracticeFuzzyStability = 7;

/// Days of stability after which an item counts as mastered, given recall.
const double kPracticeMasteredStability = 21;

/// Mastered also needs recall: a right answer of kind 'input' among the last
/// this many answers (see [familiarityDerivedLevel]).
const int kPracticeRecallWindow = 5;

/// Answers kept per item (oldest dropped first).
const int kPracticeHistoryLength = 20;

/// Familiarity shown on an item. [familiarityLevel] is the one rule.
enum FamiliarityLevel {
  unseen('未学'),
  unfamiliar('陌生'),
  fuzzy('模糊'),
  familiar('熟悉'),
  mastered('掌握');

  final String label;
  const FamiliarityLevel(this.label);
}

/// Anything the practice queue orders: a group, a phrase, ...
abstract interface class PracticeItem {
  String get id;
}

/// One answer in an item's history.
class PracticeAnswer {
  /// When the answer was given (UTC, ISO-8601).
  final String at;
  final bool right;

  /// The quiz type name (for example 'sentence', 'meaning', 'particle').
  final String type;

  /// Time spent before answering, in milliseconds.
  final int ms;

  /// The question kind: 'choice', 'trueFalse' or 'input' (the PracticeKind
  /// names). Null for answers recorded before kinds were kept; those never
  /// count as recall.
  final String? kind;

  const PracticeAnswer({
    required this.at,
    required this.right,
    required this.type,
    required this.ms,
    this.kind,
  });

  Map<String, dynamic> toJson() => {
    'at': at,
    'right': right,
    'type': type,
    'ms': ms,
    if (kind != null) 'kind': kind,
  };

  factory PracticeAnswer.fromJson(Map<String, dynamic> m) => PracticeAnswer(
    at: m['at'] is String ? m['at'] as String : '',
    right: m['right'] == true,
    type: m['type'] is String ? m['type'] as String : 'sentence',
    ms: (m['ms'] as num?)?.toInt() ?? 0,
    kind: m['kind'] is String ? m['kind'] as String : null,
  );
}

/// A user's progress on one item. Never holds the item's content.
class PracticeProgress {
  /// The item id. [groupId] is the same value under the 易混词 name.
  final String itemId;

  /// Null until the item is answered for the first time.
  final CardSchedule? schedule;
  final int correct;
  final int wrong;

  /// `right`, `wrong` or null before the first answer.
  final String? lastResult;
  final bool starred;

  /// When the item was first answered (UTC, ISO-8601). Used for the daily
  /// new-item limit.
  final String? introducedAt;

  /// Last change (UTC, ISO-8601). Also the sync timestamp.
  final String updatedAt;

  /// The last [kPracticeHistoryLength] answers, oldest first.
  final List<PracticeAnswer> history;

  /// Last answer time (UTC, ISO-8601), or null before the first answer.
  final String? lastReviewedAt;

  /// User override: null | 'mastered' | 'unfamiliar'. See [familiarityLevel].
  final String? manualLevel;

  /// When [manualLevel] was set (UTC, ISO-8601).
  final String? manualAt;

  const PracticeProgress({
    String? itemId,
    String? groupId,
    this.schedule,
    this.correct = 0,
    this.wrong = 0,
    this.lastResult,
    this.starred = false,
    this.introducedAt,
    this.updatedAt = '',
    this.history = const [],
    this.lastReviewedAt,
    this.manualLevel,
    this.manualAt,
  }) : itemId = itemId ?? groupId ?? '';

  /// The 易混词 name of [itemId].
  String get groupId => itemId;

  bool get isNew => schedule == null;

  /// Answers so far, used to pick which quiz comes next.
  int get attempts => correct + wrong;

  /// True when the familiarity level is [FamiliarityLevel.mastered]
  /// (including a manual mark). Derived mastery needs recall: see
  /// [familiarityDerivedLevel].
  bool get mastered => familiarityLevel(this) == FamiliarityLevel.mastered;

  PracticeProgress copyWith({
    CardSchedule? schedule,
    int? correct,
    int? wrong,
    String? lastResult,
    bool? starred,
    String? introducedAt,
    String? updatedAt,
    List<PracticeAnswer>? history,
    String? lastReviewedAt,
    String? manualLevel,
    String? manualAt,
    bool clearManualLevel = false,
  }) => PracticeProgress(
    itemId: itemId,
    schedule: schedule ?? this.schedule,
    correct: correct ?? this.correct,
    wrong: wrong ?? this.wrong,
    lastResult: lastResult ?? this.lastResult,
    starred: starred ?? this.starred,
    introducedAt: introducedAt ?? this.introducedAt,
    updatedAt: updatedAt ?? this.updatedAt,
    history: history ?? this.history,
    lastReviewedAt: lastReviewedAt ?? this.lastReviewedAt,
    manualLevel: clearManualLevel ? null : (manualLevel ?? this.manualLevel),
    manualAt: clearManualLevel ? null : (manualAt ?? this.manualAt),
  );

  /// Sets ([level] = 'mastered' | 'unfamiliar') or clears (null) the manual
  /// level. Clearing also clears [manualAt].
  PracticeProgress withManualLevel(String? level, {required DateTime now}) =>
      copyWith(
        manualLevel: level,
        manualAt: level == null ? null : now.toUtc().toIso8601String(),
        clearManualLevel: level == null,
      );

  Map<String, dynamic> toJson() => {
    'id': itemId,
    'itemId': itemId,
    // Kept for clients that predate itemId (they read groupId).
    'groupId': itemId,
    'schedule': schedule?.toJson(),
    'correct': correct,
    'wrong': wrong,
    'lastResult': lastResult,
    'starred': starred,
    'introducedAt': introducedAt,
    'updatedAt': updatedAt,
    'history': [for (final a in history) a.toJson()],
    'lastReviewedAt': lastReviewedAt,
    'manualLevel': manualLevel,
    'manualAt': manualAt,
  };

  factory PracticeProgress.fromJson(Map<String, dynamic> m) {
    final rawSchedule = m['schedule'];
    return PracticeProgress(
      itemId: (m['itemId'] ?? m['groupId'] ?? m['id']) as String? ?? '',
      schedule: rawSchedule is Map
          ? CardSchedule.fromJson(Map<String, dynamic>.from(rawSchedule))
          : null,
      correct: (m['correct'] as num?)?.toInt() ?? 0,
      wrong: (m['wrong'] as num?)?.toInt() ?? 0,
      lastResult: m['lastResult'] as String?,
      starred: m['starred'] == true,
      introducedAt: m['introducedAt'] as String?,
      updatedAt: m['updatedAt'] as String? ?? '',
      history: [
        for (final a in (m['history'] as List? ?? const []))
          if (a is Map) PracticeAnswer.fromJson(Map<String, dynamic>.from(a)),
      ],
      lastReviewedAt: m['lastReviewedAt'] as String?,
      manualLevel: m['manualLevel'] as String?,
      manualAt: m['manualAt'] as String?,
    );
  }
}

/// The familiarity level of an item, with its manual override applied.
FamiliarityLevel familiarityLevel(PracticeProgress? p) {
  if (p?.manualLevel == 'mastered') return FamiliarityLevel.mastered;
  if (p?.manualLevel == 'unfamiliar') return FamiliarityLevel.unfamiliar;
  return familiarityDerivedLevel(p);
}

/// The familiarity level from the answers and the schedule (no override).
///
/// Stability alone gives at most [FamiliarityLevel.familiar]. Mastered also
/// needs recall: a right answer of kind 'input' among the last
/// [kPracticeRecallWindow] answers. Recognising the answer (choice or
/// true/false) does not count.
FamiliarityLevel familiarityDerivedLevel(PracticeProgress? p) {
  final schedule = p?.schedule;
  if (p == null || schedule == null) return FamiliarityLevel.unseen;
  if (p.lastResult == 'wrong') return FamiliarityLevel.unfamiliar;
  if (p.attempts >= 2 && p.correct / p.attempts < 0.5) {
    return FamiliarityLevel.unfamiliar;
  }
  final stability = schedule.stability ?? 0;
  if (stability < kPracticeFuzzyStability) return FamiliarityLevel.fuzzy;
  if (stability < kPracticeMasteredStability) {
    return FamiliarityLevel.familiar;
  }
  return _recalledRecently(p)
      ? FamiliarityLevel.mastered
      : FamiliarityLevel.familiar;
}

/// Whether one of the last [kPracticeRecallWindow] answers was right and typed.
bool _recalledRecently(PracticeProgress p) {
  final history = p.history;
  final from = history.length > kPracticeRecallWindow
      ? history.length - kPracticeRecallWindow
      : 0;
  return history.skip(from).any((a) => a.right && a.kind == 'input');
}
