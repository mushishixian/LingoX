import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:lingox/core/practice/practice_progress.dart';

// 语法 (grammar): English sentences with one error each, the correction and
// the rule behind it.
//
// CONTENT is bundled JSON (assets/grammar/grammar.json):
//
// {"source":"grammar","version":1,
//  "sources":[{"id":"languagetool","name":"...","license":"LGPL-2.1-or-later","url":"..."}],
//  "topics":[{"id":"sva","nameZh":"主谓一致","summaryZh":"...","tipsZh":["..."]}],
//  "items":[{"id":"languagetool-3fa9c01b2e","topic":"sva","source":"languagetool",
//    "wrong":"Mary give her all.","right":"Mary gives her all.",
//    "blank":"Mary ___ her all.","answer":"gives","wrongSpan":"give",
//    "alternatives":["gave"],"options":["a","an"],"note":"English rule text"}]}
//
// Keys with empty values are omitted in the file (default "" / []). A set
// that is missing or broken is skipped; a bad source, topic or item is
// skipped on its own (see parseGrammarSetLenient). Items keep the file order,
// which is the review order.

class GrammarSource {
  final String id;
  final String name;
  final String license;
  final String url;

  const GrammarSource({
    required this.id,
    required this.name,
    this.license = '',
    this.url = '',
  });

  /// The name with its license, for example `name（LGPL-2.1-or-later）`.
  String get label => license.isEmpty ? name : '$name（$license）';

  /// Parses one source. Throws [FormatException] when it is invalid.
  factory GrammarSource.fromJson(Map<String, dynamic> m) => GrammarSource(
    id: _str(m, 'id'),
    name: _str(m, 'name'),
    license: _optStr(m, 'license') ?? '',
    url: _optStr(m, 'url') ?? '',
  );
}

class GrammarTopic {
  final String id;
  final String nameZh;
  final String summaryZh;
  final List<String> tipsZh;

  const GrammarTopic({
    required this.id,
    required this.nameZh,
    this.summaryZh = '',
    this.tipsZh = const [],
  });

  /// Parses one topic. Throws [FormatException] when it is invalid.
  factory GrammarTopic.fromJson(Map<String, dynamic> m) => GrammarTopic(
    id: _str(m, 'id'),
    nameZh: _str(m, 'nameZh'),
    summaryZh: _optStr(m, 'summaryZh') ?? '',
    tipsZh: _strings(m, 'tipsZh'),
  );
}

class GrammarItem implements PracticeItem {
  /// Unique, and the progress key.
  @override
  final String id;

  /// The topic id (see [GrammarTopic]).
  final String topic;

  /// The source id (see [GrammarSource]), or '' when unknown.
  final String source;

  /// The sentence with the error.
  final String wrong;

  /// The corrected sentence.
  final String right;

  /// The corrected sentence with the corrected part replaced by one `___`.
  final String blank;

  /// The corrected part (the text of the blank).
  final String answer;

  /// The erroneous part, shown as the wrong choice.
  final String wrongSpan;

  /// Other accepted spellings of [answer].
  final List<String> alternatives;

  /// Choice options for the blank (see [choiceOptions]); empty to use
  /// [answer] and [wrongSpan].
  final List<String> options;

  /// The English rule behind the correction.
  final String note;

  const GrammarItem({
    required this.id,
    required this.topic,
    this.source = '',
    required this.wrong,
    required this.right,
    this.blank = '',
    this.answer = '',
    this.wrongSpan = '',
    this.alternatives = const [],
    this.options = const [],
    this.note = '',
  });

  /// Whether the item can be asked as a blank: an answer and an erroneous
  /// part, and a blank text with exactly one `___`.
  bool get hasBlank =>
      answer.isNotEmpty &&
      wrongSpan.isNotEmpty &&
      RegExp('___').allMatches(blank).length == 1;

  /// The options of the blank: [options] (deduped, with [answer] included),
  /// or [answer] and [wrongSpan]. Only meaningful when [hasBlank].
  List<String> get choiceOptions {
    if (options.isEmpty) return [answer, wrongSpan];
    final out = <String>[];
    for (final o in [...options, answer]) {
      if (!out.contains(o)) out.add(o);
    }
    return out;
  }

