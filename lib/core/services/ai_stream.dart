import 'dart:async';
import 'dart:convert';

/// Longest wait for the next SSE chunk before a streamed call gives up.
/// Tests shorten it.
Duration aiStreamIdleTimeout = const Duration(seconds: 30);

/// When set, replaces the per-call budget for the response headers. Tests
/// shorten it; null keeps each method's own timeout.
Duration? aiStreamFirstByteTimeout;

/// One streaming update for the UI. Built from the raw model output received
/// so far, so it is always safe to call with an incomplete response.
class AiStreamUpdate {
  const AiStreamUpdate({this.text = '', this.items = const [], this.raw = ''});

  /// The main human-readable field so far, cleaned with [cleanAiText]. For a
  /// reply that is not JSON, this is the cleaned raw text.
  final String text;

  /// Complete objects of the list field found so far.
  final List<Map<String, dynamic>> items;

  /// The raw model output received so far.
  final String raw;
}

typedef AiUpdateCallback = void Function(AiStreamUpdate update);

/// Lets a caller stop a streaming AI call. A cancelled call returns null.
class AiCancelToken {
  final Completer<void> _done = Completer<void>();

  bool get isCancelled => _done.isCompleted;

  /// Completes when [cancel] is called.
  Future<void> get whenCancelled => _done.future;

  void cancel() {
    if (!_done.isCompleted) _done.complete();
  }
}

/// Removes Markdown fences, bold markers and leading heading hashes.
String cleanAiText(String raw) {
  var text = raw.trim();
  text = text
      .replaceFirst(RegExp(r'^```[A-Za-z]*\s*'), '')
      .replaceFirst(RegExp(r'\s*```$'), '');
  text = text.replaceAll('**', '');
  text = text.replaceAll(RegExp(r'^[ \t]*#{1,6}[ \t]*', multiLine: true), '');
  return text.trim();
}

/// Builds the UI update for [raw]. When [textKey] or [listKey] is given the
/// model is expected to answer with JSON; otherwise the cleaned raw text is
/// the update text.
AiStreamUpdate buildAiStreamUpdate(
  String raw, {
  String? textKey,
  String? listKey,
}) {
  final isJsonMode = textKey != null || listKey != null;
  final trimmed = raw.trimLeft();
  final looksJson = trimmed.startsWith('{') || trimmed.startsWith('```');
  if (!isJsonMode || !looksJson) {
    return AiStreamUpdate(text: cleanAiText(raw), raw: raw);
  }
  final text = textKey == null
      ? ''
      : cleanAiText(partialJsonStringField(raw, textKey) ?? '');
  final items = listKey == null
      ? const <Map<String, dynamic>>[]
      : completedJsonObjects(raw, listKey);
  return AiStreamUpdate(text: text, items: items, raw: raw);
}

/// Throttles stream updates to about 30 per second and always delivers the
/// latest text. Call [add] for every chunk, [finish] when the call ends and
/// [dispose] to drop anything pending (for example when the page closes).
class AiUpdateEmitter {
  AiUpdateEmitter(this._onUpdate, {this.textKey, this.listKey});

  final AiUpdateCallback? _onUpdate;
  final String? textKey;
  final String? listKey;

  static const Duration interval = Duration(milliseconds: 34);

  String? _pending;
  DateTime? _lastEmit;
  Timer? _timer;
  bool _closed = false;

  bool get enabled => _onUpdate != null;

  /// [raw] is the full accumulated model output so far, not a delta.
  void add(String raw) {
    if (_onUpdate == null || _closed) return;
    _pending = raw;
    if (_timer != null) return;
    final last = _lastEmit;
    final wait = last == null
        ? Duration.zero
        : interval - DateTime.now().difference(last);
    if (wait <= Duration.zero) {
      _emitPending();
    } else {
      _timer = Timer(wait, () {
        _timer = null;
        _emitPending();
      });
    }
  }

  void _emitPending() {
    final raw = _pending;
    final callback = _onUpdate;
    if (raw == null || callback == null || _closed) return;
    _pending = null;
    _lastEmit = DateTime.now();
    callback(buildAiStreamUpdate(raw, textKey: textKey, listKey: listKey));
  }

  /// Delivers any pending update and stops the emitter.
  void finish() {
    _timer?.cancel();
    _timer = null;
    _emitPending();
    _closed = true;
  }

  void dispose() {
    _closed = true;
    _timer?.cancel();
    _timer = null;
    _pending = null;
  }
}

// ---------------------------------------------------------------------------
// Partial JSON helpers. They work on an incomplete JSON document and only look
// at top-level members, so nested keys with the same name are ignored.
// ---------------------------------------------------------------------------

