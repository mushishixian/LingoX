import 'package:lingox/core/phrases/phrase_models.dart';

// Similar phrases (相似短语): the other phrases a learner should compare with
// a target, ranked. Used for meaning distractors, true/false wrong meanings,
// particle options, the feedback panel and the detail page.
//
// Tiers, most similar first:
//   0 the target's `related` phrases
//   1 same verb, other particle (look after / look for / look up)  [phrasal]
//   2 same particle, other verb (give up / take up / make up)      [phrasal]
//   3 same main content word                                       [idiom]
//   4 a shared Chinese meaning keyword (放弃 -> give up / quit on)
//   5 same level and kind (last resort)

/// The tier count (see the list above).
const kSimilarTierCount = 6;

const _placeholders = {
  'sb',
  'sth',
  's.o',
  'somebody',
  'someone',
  'something',
  'oneself',
  'yourself',
  'myself',
  'ourselves',
  'themselves',
  'himself',
  'herself',
  'itself',
  'one',
  'it',
  'them',
  'him',
  'her',
  'me',
  'us',
  'you',
};

/// Words that never make a content word (idioms).
const _stopWords = {
  'the',
  'and',
  'for',
  'with',
  'from',
  'into',
  'onto',
  'about',
  'over',
  'under',
  'that',
  'this',
  'what',
  'have',
  'your',
  'you',
  'are',
  'was',
  'not',
  'but',
  'all',
  'any',
  'its',
  'out',
  'off',
  'way',
  'some',
  'make',
  'take',
  'give',
  'get',
  'put',
  'come',
  'go',
  'back',
  'down',
  'away',
  'before',
  'after',
  'when',
  'than',
};

/// Chinese segments too general to link phrases.
const _zhStopWords = {
  '某人',
  '某事',
  '某物',
  '某个',
  '某些',
  '事情',
  '东西',
  '人',
  '事',
  '物',
  '使',
  '被',
  '把',
  '的',
  '了',
  '一个',
  '一下',
  '地方',
  '情况',
  '问题',
};

final _zhSegment = RegExp(r'^[一-鿿]{2,4}$');

/// The verb and particle of a phrase text: the first word is the verb, the
/// rest are the particles, with placeholders (sb, sth, one's, sb/sth) dropped.
/// `get on with sb` gives verb `get`, particle `on with`; `give sb sth` gives
/// no particle.
class PhraseParts {
  final String verb;

  /// '' when the phrase has no particle.
  final String particle;

  const PhraseParts(this.verb, this.particle);
}

List<String> _words(String phrase) => [
  for (final raw in phrase.toLowerCase().split(RegExp(r'\s+')))
    if (raw.replaceAll(RegExp(r'[.,?!]'), '') case final w when w.isNotEmpty)
      w,
];

bool _isPlaceholder(String w) =>
    w.contains('/') || w.contains("'") || _placeholders.contains(w);

PhraseParts phraseParts(String phrase) {
  final words = _words(phrase);
  if (words.isEmpty) return const PhraseParts('', '');
  final particles = [
    for (final w in words.skip(1))
      if (!_isPlaceholder(w)) w,
  ];
  return PhraseParts(words.first, particles.join(' '));
}

/// The main content word of an idiom: its longest word that is not a stop
/// word or a placeholder (ties: the earlier word). Falls back to the first
/// word.
String phraseContentWord(String phrase) {
  final words = _words(phrase);
  if (words.isEmpty) return '';
  var best = '';
  for (final w in words) {
    if (w.length < 3 || _stopWords.contains(w) || _isPlaceholder(w)) continue;
    if (!RegExp(r'^[a-z]+$').hasMatch(w)) continue;
    if (w.length > best.length) best = w;
  }
  return best.isEmpty ? words.first : best;
}

/// The Chinese keywords of a meaning: the comma-separated parts, without
/// parentheses, of 2 to 4 Chinese characters ("起床，起立" gives 起床 and 起立).
Set<String> meaningKeywords(String meaningZh) {
  if (meaningZh.isEmpty) return const {};
  final cleaned = meaningZh.replaceAll(RegExp(r'[（(][^）)]*[）)]'), '');
  return {
    for (final seg in cleaned.split(RegExp(r'[，,；;。、/\s]+')))
      if (_zhSegment.hasMatch(seg.trim()) &&
          !_zhStopWords.contains(seg.trim()))
        seg.trim(),
  };
}

