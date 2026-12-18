import 'dart:convert';
import 'dart:io';

import 'package:lingox/core/cards/word_card_draft.dart';
import 'package:lingox/core/dictionary/ai_enrich_existing.dart';
import 'package:lingox/core/dictionary/ai_info_sync.dart';
import 'package:lingox/core/dictionary/offline_dictionary.dart';
import 'package:lingox/core/models/ai_word_info.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/features/capture/capture_card.dart';
import 'package:path_provider/path_provider.dart';

const _inboxName = 'capture_inbox.json';
const _aiInboxName = 'capture_ai_inbox.json';
const _claimedSuffix = '.importing';

/// The inbox lives in the app support directory, next to the kv store on
/// Android. [dirPath] overrides it (tests).
Future<File> _inboxFile(String? dirPath) async {
  final dir = dirPath != null
      ? Directory(dirPath)
      : await getApplicationSupportDirectory();
  return File('${dir.path}${Platform.pathSeparator}$_inboxName');
}

/// Entries of an inbox file. A missing, unreadable or non-list file gives [].
List<dynamic> _readEntries(File file) {
  try {
    if (!file.existsSync()) return [];
    final decoded = jsonDecode(file.readAsStringSync());
    return decoded is List ? List<dynamic>.from(decoded) : [];
  } catch (_) {
    return [];
  }
}

Future<File> _aiInboxFile(String? dirPath) async {
  final dir = dirPath != null
      ? Directory(dirPath)
      : await getApplicationSupportDirectory();
  return File('${dir.path}${Platform.pathSeparator}$_aiInboxName');
}

/// Appends [info] to the AI inbox. Called by the Android popup engine,
/// which must not use the kv store or the repository.
Future<void> appendCaptureAiInbox(
  AiWordInfo info,
  AiInfoKind kind, {
  String? dirPath,
}) async {
  final file = await _aiInboxFile(dirPath);
  final entries = _readEntries(file)
    ..add({
      ...info.toJson(),
      'saveKind': kind.name,
      'savedAt': DateTime.now().toUtc().toIso8601String(),
    });
  file.parent.createSync(recursive: true);
  final tmp = File('${file.path}.tmp');
  tmp.writeAsStringSync(jsonEncode(entries), flush: true);
  tmp.renameSync(file.path);
}

/// Appends [draft] to the inbox. Called by the popup engine, which must not
/// use the kv store or the repository.
Future<void> appendCaptureInbox(
  CaptureCardDraft draft, {
  String? dirPath,
}) async {
  final file = await _inboxFile(dirPath);
  final entries = _readEntries(file)
    ..add({
      ...draft.toJson(),
      'savedAt': DateTime.now().toUtc().toIso8601String(),
    });
  file.parent.createSync(recursive: true);
  // Write to a temp file and rename, so a crash never leaves a half-written
  // inbox.
  final tmp = File('${file.path}.tmp');
  tmp.writeAsStringSync(jsonEncode(entries), flush: true);
  tmp.renameSync(file.path);
}

/// Imports the inbox into [repo] and returns how many cards were added.
///
/// The inbox is claimed (renamed) and removed before any card is added, so a
/// crash can drop the rest of a batch but never add a card twice. A leftover
/// claim from an earlier crash is imported too, since it was never removed.
/// Only active on Android unless [force] is set (tests).
Future<int> importCaptureInbox(
  LingoRepository repo, {
  String? dirPath,
  bool force = false,
}) async {
  if (!force && !Platform.isAndroid) return 0;
  final file = await _inboxFile(dirPath);
  final claim = File('${file.path}$_claimedSuffix');

  if (file.existsSync()) {
    if (claim.existsSync()) {
      // Keep the leftover entries and the new ones together.
      final merged = [..._readEntries(claim), ..._readEntries(file)];
      claim.writeAsStringSync(jsonEncode(merged), flush: true);
      file.deleteSync();
    } else {
      file.renameSync(claim.path);
    }
  }
  if (!claim.existsSync()) return 0;

  final entries = _readEntries(claim);
  claim.deleteSync();

  var count = 0;
  for (final entry in entries) {
    if (entry is! Map) continue;
    final CaptureCardDraft draft;
    try {
      draft = CaptureCardDraft.fromJson(Map<String, dynamic>.from(entry));
    } catch (_) {
      continue; // malformed entry
    }
    if (draft.front.trim().isEmpty) continue;
    final added = await addWordCard(
      repo,
      draft.toWordCardDraft().copyWith(sourceLabel: '划词翻译'),
    );
    if (added == WordCardAddResult.added) count++;
    // Duplicates are already a card; drop the entry silently.
  }
  return count;
}