/// Index just after the closing quote of the string starting at [start], or -1
/// if the string is not closed yet.
int _stringEnd(String raw, int start) {
  var i = start + 1;
  while (i < raw.length) {
    final c = raw.codeUnitAt(i);
    if (c == 0x5C) {
      i += 2;
      continue;
    }
    if (c == 0x22) return i;
    i++;
  }
  return -1;
}

/// Index of the bracket that closes the object or array opened at [start], or
/// -1 when it is not closed yet.
int _matchClose(String raw, int start) {
  var depth = 0;
  var i = start;
  while (i < raw.length) {
    final c = raw.codeUnitAt(i);
    if (c == 0x22) {
      final end = _stringEnd(raw, i);
      if (end == -1) return -1;
      i = end + 1;
      continue;
    }
    if (c == 0x7B || c == 0x5B) depth++;
    if (c == 0x7D || c == 0x5D) {
      depth--;
      if (depth == 0) return i;
    }
    i++;
  }
  return -1;
}

/// Index of the first character of the value of top-level [key], or -1.
int _topLevelValueStart(String raw, String key) {
  final root = raw.indexOf('{');
  if (root < 0) return -1;
  var depth = 0;
  var i = root;
  while (i < raw.length) {
    final c = raw.codeUnitAt(i);
    if (c == 0x22) {
      final end = _stringEnd(raw, i);
      if (end == -1) return -1;
      if (depth == 1 && raw.substring(i + 1, end) == key) {
        var j = end + 1;
        while (j < raw.length && _isWs(raw.codeUnitAt(j))) {
          j++;
        }
        if (j < raw.length && raw.codeUnitAt(j) == 0x3A) {
          j++;
          while (j < raw.length && _isWs(raw.codeUnitAt(j))) {
            j++;
          }
          return j < raw.length ? j : -1;
        }
      }
      i = end + 1;
      continue;
    }
    if (c == 0x7B || c == 0x5B) depth++;
    if (c == 0x7D || c == 0x5D) {
      depth--;
      if (depth == 0) return -1;
    }
    i++;
  }
  return -1;
}

bool _isWs(int c) => c == 0x20 || c == 0x0A || c == 0x0D || c == 0x09;

/// Decodes the string starting at [start] (which must be a quote), accepting
/// an unterminated string. Returns the text decoded so far: an incomplete
/// escape at the end is left out until its remaining characters arrive.
String _readPartialString(String raw, int start) {
  final out = StringBuffer();
  var i = start + 1;
  while (i < raw.length) {
    final c = raw.codeUnitAt(i);
    if (c == 0x22) break;
    if (c != 0x5C) {
      out.writeCharCode(c);
      i++;
      continue;
    }
    if (i + 1 >= raw.length) break;
    final e = raw.codeUnitAt(i + 1);
    if (e == 0x75) {
      // \uXXXX; wait for all four hex digits.
      if (i + 6 > raw.length) break;
      final code = int.tryParse(raw.substring(i + 2, i + 6), radix: 16);
      if (code != null) out.writeCharCode(code);
      i += 6;
      continue;
    }
    out.write(switch (e) {
      0x6E => '\n', // n
      0x74 => '\t', // t
      0x72 => '\r', // r
      0x62 => '\b', // b
      0x66 => '\f', // f
      _ => String.fromCharCode(e), // " \ / and unknown escapes
    });
    i += 2;
  }
  return out.toString();
}

/// The current value of the top-level string field [key] in an incomplete
/// JSON object. Returns null when the field has not started yet (or its value
/// is not a string). Escapes are decoded, a missing closing quote is accepted,
/// and text before the first `{` (such as a code fence) is ignored.
String? partialJsonStringField(String raw, String key) {
  final start = _topLevelValueStart(raw, key);
  if (start < 0 || raw.codeUnitAt(start) != 0x22) return null;
  return _readPartialString(raw, start);
}

/// The complete objects of the top-level array [key] found so far. Objects
/// that are still being written are left out, and entries that do not decode
/// as JSON objects are skipped.
List<Map<String, dynamic>> completedJsonObjects(String raw, String key) {
  final start = _topLevelValueStart(raw, key);
  if (start < 0 || raw.codeUnitAt(start) != 0x5B) return const [];
  final out = <Map<String, dynamic>>[];
  var i = start + 1;
  while (i < raw.length) {
    final c = raw.codeUnitAt(i);
    if (_isWs(c) || c == 0x2C) {
      i++;
      continue;
    }
    if (c == 0x5D) break; // end of the array
    if (c == 0x7B) {
      final end = _matchClose(raw, i);
      if (end == -1) break; // object still being written
      try {
        final decoded = jsonDecode(raw.substring(i, end + 1));
        if (decoded is Map<String, dynamic>) out.add(decoded);
      } catch (_) {}
      i = end + 1;
      continue;
    }
    if (c == 0x22) {
      final end = _stringEnd(raw, i);
      if (end == -1) break;
      i = end + 1;
      continue;
    }
    // Scalars and nested arrays are not items: skip them.
    if (c == 0x5B) {
      final end = _matchClose(raw, i);
      if (end == -1) break;
      i = end + 1;
      continue;
    }
    i++;
  }
  return out;
}