String _normMeaning(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[\s（）()，,。.；;、/]'), '');

/// What similarity needs about one phrase, computed once.
class _PhraseInfo {
  final PhraseParts parts;
  final String word;
  final Set<String> keywords;
  final String meaning;

  _PhraseInfo(PhraseItem item)
    : parts = phraseParts(item.phrase),
      word = phraseContentWord(item.phrase),
      keywords = meaningKeywords(item.meaningZh),
      meaning = _normMeaning(item.meaningForQuiz);
}

/// Lookup maps over one catalog, built once per catalog (see [of]).
class PhraseSimilarIndex {
  PhraseSimilarIndex._(this.catalog) {
    for (final item in catalog) {
      final info = _PhraseInfo(item);
      _info[item] = info;
      byId.putIfAbsent(item.id, () => item);
      byPhrase.putIfAbsent(item.phrase, () => item);
      if (item.isPhrasal) {
        (byVerb[info.parts.verb] ??= []).add(item);
        if (info.parts.particle.isNotEmpty) {
          (byParticle[info.parts.particle] ??= []).add(item);
        }
      } else if (info.word.isNotEmpty) {
        (byWord[info.word] ??= []).add(item);
      }
      for (final k in info.keywords) {
        (byKeyword[k] ??= []).add(item);
      }
      if (item.level.isNotEmpty) {
        (byLevel[item.level] ??= []).add(item);
      }
    }
  }

  static final _cache = Expando<PhraseSimilarIndex>('phrase similar index');

  /// The index of [catalog], built on first use. The list must not change
  /// afterwards (the catalog is loaded once).
  static PhraseSimilarIndex of(List<PhraseItem> catalog) =>
      _cache[catalog] ??= PhraseSimilarIndex._(catalog);

  final List<PhraseItem> catalog;
  final byId = <String, PhraseItem>{};
  final byPhrase = <String, PhraseItem>{};
  final byVerb = <String, List<PhraseItem>>{};
  final byParticle = <String, List<PhraseItem>>{};
  final byWord = <String, List<PhraseItem>>{};
  final byKeyword = <String, List<PhraseItem>>{};
  final byLevel = <String, List<PhraseItem>>{};
  final _info = <PhraseItem, _PhraseInfo>{};

  _PhraseInfo _infoOf(PhraseItem item) => _info[item] ?? _PhraseInfo(item);

  /// The verb and particle of a catalog item (or of any phrase).
  PhraseParts partsOf(PhraseItem item) => _infoOf(item).parts;
}

/// Whether [c] says the same as the target [t]: the same meaning text, a
/// meaning whose keywords are all in a longer one (2+ keywords), or keywords
/// that overlap heavily. A single shared keyword is a near-synonym (放弃 and
/// 放弃，停止), which stays a candidate.
bool _sameMeaning(_PhraseInfo t, _PhraseInfo c) {
  if (t.meaning == c.meaning) return true;
  if (t.keywords.isEmpty || c.keywords.isEmpty) return false;
  final shared = t.keywords.intersection(c.keywords).length;
  if (shared == 0) return false;
  final smaller = t.keywords.length < c.keywords.length
      ? t.keywords.length
      : c.keywords.length;
  if (shared == smaller && smaller >= 2) return true;
  return shared / t.keywords.union(c.keywords).length >= 0.75;
}

/// The similar phrases of [target], one list per tier (see the top of this
/// file). Each phrase appears once, and never as the target, a phrase with
/// the same text, or one whose meaning is the same or overlaps heavily.
List<List<PhraseItem>> similarTiers(
  PhraseItem target,
  List<PhraseItem> catalog,
) {
  final ix = PhraseSimilarIndex.of(catalog);
  final t = _PhraseInfo(target);
  final tiers = [for (var i = 0; i < kSimilarTierCount; i++) <PhraseItem>[]];
  final seenIds = {target.id};
  final seenPhrases = {target.phrase};

  void take(PhraseItem c, int tier) {
    if (seenIds.contains(c.id) || seenPhrases.contains(c.phrase)) return;
    if (_sameMeaning(t, ix._infoOf(c))) return;
    seenIds.add(c.id);
    seenPhrases.add(c.phrase);
    tiers[tier].add(c);
  }

  for (final r in target.related) {
    if ((ix.byId[r] ?? ix.byPhrase[r]) case final found?) take(found, 0);
  }
  if (target.isPhrasal) {
    final verb = t.parts.verb;
    final particle = t.parts.particle;
    for (final c in ix.byVerb[verb] ?? const <PhraseItem>[]) {
      final p = ix.partsOf(c).particle;
      if (p.isNotEmpty && p != particle) take(c, 1);
    }
    if (particle.isNotEmpty) {
      for (final c in ix.byParticle[particle] ?? const <PhraseItem>[]) {
        if (ix.partsOf(c).verb != verb) take(c, 2);
      }
    }
  } else if (t.word.isNotEmpty) {
    for (final c in ix.byWord[t.word] ?? const <PhraseItem>[]) {
      take(c, 3);
    }
  }
  for (final k in t.keywords) {
    for (final c in ix.byKeyword[k] ?? const <PhraseItem>[]) {
      take(c, 4);
    }
  }
  if (target.level.isNotEmpty) {
    for (final c in ix.byLevel[target.level] ?? const <PhraseItem>[]) {
      if (c.kind == target.kind) take(c, 5);
    }
  }
  return tiers;
}

/// The phrases similar to [target] in [catalog], most similar first (see
/// [similarTiers] for the tiers; within a tier, catalog order).
List<PhraseItem> similarPhrases(PhraseItem target, List<PhraseItem> catalog) =>
    [for (final tier in similarTiers(target, catalog)) ...tier];
