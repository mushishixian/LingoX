import 'package:flutter/foundation.dart';
import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/models/ai_word_info.dart';
import 'package:lingox/core/models/card_kind.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';

import 'dict_example_store.dart';
import 'offline_dictionary.dart';

/// Copies stored AI info into the places that present it as part of the
/// word's own material, so every surface stays complete without the
/// generating page being open:
///
/// * the dictionary examples store ([DictExampleStore]), which the
///   offline dictionary merges into every lookup's examples;
/// * the matching study card's back (the same blocks
///   `buildWordCardDraft` would have written for a new card).
///
/// All functions here are idempotent and never throw into callers that
/// just saved fresh AI info: copy-on-save is a best-effort side effect,
/// and [repairAiInfo] re-runs the whole copy later.

/// The AI完善 examples of [info] as dictionary examples (both languages
/// required, matching what the example store keeps).
List<DictExample> aiInfoExamples(AiWordInfo info) {
  final raw = info.enrich['examples'];
  if (raw is! List) return const [];
  return [
    for (final e in raw.take(2))
      if (e is Map &&
          (e['en']?.toString().trim().isNotEmpty ?? false) &&
          (e['zh']?.toString().trim().isNotEmpty ?? false))
        DictExample(
          en: e['en'].toString().trim(),
          zh: e['zh'].toString().trim(),
          ai: true,
        ),
  ];
}

/// Copies [info]'s examples into the dictionary example store —
/// write-once per word: once a word has dictionary examples, later AI
/// updates (regenerated enrich, manual edits, startup repair) never
/// change them. Card-back sync is unaffected and still follows the
/// latest AI info.
Future<void> syncAiInfoToDictionary(
  AiWordInfo info, {
  DictExampleStore? store,
}) async {
  final examples = aiInfoExamples(info);
  if (examples.isEmpty) return;
  final s = store ?? DictExampleStore.instance;
  await s.load();
  if (s.examplesFor(info.word).isNotEmpty) return;
  await s.add(info.word, examples);
}

/// The card back [back] with [info]'s missing AI content appended in the
/// same block shapes `buildWordCardDraft` writes:
///
/// * AI senses whose meaning is not in the back yet (bullet lines);
/// * AI examples whose English is not in the back yet (quote blocks),
///   inserted before the mnemonics block when there is one;
/// * the mnemonics block (`助记：` + `- …` lines), replaced wholesale so
///   manual edits and regenerations never leave stale lines behind,
///   appended when the back has none;
/// * the supplements block (`AI 补充解释：` + `- …` lines), replaced
///   wholesale like the mnemonics block.
///
/// Returns [back] unchanged when nothing is missing.
String appendAiInfoToCardBack(String back, AiWordInfo info) {
  final blocks = back.trim().isEmpty ? <String>[] : back.split('\n\n');
  var changed = false;

  final senses = info.enrich['senses'];
  if (senses is List) {
    final lines = <String>[];
    for (final s in senses) {
      if (s is! Map) continue;
      final meaning = (s['meaning']?.toString() ?? '')
          .replaceAll(RegExp(r'\s*\n\s*'), ' ')
          .trim();
      if (meaning.isEmpty || back.contains(meaning)) continue;
      final pos = s['pos']?.toString().trim() ?? '';
      lines.add(pos.isEmpty ? '- $meaning' : '- *$pos* $meaning');
    }
    if (lines.isNotEmpty) {
      blocks.add(lines.join('\n'));
      changed = true;
    }
  }

  final rawExamples = info.enrich['examples'];
  if (rawExamples is List) {
    final missing = <String>[];
    final seenEn = <String>{};
    for (final e in rawExamples.take(2)) {
      if (e is! Map) continue;
      final en = e['en']?.toString().trim() ?? '';
      final zh = e['zh']?.toString().trim() ?? '';
      if (en.isEmpty || back.contains(en) || !seenEn.add(en.toLowerCase())) {
        continue;
      }
      missing.add(wordCardExampleQuote(en, zh));
    }
    if (missing.isNotEmpty) {
      final at = blocks.indexWhere(_isMnemonicsBlock);
      if (at >= 0) {
        blocks.insertAll(at, missing);
      } else {
        blocks.addAll(missing);
      }
      changed = true;
    }
  }

  final mnemonics = [
    for (final m in info.mnemonics)
      if (m.trim().isNotEmpty) m.trim(),
  ];
  final atMnemonics = blocks.indexWhere(_isMnemonicsBlock);
  if (mnemonics.isNotEmpty) {
    final block = ['助记：', for (final m in mnemonics) '- $m'].join('\n');
    if (atMnemonics >= 0) {
      if (blocks[atMnemonics] != block) {
        blocks[atMnemonics] = block;
        changed = true;
      }
    } else {
      blocks.add(block);
      changed = true;
    }
  } else if (atMnemonics >= 0) {
    // New AI助记 (or a manual delete) overwrote/removed the old hook:
    // drop the stale synced block instead of leaving it in the back.
    blocks.removeAt(atMnemonics);
    changed = true;
  }

  final supplements = [
    for (final s in info.supplements)
      if (s.trim().isNotEmpty) normalizeAiSupplementText(s),
  ];
  final atSupplement = blocks.indexWhere(_isSupplementBlock);
  if (supplements.isNotEmpty) {
    final block = ['AI 补充解释：', for (final s in supplements) '- $s'].join('\n');
    if (atSupplement >= 0) {
      if (blocks[atSupplement] != block) {
        blocks[atSupplement] = block;
        changed = true;
      }
    } else {
      blocks.add(block);
      changed = true;
    }
  } else if (atSupplement >= 0) {
    blocks.removeAt(atSupplement);
    changed = true;
  }

  return changed ? blocks.join('\n\n') : back;
}

