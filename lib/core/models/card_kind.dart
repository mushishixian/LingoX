import 'package:lingox/core/models/models.dart';

/// Tag added to a card when text from the AI 补充 sheet is added to its back.
const kAiSupplementTag = 'AI补充';

/// Card kinds, in the order the UI lists them. Stored on `StudyCard.kind`.
const List<String> kCardKinds = [
  'word',
  'phrase',
  'sentence',
  'grammar',
  'confusable',
  'irregular',
  'other',
];

String cardKindLabel(String kind) => switch (kind) {
  'word' => '单词',
  'phrase' => '短语',
  'sentence' => '句子',
  'grammar' => '语法',
  'confusable' => '易混词',
  'irregular' => '不规则动词',
  _ => '其他',
};

final RegExp _pureEnglishWordPattern = RegExp(
  r"^[A-Za-z]+(?:['-][A-Za-z]+)*$",
);
final RegExp _cardSentencePunctuation = RegExp(r'[.?!;:,，。？！；：、…"“”]');
final RegExp _cardCjk = RegExp(r'[㐀-鿿豈-﫿]');

/// The front text without markdown marks, and with the term taken out of a
/// prompt such as `「放弃」的意思`.
String _plainFront(String front) {
  var s = front.trim().replaceAll(RegExp(r'[*_`]'), '').trim();
  // A mode tag in front of the question, e.g. 【查词】apple.
  s = s.replaceFirst(RegExp(r'^【[^】\n]*】\s*'), '');
  final quoted = RegExp(r'^[「『“"]([^「」『』“”"\n]+)[」』”"]').firstMatch(s);
  if (quoted != null) s = quoted.group(1)!.trim();
  return s;
}

/// [front] reduced to its plain term text (see [_plainFront]): markdown
/// marks stripped, a leading `【mode】` tag and surrounding quotes removed.
/// Multi-line fronts keep their line breaks; callers take the term line.
String plainCardFront(String front) => _plainFront(front);

/// Whether [front] is a single pure English word: ASCII letters with
/// internal apostrophes or hyphens (`don't`, `well-known`). Markdown marks
/// and wrappers such as `【查词】` or a quoted term are ignored, so
/// `**abandon**` and `「abandon」` count, but `to abandon`, `an apple`,
/// a Chinese term and `COVID-19` do not.
bool isPureEnglishWord(String front) =>
    _pureEnglishWordPattern.hasMatch(_plainFront(front));

/// Enforces the kind rule: `word` is only for a pure English word (see
/// [isPureEnglishWord]); any other front stored as `word` is demoted to
/// `phrase`. Every other kind, and a null (inferred) kind, is unchanged.
String? normalizeCardKind(String? kind, String front) =>
    kind == 'word' && !isPureEnglishWord(front) ? 'phrase' : kind;

final RegExp _aiPhraseLike = RegExp(
  r'^[^\n.!?;:,，。？！；：、…]{1,60}$',
);

bool _looksLikeAiPhrase(String term) {
  final tokens = term.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).length;
  return tokens >= 1 && tokens <= 5 && _aiPhraseLike.hasMatch(term);
}

/// The dictionary/AI storage term of a word or phrase card built from
/// fields not yet saved to a [StudyCard] (e.g. the card editor). Pure
/// English words use the plain front; phrase cards check the origin
/// context first, then the front, stripping a `短语：` prefix. Returns null
/// for other card kinds.
String? aiTermForCardFields({
  required String front,
  required String kind,
  String originContext = '',
}) {
  if (isPureEnglishWord(front)) return plainCardFront(front);
  if (kind != 'phrase') return null;
  for (final raw in [originContext, front]) {
    var term = plainCardFront(raw).split('\n').first.trim();
    for (final prefix in const ['短语：', '短语:']) {
      if (term.startsWith(prefix)) term = term.substring(prefix.length).trim();
    }
    if (_looksLikeAiPhrase(term)) return term;
  }
  return null;
}

