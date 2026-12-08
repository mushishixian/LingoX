import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The bundled manifest of offline voice models (built by tools/).
const kLocalTtsCatalogAsset = 'assets/tts/tts_models.json';

final _loadedByBundle = Expando<Future<LocalTtsCatalog>>('local tts catalog');

/// One speaker of a model. [sid] is the speaker index inside the model.
class LocalTtsVoice {
  const LocalTtsVoice({
    required this.id,
    required this.sid,
    required this.labelZh,
    required this.accent,
  });

  factory LocalTtsVoice.fromJson(Map<String, dynamic> json) => LocalTtsVoice(
    id: _string(json, 'id'),
    sid: _int(json, 'sid'),
    labelZh: _string(json, 'labelZh'),
    accent: _string(json, 'accent'),
  );

  final String id;
  final int sid;
  final String labelZh;

  /// Accent key used to pick a pronunciation lexicon, such as `en-US`.
  final String accent;
}

/// The downloadable file for one platform.
class LocalTtsPackage {
  const LocalTtsPackage({
    required this.file,
    required this.bytes,
    required this.sha256,
    required this.installedBytes,
  });

  factory LocalTtsPackage.fromJson(Map<String, dynamic> json) =>
      LocalTtsPackage(
        file: _string(json, 'file'),
        bytes: _int(json, 'bytes'),
        sha256: _string(json, 'sha256'),
        installedBytes: _int(json, 'installedBytes'),
      );

  /// File name relative to the catalog base URL.
  final String file;

  /// Size of the download in bytes.
  final int bytes;

  /// Lowercase hex SHA-256 of the download.
  final String sha256;

  /// Size on disk once extracted.
  final int installedBytes;
}

/// A voice model that can run offline.
class LocalTtsModel {
  const LocalTtsModel({
    required this.id,
    required this.kind,
    required this.name,
    required this.descriptionZh,
    required this.license,
    required this.sampleRate,
    required this.lexicons,
    required this.defaultVoice,
    required this.voices,
    required this.packages,
  });

  /// Parses one model entry. Throws [FormatException] when a required field
  /// is missing or has the wrong type, or when the model has no voices.
  factory LocalTtsModel.fromJson(Map<String, dynamic> json) {
    final voices = _list(json, 'voices')
        .map((v) => LocalTtsVoice.fromJson(_map(v, 'voices')))
        .toList(growable: false);
    if (voices.isEmpty) {
      throw FormatException('model ${json['id']} has no voices');
    }
    return LocalTtsModel(
      id: _string(json, 'id'),
      kind: _string(json, 'kind'),
      name: _string(json, 'name'),
      descriptionZh: _string(json, 'descriptionZh'),
      license: _string(json, 'license'),
      sampleRate: _int(json, 'sampleRate'),
      lexicons: _stringMap(json, 'lexicons'),
      defaultVoice: _string(json, 'defaultVoice'),
      voices: List.unmodifiable(voices),
      packages: {
        for (final e in _map(json['packages'], 'packages').entries)
          e.key: LocalTtsPackage.fromJson(_map(e.value, 'packages.${e.key}')),
      },
    );
  }

  final String id;
  final String kind;
  final String name;
  final String descriptionZh;
  final String license;
  final int sampleRate;

  /// Lexicon file name per accent, such as `en-US` -> `lexicon-us.txt`.
  final Map<String, String> lexicons;
  final String defaultVoice;

  /// Never empty.
  final List<LocalTtsVoice> voices;

  /// Download package per platform key (`android`, `windows`).
  final Map<String, LocalTtsPackage> packages;

  /// The package for [platformKey], or null when this model has none.
  LocalTtsPackage? packageFor(String platformKey) => packages[platformKey];

  /// The voice with [id]. An unknown id falls back to [defaultVoice], then to
  /// the first voice.
  LocalTtsVoice voiceOrDefault(String id) {
    for (final v in voices) {
      if (v.id == id) return v;
    }
    for (final v in voices) {
      if (v.id == defaultVoice) return v;
    }
    return voices.first;
  }