/// A supplement entry ready to store/display: trimmed, with blank lines
/// collapsed away so the card-back block stays one `\n\n`-joined block
/// (single newlines still render as line breaks).
String normalizeAiSupplementText(String text) =>
    text.trim().replaceAll(RegExp(r'\n\s*\n'), '\n').trim();

/// Parses the `AI 补充解释：` / `- …` block out of a card back. `found` is
/// true when such a block exists (even if empty), so callers can tell an
/// edited/removed block from a back that never had one.
({bool found, List<String> items}) parseAiSupplementBlock(String back) {
  final source = back.trim();
  if (source.isEmpty) return (found: false, items: const []);
  final items = <String>[];
  var found = false;
  for (final rawBlock in source.split(RegExp(r'\n\s*\n'))) {
    final block = rawBlock.trim();
    if (block.isEmpty) continue;
    final lines = block.split('\n');
    final header = lines.first.trim();
    if (!_isSupplementBlock(header)) continue;
    found = true;
    final inline = header
        .replaceFirst(RegExp(r'^AI 补充解释[:：]\s*'), '')
        .trim();
    final buffer = StringBuffer(inline);
    var hasCurrent = inline.isNotEmpty;
    void flush() {
      if (!hasCurrent) return;
      final text = normalizeAiSupplementText(buffer.toString());
      if (text.isNotEmpty) items.add(text);
    }

    for (final line in lines.skip(1)) {
      final trimmed = line.trim();
      if (trimmed.startsWith('- ') || trimmed.startsWith('* ')) {
        flush();
        buffer
          ..clear()
          ..write(trimmed.substring(2).trim());
        hasCurrent = true;
      } else if (trimmed.isNotEmpty) {
        if (hasCurrent) buffer.write('\n');
        buffer.write(trimmed);
        hasCurrent = true;
      }
    }
    flush();
  }
  return (found: found, items: items);
}

bool _isMnemonicsBlock(String block) =>
    block.startsWith('助记：') || block.startsWith('助记:');

bool _isSupplementBlock(String block) =>
    block.startsWith('AI 补充解释：') || block.startsWith('AI 补充解释:');

/// [back] without its mnemonics block (`助记：` + `- …` lines).
///
/// Card backs carry a synced copy of the stored AI mnemonics for editors,
/// Anki and other surfaces. Review cards render the structured AI助记
/// section instead, so they use this to avoid showing the hook twice.
String cardBackWithoutMnemonics(String back) {
  if (back.trim().isEmpty) return back;
  final blocks = back.split('\n\n');
  final kept = [
    for (final block in blocks)
      if (!_isMnemonicsBlock(block.trim())) block,
  ];
  if (kept.length == blocks.length) return back;
  return kept.join('\n\n').trim();
}

/// [back] without its supplements block (`AI 补充解释：` + `- …` lines);
/// the review counterpart of [cardBackWithoutMnemonics].
String cardBackWithoutSupplements(String back) {
  if (back.trim().isEmpty) return back;
  final blocks = back.split('\n\n');
  final kept = [
    for (final block in blocks)
      if (!_isSupplementBlock(block.trim())) block,
  ];
  if (kept.length == blocks.length) return back;
  return kept.join('\n\n').trim();
}