/// Examples explicitly marked in a card's back, as display strings
/// (`en — zh` when a Chinese line follows). Two mark forms exist:
/// the blockquote lines dictionary/AI capture cards are built with
/// (`> en` then `> zh`), and the `例：` lines the practice card
/// generators emit. A back without markers yields an empty list. Pure;
/// the stored card is never rewritten.
List<String> markedCardExamples(String back) {
  final lines = back.split('\n');
  final out = <String>[];
  var i = 0;
  while (i < lines.length) {
    final line = lines[i].trim();
    if (line.startsWith('例：') || line.startsWith('例:')) {
      final text = line.substring(2).trim();
      if (text.isNotEmpty) out.add(text);
      i++;
      continue;
    }
    if (line.startsWith('>')) {
      final en = line.substring(1).trim();
      var zh = '';
      // A following blockquote line is this example's Chinese only when
      // it contains CJK; otherwise it is the next English example.
      if (i + 1 < lines.length) {
        final next = lines[i + 1].trim();
        if (next.startsWith('>')) {
          final candidate = next.substring(1).trim();
          if (_cardCjk.hasMatch(candidate)) {
            zh = candidate;
            i++;
          }
        }
      }
      if (en.isNotEmpty) out.add(zh.isEmpty ? en : '$en — $zh');
      i++;
      continue;
    }
    i++;
  }
  return out;
}

/// Kind of a term-like front text: word, phrase or sentence. Pure.
///
/// - A single pure English word (see [isPureEnglishWord]) is a word.
///   Nothing is stripped first: `to abandon` and `an apple` are phrases,
///   and a Chinese term is a phrase too.
/// - Otherwise a short term without sentence punctuation is a phrase:
///   one non-English token, or 2-5 whitespace-separated tokens.
/// - Anything else is a sentence: multi-line text, sentence punctuation,
///   more than 5 tokens, or a Chinese run of more than 8 characters.
String textCardKind(String front) {
  final s = _plainFront(front);
  if (s.isEmpty) return 'other';
  if (_pureEnglishWordPattern.hasMatch(s)) return 'word';
  if (s.contains('\n') || _cardSentencePunctuation.hasMatch(s)) {
    return 'sentence';
  }
  final tokens = s.split(RegExp(r'\s+'));
  if (tokens.length > 5) return 'sentence';
  if (tokens.length == 1 &&
      _cardCjk.hasMatch(s) &&
      s.runes.length > 8) {
    return 'sentence';
  }
  return 'phrase';
}

/// The kind a card gets when nobody chose one. Pure; used for cards without a
/// stored kind (existing cards, imports) and by creators that know the
/// category or source.
///
/// Order: practice-module prefixes and tags, then the writing category
/// (grammar / preposition / tense), then the front text (see [textCardKind]).
String inferCardKindFrom({
  required String source,
  required WritingIssueCategory category,
  required String front,
  List<String> tags = const [],
}) {
  final f = front.trimLeft();
  if (tags.any((t) => t.startsWith('confusable:')) || f.startsWith('辨析：')) {
    return 'confusable';
  }
  if (tags.any((t) => t.startsWith('irregular:')) ||
      f.startsWith('不规则动词')) {
    return 'irregular';
  }
  if (tags.any((t) => t.startsWith('grammar:'))) {
    return 'grammar';
  }
  if (tags.any((t) => t.startsWith('phrase:')) || f.startsWith('短语：')) {
    return 'phrase';
  }
  if (category == WritingIssueCategory.grammar ||
      category == WritingIssueCategory.preposition ||
      category == WritingIssueCategory.tense) {
    return 'grammar';
  }
  final writingIssue = source == 'chat' || source == 'translation';
  if (writingIssue &&
      (category == WritingIssueCategory.style ||
          category == WritingIssueCategory.other)) {
    return 'sentence';
  }
  return textCardKind(front);
}

/// The inferred kind of a stored card (see [inferCardKindFrom]). Used by
/// `StudyCard.effectiveKind` when `kind` is null.
String inferCardKind(StudyCard card) => inferCardKindFrom(
  source: card.source,
  category: card.category,
  front: card.front,
  tags: card.tags,
);

/// Feature that made a card, for the 来源 row of the details section.
String cardFeatureLabel(StudyCard card) {
  switch (card.source) {
    case 'capture':
    case 'doubleClick':
      return '划词翻译';
    case 'query':
      return 'AI查询';
    case 'ai':
      return 'AI';
    case 'chat':
      return 'AI对话';
    case 'translation':
      return '翻译练习';
    case 'maimemo':
      return '墨墨错词';
    case 'listening':
      return '听力练习';
  }
  final tags = card.tags;
  if (tags.any((t) => t.startsWith('phrase:'))) return '英语练习·短语';
  if (tags.any((t) => t.startsWith('confusable:'))) return '英语练习·易混词';
  if (tags.any((t) => t.startsWith('irregular:'))) return '英语练习·不规则动词';
  return '手动添加';
}
