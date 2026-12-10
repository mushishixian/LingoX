import 'package:flutter/services.dart';
import 'package:lingox/core/confusables/confusable_catalog.dart';
import 'package:lingox/core/irregular/irregular_catalog.dart';
import 'package:lingox/core/irregular/irregular_models.dart';
import 'package:lingox/core/models/confusable_models.dart';
import 'package:lingox/core/phrases/phrase_catalog.dart';
import 'package:lingox/core/phrases/phrase_models.dart';

/// One 易混词 group as it applies to a single word in the group.
class DictConfusableGroupInfo {
  final String id;
  final String title;

  /// The other words in the group.
  final List<String> others;
  final String pos;
  final String meaningZh;
  final String exampleEn;
  final String exampleZh;
  final List<String> note;
  final String tip;

  const DictConfusableGroupInfo({
    required this.id,
    required this.title,
    this.others = const [],
    this.pos = '',
    this.meaningZh = '',
    this.exampleEn = '',
    this.exampleZh = '',
    this.note = const [],
    this.tip = '',
  });
}

/// One phrase (phrasal verb or Oxford phrase) containing the word.
class DictPhraseInfo {
  final String phrase;
  final String meaningZh;
  final String meaningEn;
  final String level;
  final bool isPhrasal;
  final String exampleEn;
  final String exampleZh;

  const DictPhraseInfo({
    required this.phrase,
    this.meaningZh = '',
    this.meaningEn = '',
    this.level = '',
    this.isPhrasal = false,
    this.exampleEn = '',
    this.exampleZh = '',
  });
}

class DictIrregularExample {
  final String en;
  final String zh;

  /// 过去式 / 过去分词.
  final String formLabel;

  const DictIrregularExample({
    required this.en,
    this.zh = '',
    required this.formLabel,
  });
}

/// Irregular past/participle info for a verb.
class DictIrregularInfo {
  final List<String> pastForms;
  final List<String> participleForms;
  final String pattern;
  final List<DictIrregularExample> examples;

  const DictIrregularInfo({
    this.pastForms = const [],
    this.participleForms = const [],
    this.pattern = '',
    this.examples = const [],
  });
}

/// Practice-module resources attached to one dictionary entry: the 易混词
/// groups it belongs to, the phrases containing it, and its irregular-verb
/// info. Shown in the word detail (`DictEntryView`) alongside the dictionary
/// extras.
class DictWordResources {
  final List<DictConfusableGroupInfo> confusableGroups;
  final List<DictPhraseInfo> phrases;
  final DictIrregularInfo? irregular;

  const DictWordResources({
    this.confusableGroups = const [],
    this.phrases = const [],
    this.irregular,
  });

  bool get isEmpty =>
      confusableGroups.isEmpty && phrases.isEmpty && irregular == null;
}

/// Normalized lookup key for [WordResourcesIndex.forWord] and index building.
String wordResourceKey(String text) =>
    text.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// Headword-indexed practice resources, built once from the bundled
/// confusable/phrase/irregular sets (see the `*_catalog.dart` loaders).
class WordResourcesIndex {
  WordResourcesIndex._(this._byWord);

  final Map<String, DictWordResources> _byWord;

  static final empty = WordResourcesIndex._(const {});

  /// Resources for [word] (an entry headword), or empty when none.
  DictWordResources forWord(String word) =>
      _byWord[wordResourceKey(word)] ?? const DictWordResources();

  factory WordResourcesIndex.build({
    List<ConfusableGroup> confusableGroups = const [],
    List<PhraseItem> phrases = const [],
    List<IrregularVerb> verbs = const [],
  }) {
    final byWord = <String, _ResourcesAcc>{};
    _ResourcesAcc acc(String key) => byWord.putIfAbsent(key, _ResourcesAcc.new);

    for (final group in confusableGroups) {
      for (final w in group.words) {
        acc(wordResourceKey(w.word)).confusableGroups.add(
          DictConfusableGroupInfo(
            id: group.id,
            title: group.title,
            others: [
              for (final o in group.words)
                if (o.word.toLowerCase() != w.word.toLowerCase()) o.word,
            ],
            pos: w.pos,
            meaningZh: w.meaningZh,
            exampleEn: w.example,
            exampleZh: w.exampleZh,
            note: group.note,
            tip: group.tip ?? '',
          ),
        );
      }
    }

    final tokenRe = RegExp(r"[a-z][a-z']*");
    for (final item in phrases) {
      final info = DictPhraseInfo(
        phrase: item.phrase,
        meaningZh: item.meaningZh,
        meaningEn: item.meaningEn,
        level: item.level,
        isPhrasal: item.isPhrasal,
        exampleEn: item.examples.isEmpty ? '' : item.examples.first.en,
        exampleZh: item.examples.isEmpty ? '' : item.examples.first.zh,
      );
      final keys = <String>{
        wordResourceKey(item.phrase),
        for (final m in tokenRe.allMatches(item.phrase.toLowerCase()))
          if (m.group(0)!.length >= 2) m.group(0)!,
      };
      for (final key in keys) {
        final a = acc(key);
        if (a.phraseSeen.add(wordResourceKey(item.phrase)) &&
            a.phrases.length < 8) {
          a.phrases.add(info);
        }
      }
    }

    for (final verb in verbs) {
      acc(wordResourceKey(verb.base)).irregular = DictIrregularInfo(
        pastForms: verb.pastForms,
        participleForms: verb.participleForms,
        pattern: verb.pattern,
        examples: [
          for (final e in verb.examples)
            DictIrregularExample(en: e.en, zh: e.zh, formLabel: e.form.label),
        ],
      );
    }

    return WordResourcesIndex._({
      for (final e in byWord.entries) e.key: e.value.build(),
    });
  }
}

class _ResourcesAcc {
  final confusableGroups = <DictConfusableGroupInfo>[];
  final phrases = <DictPhraseInfo>[];
  final phraseSeen = <String>{};
  DictIrregularInfo? irregular;

  DictWordResources build() => DictWordResources(
    confusableGroups: List.unmodifiable(confusableGroups),
    phrases: List.unmodifiable(phrases),
    irregular: irregular,
  );
}

/// Loads the bundled practice sets for [bundle] and indexes them by word.
/// The catalog loaders never throw on a missing/broken set, so a partial
/// index is returned instead of failing.
Future<WordResourcesIndex> loadWordResourcesIndex({AssetBundle? bundle}) async {
  final groups = await loadConfusableGroups(bundle: bundle);
  final phrases = await loadPhraseItems(bundle: bundle);
  final verbs = await loadIrregularVerbs(bundle: bundle);
  return WordResourcesIndex.build(
    confusableGroups: groups,
    phrases: phrases,
    verbs: verbs,
  );
}
