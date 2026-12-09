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

final RegExp _cardWordPattern = RegExp(r"^\p{L}[\p{L}\p{N}'\-]*$", unicode: true);
final RegExp _cardLeadingArticle = RegExp(
  r'^(to|a|an|the)\s+',
  caseSensitive: false,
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

/// Kind of a term-like front text: word, phrase or sentence. Pure.
///
/// - One token of letters, hyphens or apostrophes (a leading `to ` or article
///   is ignored) is a word. Chinese runs of up to 8 characters count too.
/// - 2-5 whitespace-separated tokens without sentence punctuation are a phrase.
/// - Anything else, including multi-line text, is a sentence.
String textCardKind(String front) {
  final s = _plainFront(front);
  if (s.isEmpty) return 'other';
  if (s.contains('\n') || _cardSentencePunctuation.hasMatch(s)) {
    return 'sentence';
  }
  final stripped = s.replaceFirst(_cardLeadingArticle, '');
  if (_cardWordPattern.hasMatch(stripped)) {
    final cjk = _cardCjk.hasMatch(stripped);
    return !cjk || stripped.runes.length <= 8 ? 'word' : 'sentence';
  }
  final tokens = s.split(RegExp(r'\s+'));
  return tokens.length >= 2 && tokens.length <= 5 ? 'phrase' : 'sentence';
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
  }
  final tags = card.tags;
  if (tags.any((t) => t.startsWith('phrase:'))) return '英语练习·短语';
  if (tags.any((t) => t.startsWith('confusable:'))) return '英语练习·易混词';
  if (tags.any((t) => t.startsWith('irregular:'))) return '英语练习·不规则动词';
  return '手动添加';
}
