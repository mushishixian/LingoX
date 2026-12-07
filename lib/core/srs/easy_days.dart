import 'dart:math' as math;

import 'package:lingox/core/models/models.dart';

/// Anki's Easy Days: how much new due reviews a weekday should take.
enum EasyDayLoad {
  normal(1.0),
  reduced(0.5),
  minimum(0.0);

  /// Relative weight of the day when a due date is chosen.
  final double weight;
  const EasyDayLoad(this.weight);

  String get labelZh => switch (this) {
    normal => '正常',
    reduced => '减少',
    minimum => '最少',
  };

  static EasyDayLoad fromName(String? name) => switch (name) {
    'reduced' => reduced,
    'minimum' => minimum,
    _ => normal,
  };
}

/// Parses [AppSettings.srsEasyDays] (seven comma-separated values, Mon..Sun).
/// Anything malformed gives seven normal days.
List<EasyDayLoad> parseEasyDays(String text) {
  final parts = text.split(',').map((p) => p.trim()).toList();
  if (parts.length != 7) return List.of(_allNormal);
  return [for (final p in parts) EasyDayLoad.fromName(p)];
}

/// Inverse of [parseEasyDays].
String formatEasyDays(List<EasyDayLoad> days) =>
    days.map((d) => d.name).join(',');

const _allNormal = [
  EasyDayLoad.normal,
  EasyDayLoad.normal,
  EasyDayLoad.normal,
  EasyDayLoad.normal,
  EasyDayLoad.normal,
  EasyDayLoad.normal,
  EasyDayLoad.normal,
];

/// How many cards are already due on each review day (the load balancer's
/// input). Keys come from [dayKeyOf].
class DayLoad {
  final Map<DateTime, int> dueCounts;
  final int dayStartHour;

  const DayLoad({this.dueCounts = const {}, this.dayStartHour = 4});

  /// Counts the scheduled cards in [cards] by the review day their due date
  /// falls on. Pass the cards without the one being scheduled.
  factory DayLoad.fromCards(
    Iterable<StudyCard> cards, {
    required int dayStartHour,
  }) {
    final counts = <DateTime, int>{};
    for (final card in cards) {
      final due = card.srs?.due;
      if (due == null) continue;
      final key = dayKey(due, dayStartHour);
      counts[key] = (counts[key] ?? 0) + 1;
    }
    return DayLoad(dueCounts: counts, dayStartHour: dayStartHour);
  }

  /// The review day (local date, days start at [startHour]) of [utc].
  static DateTime dayKey(DateTime utc, int startHour) {
    final local = utc.toLocal().subtract(Duration(hours: startHour));
    return DateTime(local.year, local.month, local.day);
  }

  int dueOn(DateTime key) => dueCounts[key] ?? 0;
}

/// Picks a due offset in days from [now] within [minDays]..[maxDays].
///
/// Each candidate day weighs its Easy Days level ([EasyDayLoad.weight]) divided
/// by (1 + the cards already due that day). Minimum days get no cards, unless
/// every candidate is a minimum day, then the levels are ignored. Returns null
/// when no candidate has a positive weight.
int? pickEasyDueDays({
  required DateTime now,
  required int minDays,
  required int maxDays,
  required List<EasyDayLoad> easyDays,
  required DayLoad load,
  required math.Random random,
}) {
  if (maxDays < minDays) return null;
  final candidates = [for (var k = minDays; k <= maxDays; k++) k];
  final levels = [
    for (final k in candidates)
      easyDays[DayLoad.dayKey(
            now.add(Duration(days: k)),
            load.dayStartHour,
          ).weekday -
          1],
  ];
  final allMinimum = levels.every((l) => l == EasyDayLoad.minimum);
  final weights = <double>[];
  for (var i = 0; i < candidates.length; i++) {
    final key = DayLoad.dayKey(
      now.add(Duration(days: candidates[i])),
      load.dayStartHour,
    );
    final level = allMinimum ? 1.0 : levels[i].weight;
    weights.add(level / (1 + load.dueOn(key)));
  }
  final total = weights.fold<double>(0, (a, b) => a + b);
  if (total <= 0) return null;
  var r = random.nextDouble() * total;
  int? lastPositive;
  for (var i = 0; i < candidates.length; i++) {
    if (weights[i] <= 0) continue;
    lastPositive = candidates[i];
    if (r < weights[i]) return candidates[i];
    r -= weights[i];
  }
  return lastPositive;
}