  /// Whether the blank can be typed: a short answer of at most four words.
  bool get canInput =>
      hasBlank && answer.split(RegExp(r'\s+')).length <= 4;

  /// Parses one item. Throws [FormatException] when it is invalid.
  factory GrammarItem.fromJson(Map<String, dynamic> m) {
    final id = _str(m, 'id');
    final wrong = _str(m, 'wrong');
    final right = _str(m, 'right');
    if (wrong == right) {
      throw FormatException('$id: wrong and right are the same');
    }
    return GrammarItem(
      id: id,
      topic: _str(m, 'topic'),
      source: _optStr(m, 'source') ?? '',
      wrong: wrong,
      right: right,
      blank: _optStr(m, 'blank') ?? '',
      answer: _optStr(m, 'answer') ?? '',
      wrongSpan: _optStr(m, 'wrongSpan') ?? '',
      alternatives: _strings(m, 'alternatives'),
      options: _strings(m, 'options'),
      note: _optStr(m, 'note') ?? '',
    );
  }
}

/// One parsed grammar set.
class GrammarCatalog {
  final List<GrammarSource> sources;
  final List<GrammarTopic> topics;

  /// In review order.
  final List<GrammarItem> items;

  GrammarCatalog({
    this.sources = const [],
    this.topics = const [],
    this.items = const [],
  });

  /// Not const: the id maps below are built on first use.
  static final empty = GrammarCatalog();

  late final Map<String, GrammarTopic> _topicById = {
    for (final t in topics) t.id: t,
  };
  late final Map<String, GrammarSource> _sourceById = {
    for (final s in sources) s.id: s,
  };
  late final Map<String, int> _countByTopic = _countTopics(items);

  GrammarTopic? topicOf(GrammarItem item) => _topicById[item.topic];

  GrammarSource? sourceOf(GrammarItem item) => _sourceById[item.source];

  /// How many items are in the topic [topicId].
  int countIn(String topicId) => _countByTopic[topicId] ?? 0;
}

/// Parses one set. Throws [FormatException] when the file is not a set (not
/// an object, or no item list). A bad source, topic or item is logged and
/// skipped on its own; of two items with the same id the first is kept.
GrammarCatalog parseGrammarSetLenient(String raw) {
  final decoded = jsonDecode(raw);
  if (decoded is! Map) throw const FormatException('set must be an object');
  final items = decoded['items'];
  if (items is! List) throw const FormatException('"items" must be a list');
  final kept = <GrammarItem>[];
  final seen = <String>{};
  for (final item in _lenientList(items, 'item', GrammarItem.fromJson)) {
    if (seen.add(item.id)) {
      kept.add(item);
    } else {
      debugPrint('[grammar] skipping duplicate item: ${item.id}');
    }
  }
  return GrammarCatalog(
    sources: _lenientList(decoded['sources'], 'source', GrammarSource.fromJson),
    topics: _lenientList(decoded['topics'], 'topic', GrammarTopic.fromJson),
    items: kept,
  );
}

Map<String, int> _countTopics(List<GrammarItem> items) {
  final out = <String, int>{};
  for (final i in items) {
    out[i.topic] = (out[i.topic] ?? 0) + 1;
  }
  return out;
}

List<T> _lenientList<T>(
  Object? list,
  String what,
  T Function(Map<String, dynamic>) fromJson,
) {
  if (list is! List) return const [];
  final out = <T>[];
  for (final raw in list) {
    try {
      if (raw is! Map) throw FormatException('$what must be an object');
      out.add(fromJson(Map<String, dynamic>.from(raw)));
    } catch (e) {
      debugPrint('[grammar] skipping $what: $e');
    }
  }
  return out;
}

String _str(Map<String, dynamic> m, String key) {
  final v = m[key];
  if (v is String && v.trim().isNotEmpty) return v.trim();
  throw FormatException('missing "$key"');
}

String? _optStr(Map<String, dynamic> m, String key) {
  final v = m[key];
  return v is String && v.trim().isNotEmpty ? v.trim() : null;
}

List<String> _strings(Map<String, dynamic> m, String key) => [
  for (final v in (m[key] as List? ?? const []))
    if (v is String && v.trim().isNotEmpty) v.trim(),
];