/// Finds the study card a word's AI info belongs to: exact front, the
/// phrase-card `短语：…` front, or (when [lemma] is given) the dictionary
/// lemma front for inflected spellings.
Future<StudyCard?> findStudyCardForAiWord(
  LingoRepository repo,
  AiWordInfo info, {
  String? lemma,
}) async {
  final word = info.word.trim();
  if (word.isEmpty) return null;
  final candidates = <String>[
    word,
    if (!word.startsWith('短语：') && !word.startsWith('短语:')) '短语：$word',
    if (word.startsWith('短语：')) word.substring(3).trim(),
    if (word.startsWith('短语:')) word.substring(3).trim(),
    if (lemma != null && lemma.trim().isNotEmpty) lemma.trim(),
    if (lemma != null &&
        lemma.trim().isNotEmpty &&
        !lemma.trim().startsWith('短语：'))
      '短语：${lemma.trim()}',
  ];
  for (final c in candidates) {
    if (c.isEmpty) continue;
    final card = await repo.findStudyCardByFront(c);
    if (card != null) return card;
  }
  return null;
}

/// Copies [info] into the matching study card's back. Returns whether
/// the card changed. Re-reads the card right before updating so a stale
/// snapshot (e.g. startup repair racing a user edit) cannot overwrite other
/// card fields.
Future<bool> syncAiInfoToCard(
  LingoRepository repo,
  AiWordInfo info, {
  StudyCard? card,
  String? lemma,
  bool addSupplementTag = false,
}) async {
  final seed = card ?? await findStudyCardForAiWord(repo, info, lemma: lemma);
  if (seed == null) return false;
  final target = await repo.findStudyCardByFront(seed.front) ?? seed;
  final newBack = appendAiInfoToCardBack(target.back, info);
  final tags =
      addSupplementTag &&
          info.supplements.isNotEmpty &&
          !target.tags.contains(kAiSupplementTag)
      ? [...target.tags, kAiSupplementTag]
      : target.tags;
  if (newBack == target.back && tags.length == target.tags.length) {
    return false;
  }
  await repo.updateStudyCard(target.copyWith(back: newBack, tags: tags));
  return true;
}

/// Copy-on-save hook: after a fresh AI info record is persisted, mirror
/// it into the matching card and (unless [toDictionary] is false) the
/// dictionary examples. Mnemonic saves pass `toDictionary: false` —
/// generating or editing a mnemonic must not write anything into the
/// global dictionary (its examples come from AI完善 saves only, and
/// once written stay fixed). Never throws.
Future<void> syncAiInfoAfterSave(
  LingoRepository repo,
  AiWordInfo info, {
  DictExampleStore? store,
  bool toDictionary = true,
  String? lemma,
  bool addSupplementTag = false,
}) async {
  try {
    if (toDictionary) await syncAiInfoToDictionary(info, store: store);
    await syncAiInfoToCard(
      repo,
      info,
      lemma: lemma,
      addSupplementTag: addSupplementTag,
    );
  } catch (e) {
    debugPrint('[aiinfo] sync after save failed for ${info.word}: $e');
  }
}

/// One-time-style backfill: copies every stored AI info record into the
/// dictionary examples (one batched write) and card backs. Idempotent —
/// running it on already-repaired data changes nothing — so it is safe
/// to run at startup. Returns how many words' examples were offered to
/// the dictionary store and how many card backs were updated.
Future<({int dictionaryWords, int cardsUpdated})> repairAiInfo(
  LingoRepository repo, {
  DictExampleStore? store,
}) async {
  final infos = await repo.listAiWordInfos();
  if (infos.isEmpty) return (dictionaryWords: 0, cardsUpdated: 0);

  final s = store ?? DictExampleStore.instance;
  await s.load();
  final byWord = <String, List<DictExample>>{};
  for (final info in infos) {
    final examples = aiInfoExamples(info);
    // Write-once: words already in the dictionary are left untouched.
    if (examples.isNotEmpty && s.examplesFor(info.word).isEmpty) {
      byWord[info.word] = examples;
    }
  }
  if (byWord.isNotEmpty) {
    await s.addMany(byWord);
  }

  var updated = 0;
  for (final info in infos) {
    if (await syncAiInfoToCard(repo, info)) {
      updated++;
    }
  }
  return (dictionaryWords: byWord.length, cardsUpdated: updated);
}
