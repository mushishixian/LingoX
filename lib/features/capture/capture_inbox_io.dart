import 'dart:convert';
import 'dart:io';

import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/features/capture/capture_card.dart';
import 'package:path_provider/path_provider.dart';

const _inboxName = 'capture_inbox.json';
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
    try {
      await repo.addStudyCard(
        source: 'capture',
        sourceLabel: '划词翻译',
        category: draft.category,
        front: draft.front,
        back: draft.back,
        typingAnswer: draft.typingAnswer,
        kind: draft.kind,
      );
    } on DuplicateStudyCardException {
      continue; // already a card; drop the entry silently
    }
    count++;
  }
  return count;
}