/// Imports AI info saved from the Android popup engine into [repo] and
/// returns how many records were merged. Merge rule (mirrors the popup's
/// own save rule): the enrich map replaces the stored one only when the
/// imported record is newer — it is AI-sourced data replacing AI data, and
/// it is pruned against the dictionary entry here so it can never overwrite
/// dictionary-present categories. Mnemonics follow the same winner: the
/// newer record's list (and manual-edit flag) replaces the older side's.
/// Same claim dance as the card
/// inbox. Only active on Android unless [force] is set (tests).
Future<int> importCaptureAiInbox(
  LingoRepository repo, {
  String? dirPath,
  bool force = false,
}) async {
  if (!force && !Platform.isAndroid) return 0;
  final file = await _aiInboxFile(dirPath);
  final claim = File('${file.path}$_claimedSuffix');

  if (file.existsSync()) {
    if (claim.existsSync()) {
      final merged = [..._readEntries(claim), ..._readEntries(file)];
      claim.writeAsStringSync(jsonEncode(merged), flush: true);
      file.deleteSync();
    } else {
      file.renameSync(claim.path);
    }
  }
  if (!claim.existsSync()) return 0;

  final entries = _readEntries(claim);
  claim.deleteSync();

  OfflineDictionary? dict;
  try {
    dict = await OfflineDictionary.instance();
  } catch (_) {
    dict = null;
  }

  var count = 0;
  final affected = <String>{};
  for (final entry in entries) {
    if (entry is! Map) continue;
    final AiWordInfo info;
    try {
      info = AiWordInfo.fromJson(Map<String, dynamic>.from(entry));
    } catch (_) {
      continue; // malformed entry
    }
    if (info.word.isEmpty) continue;
    final kind = AiInfoKind.fromName(entry['saveKind']?.toString());
    final kinds = <AiInfoKind>[
      if (kind != null)
        kind
      else ...[
        if (info.enrich.isNotEmpty) AiInfoKind.enrich,
        if (info.mnemonics.isNotEmpty || info.mnemonicsManual)
          AiInfoKind.mnemonic,
        if (info.supplements.isNotEmpty) AiInfoKind.supplement,
      ],
    ];
    if (kinds.isEmpty) continue;
    final dictEntry = dict?.lookup(info.word)?.entry;
    final ts = info.updatedAt.isNotEmpty
        ? info.updatedAt
        : DateTime.now().toUtc().toIso8601String();
    var appliedAny = false;
    for (final k in kinds) {
      final existingTs = await repo.aiKindUpdatedAt(info.word, k);
      if (existingTs.isNotEmpty && ts.compareTo(existingTs) < 0) {
        continue; // an even newer record already exists for this kind
      }
      switch (k) {
        case AiInfoKind.enrich:
          final pruned = pruneAiEnrichAgainstEntry(info.enrich, dictEntry);
          if (pruned.isNotEmpty) {
            await repo.saveAiEnrich(info.word, pruned, updatedAt: ts);
            appliedAny = true;
          }
        case AiInfoKind.mnemonic:
          final list = [
            for (final m in info.mnemonics)
              if (m.trim().isNotEmpty) m.trim(),
          ];
          if (list.isNotEmpty || info.mnemonicsManual) {
            await repo.saveAiMnemonic(
              info.word,
              list,
              manual: info.mnemonicsManual,
              updatedAt: ts,
            );
            appliedAny = true;
          }
        case AiInfoKind.supplement:
          final text = info.supplements.isNotEmpty
              ? normalizeAiSupplementText(info.supplements.last)
              : '';
          if (text.isNotEmpty) {
            await repo.saveAiSupplement(info.word, text, updatedAt: ts);
            appliedAny = true;
          }
      }
    }
    if (appliedAny) {
      count++;
      affected.add(info.word);
    }
  }
  for (final word in affected) {
    final aggregate = await repo.getAiWordInfo(word);
    if (aggregate == null) continue;
    final entry = dict?.lookup(word)?.entry;
    await syncAiInfoAfterSave(
      repo,
      aggregate,
      lemma: entry?.word,
      addSupplementTag: aggregate.supplements.isNotEmpty,
    );
  }
  return count;
}