/// Best-effort extraction of top-level fields from an incomplete JSON object.
///
/// - Strings are decoded even before their closing quote arrives.
/// - Arrays include every completed object or string element seen so far.
/// - Unclosed nested objects are parsed recursively so fields like
///   `decomposition` stream incrementally too.
Map<String, dynamic> partialJsonMap(String raw) {
  final root = raw.indexOf('{');
  if (root < 0) return const {};
  final out = <String, dynamic>{};
  var i = root + 1;
  while (i < raw.length) {
    final c = raw.codeUnitAt(i);
    if (_isWs(c) || c == 0x2C) {
      i++;
      continue;
    }
    if (c == 0x7D) break;
    if (c != 0x22) {
      i++;
      continue;
    }
    final keyEnd = _stringEnd(raw, i);
    if (keyEnd == -1) break;
    String key;
    try {
      final decoded = jsonDecode(raw.substring(i, keyEnd + 1));
      key = decoded is String ? decoded : _readPartialString(raw, i);
    } catch (_) {
      key = _readPartialString(raw, i);
    }

    var j = keyEnd + 1;
    while (j < raw.length && _isWs(raw.codeUnitAt(j))) {
      j++;
    }
    if (j >= raw.length) break;
    if (raw.codeUnitAt(j) != 0x3A) {
      i = j;
      continue;
    }
    j++;
    while (j < raw.length && _isWs(raw.codeUnitAt(j))) {
      j++;
    }
    if (j >= raw.length) break;

    final vc = raw.codeUnitAt(j);
    if (vc == 0x22) {
      final vEnd = _stringEnd(raw, j);
      if (vEnd == -1) {
        out[key] = _readPartialString(raw, j);
        break;
      }
      try {
        out[key] = jsonDecode(raw.substring(j, vEnd + 1));
      } catch (_) {
        out[key] = _readPartialString(raw, j);
      }
      i = vEnd + 1;
      continue;
    }
    if (vc == 0x5B) {
      final items = <dynamic>[];
      var k = j + 1;
      var closed = false;
      while (k < raw.length) {
        final ec = raw.codeUnitAt(k);
        if (_isWs(ec) || ec == 0x2C) {
          k++;
          continue;
        }
        if (ec == 0x5D) {
          closed = true;
          k++;
          break;
        }
        if (ec == 0x7B) {
          final eEnd = _matchClose(raw, k);
          if (eEnd == -1) break;
          try {
            final decoded = jsonDecode(raw.substring(k, eEnd + 1));
            if (decoded is Map<String, dynamic>) items.add(decoded);
          } catch (_) {}
          k = eEnd + 1;
          continue;
        }
        if (ec == 0x22) {
          final eEnd = _stringEnd(raw, k);
          if (eEnd == -1) break;
          try {
            final decoded = jsonDecode(raw.substring(k, eEnd + 1));
            if (decoded is String) items.add(decoded);
          } catch (_) {}
          k = eEnd + 1;
          continue;
        }
        if (ec == 0x5B) {
          final eEnd = _matchClose(raw, k);
          if (eEnd == -1) break;
          k = eEnd + 1;
          continue;
        }
        k++;
      }
      if (items.isNotEmpty) out[key] = items;
      if (!closed) break;
      i = k;
      continue;
    }
    if (vc == 0x7B) {
      final vEnd = _matchClose(raw, j);
      if (vEnd == -1) {
        final nested = partialJsonMap(raw.substring(j));
        if (nested.isNotEmpty) out[key] = nested;
        break;
      }
      try {
        final decoded = jsonDecode(raw.substring(j, vEnd + 1));
        if (decoded is Map<String, dynamic>) out[key] = decoded;
      } catch (_) {}
      i = vEnd + 1;
      continue;
    }
    var k = j;
    while (k < raw.length &&
        raw.codeUnitAt(k) != 0x2C &&
        raw.codeUnitAt(k) != 0x7D) {
      k++;
    }
    if (k >= raw.length) break;
    i = k;
  }
  return out;
}
