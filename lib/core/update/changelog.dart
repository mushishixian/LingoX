import 'dart:convert';

/// One release in `changelog.json`. [notes] is Markdown (see parseReleaseNotes).
class ChangelogEntry {
  final String version;
  final int build;
  /// `YYYY-MM-DD`, or empty when unknown.
  final String date;
  final String notes;

  const ChangelogEntry({
    required this.version,
    required this.build,
    this.date = '',
    this.notes = '',
  });

  /// Parses one entry. Throws [FormatException] when version or build is missing.
  factory ChangelogEntry.fromJson(Map<String, dynamic> m) {
    final version = m['version'];
    final build = m['build'];
    if (version is! String || version.isEmpty) {
      throw const FormatException('changelog version missing');
    }
    if (build is! num) throw const FormatException('changelog build missing');
    return ChangelogEntry(
      version: version,
      build: build.toInt(),
      date: m['date'] is String ? m['date'] as String : '',
      notes: m['notes'] is String ? m['notes'] as String : '',
    );
  }
}

/// Parses `changelog.json` (a JSON array). Entries that are not objects or
/// lack a version or build are skipped. The result is sorted newest first
/// (by build number). Throws [FormatException] when the top level is not an
/// array or is not valid JSON.
List<ChangelogEntry> parseChangelog(String source) {
  final decoded = jsonDecode(source);
  if (decoded is! List) throw const FormatException('changelog is not a list');
  final entries = <ChangelogEntry>[];
  for (final item in decoded) {
    if (item is! Map<String, dynamic>) continue;
    try {
      entries.add(ChangelogEntry.fromJson(item));
    } on FormatException {
      continue;
    }
  }
  entries.sort((a, b) => b.build.compareTo(a.build));
  return entries;
}

/// The releases after [currentBuild] up to and including [newBuild], newest
/// first. These are the versions a user skips when updating.
List<ChangelogEntry> changelogBetween(
  List<ChangelogEntry> entries, {
  required int currentBuild,
  required int newBuild,
}) {
  final picked = [
    for (final e in entries)
      if (e.build > currentBuild && e.build <= newBuild) e,
  ];
  picked.sort((a, b) => b.build.compareTo(a.build));
  return picked;
}