  /// The lexicon file name for [accent]. Falls back to `en-US`, then to the
  /// first lexicon. Returns an empty string when the model has no lexicons.
  String lexiconFor(String accent) {
    final exact = lexicons[accent];
    if (exact != null) return exact;
    final us = lexicons['en-US'];
    if (us != null) return us;
    return lexicons.values.isEmpty ? '' : lexicons.values.first;
  }
}

/// The whole manifest: every model plus the base URL the packages live under.
class LocalTtsCatalog {
  const LocalTtsCatalog({
    required this.version,
    required this.baseUrl,
    required this.models,
  });

  /// A catalog with no models, used when the asset is missing or broken.
  static final empty = LocalTtsCatalog(
    version: 0,
    baseUrl: '',
    models: const [],
  );

  final int version;
  final String baseUrl;
  final List<LocalTtsModel> models;

  /// The model with [id], or null.
  LocalTtsModel? byId(String id) {
    for (final m in models) {
      if (m.id == id) return m;
    }
    return null;
  }

  /// Where [p] is downloaded from.
  Uri urlFor(LocalTtsPackage p) {
    final base = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/';
    return Uri.parse('$base${p.file}');
  }
}

/// Parses a manifest. A model that fails to parse is skipped with a log line;
/// a broken top level throws [FormatException].
LocalTtsCatalog parseLocalTtsCatalog(String raw) {
  final root = _map(jsonDecode(raw), 'catalog');
  final models = <LocalTtsModel>[];
  for (final entry in _list(root, 'models')) {
    try {
      models.add(LocalTtsModel.fromJson(_map(entry, 'models')));
    } on FormatException catch (e) {
      debugPrint('[tts] skipping model: ${e.message}');
    }
  }
  return LocalTtsCatalog(
    version: _int(root, 'version'),
    baseUrl: _string(root, 'baseUrl'),
    models: List.unmodifiable(models),
  );
}

/// Loads the bundled manifest. Never throws: a missing or broken asset is
/// logged and the catalog is [LocalTtsCatalog.empty]. Loaded once per bundle.
Future<LocalTtsCatalog> loadLocalTtsCatalog({AssetBundle? bundle}) {
  final source = bundle ?? rootBundle;
  return _loadedByBundle[source] ??= _load(source);
}

Future<LocalTtsCatalog> _load(AssetBundle source) async {
  try {
    return parseLocalTtsCatalog(await source.loadString(kLocalTtsCatalogAsset));
  } catch (e) {
    debugPrint('[tts] skipping $kLocalTtsCatalogAsset: $e');
    return LocalTtsCatalog.empty;
  }
}

/// The package key for this platform: `android`, `windows`, or null when
/// offline TTS is not offered (other desktop platforms and the web).
String? localTtsPlatformKey({TargetPlatform? platform, bool isWeb = kIsWeb}) {
  if (isWeb) return null;
  switch (platform ?? defaultTargetPlatform) {
    case TargetPlatform.android:
      return 'android';
    case TargetPlatform.windows:
      return 'windows';
    default:
      return null;
  }
}

String _string(Map<String, dynamic> json, String key) {
  final v = json[key];
  if (v is String) return v;
  throw FormatException('missing or invalid string "$key"');
}

int _int(Map<String, dynamic> json, String key) {
  final v = json[key];
  if (v is int) return v;
  throw FormatException('missing or invalid int "$key"');
}

List<dynamic> _list(Map<String, dynamic> json, String key) {
  final v = json[key];
  if (v is List) return v;
  throw FormatException('missing or invalid list "$key"');
}

Map<String, String> _stringMap(Map<String, dynamic> json, String key) {
  final m = _map(json[key], key);
  return {
    for (final e in m.entries) e.key: _asString(e.value, '$key.${e.key}'),
  };
}

String _asString(Object? v, String name) {
  if (v is String) return v;
  throw FormatException('invalid string "$name"');
}

Map<String, dynamic> _map(Object? v, String name) {
  if (v is Map<String, dynamic>) return v;
  if (v is Map) return v.cast<String, dynamic>();
  throw FormatException('invalid object "$name"');
}
