import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:lingox/core/crash/crash_http_client.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/services/anki_lingox_model.dart';

const String kAnkiConnectUnreachableMessage =
    '无法连接 AnkiConnect：请先打开 Anki，并确认已安装 AnkiConnect 插件（2055492159）';

class AnkiConnectException implements Exception {
  final String message;

  const AnkiConnectException(this.message);

  @override
  String toString() => message;
}

class AnkiModelInfo {
  final String name;
  final int id;
  final List<String> fields;

  const AnkiModelInfo({
    required this.name,
    required this.id,
    required this.fields,
  });
}

/// Minimal HTTP client for the AnkiConnect add-on (API version 6).
class AnkiConnectClient {
  AnkiConnectClient({http.Client? httpClient})
    : _http = httpClient ?? CrashBreadcrumbClient(http.Client());

  static const int apiVersion = 6;
  static const Duration _normalTimeout = Duration(seconds: 8);
  static const Duration _multiTimeout = Duration(seconds: 60);

  final http.Client _http;

  /// AnkiConnect is only reachable from desktop builds.
  static bool get isSupportedPlatform {
    if (kIsWeb) return false;
    return switch (defaultTargetPlatform) {
      TargetPlatform.windows ||
      TargetPlatform.macOS ||
      TargetPlatform.linux => true,
      _ => false,
    };
  }

  static String baseUrl(AppSettings s) =>
      s.ankiConnectUrl.trim().replaceAll(RegExp(r'/+$'), '');

  /// Calls a single AnkiConnect action. Throws [AnkiConnectException].
  Future<dynamic> invoke(
    AppSettings s,
    String action, [
    Map<String, dynamic>? params,
  ]) {
    return _send(s, {
      'action': action,
      'version': apiVersion,
      'params': params ?? {},
    }, _normalTimeout);
  }

  /// Batches several actions in one `multi` call. Each item carries its own
  /// result or error, in the same order as [actions].
  Future<List<({dynamic result, String? error})>> multi(
    AppSettings s,
    List<({String action, Map<String, dynamic> params})> actions,
  ) async {
    if (actions.isEmpty) return const [];
    final raw = await _send(s, {
      'action': 'multi',
      'version': apiVersion,
      'params': {
        'actions': [
          for (final a in actions)
            {'action': a.action, 'version': apiVersion, 'params': a.params},
        ],
      },
    }, _multiTimeout);
    if (raw is! List || raw.length != actions.length) {
      throw const AnkiConnectException('AnkiConnect 返回的批量结果格式错误');
    }
    return [
      for (final item in raw)
        if (item is Map)
          (result: item['result'], error: item['error']?.toString())
        else
          (result: null, error: '无法解析 AnkiConnect 返回值'),
    ];
  }

  Future<int> version(AppSettings s) async {
    final v = await invoke(s, 'version');
    if (v is num) return v.toInt();
    throw const AnkiConnectException('AnkiConnect 返回的版本号格式错误');
  }

  Future<List<String>> deckNames(AppSettings s) async {
    final decks = await invoke(s, 'deckNames');
    return _stringList(decks);
  }

  /// Loads every note type with its field names, sorted by name.
  Future<List<AnkiModelInfo>> loadModels(AppSettings s) async {
    final raw = await invoke(s, 'modelNamesAndIds');
    if (raw is! Map) {
      throw const AnkiConnectException('AnkiConnect 返回的笔记模板格式错误');
    }
    final entries = raw.entries
        .map((e) => (name: e.key.toString(), id: (e.value as num).toInt()))
        .toList();
    if (entries.isEmpty) return const [];

    final fieldResults = await multi(s, [
      for (final e in entries)
        (action: 'modelFieldNames', params: {'modelName': e.name}),
    ]);

    final models = <AnkiModelInfo>[
      for (var i = 0; i < entries.length; i++)
        AnkiModelInfo(
          name: entries[i].name,
          id: entries[i].id,
          fields: fieldResults[i].error == null
              ? _stringList(fieldResults[i].result)
              : const [],
        ),
    ]..sort((a, b) => a.name.compareTo(b.name));
    return models;
  }

  Future<List<String>> modelFieldNames(AppSettings s, String model) async {
    final fields = await invoke(s, 'modelFieldNames', {'modelName': model});
    return _stringList(fields);
  }

  /// Creates the [kLingoxModelName] note type, or brings an existing one up
  /// to date (missing fields, templates and CSS). Returns true when created.
  Future<bool> ensureLingoxModel(AppSettings s) async {
    final names = _stringList(await invoke(s, 'modelNames'));
    if (!names.contains(kLingoxModelName)) {
      await invoke(s, 'createModel', {
        'modelName': kLingoxModelName,
        'inOrderFields': kLingoxModelFields,
        'css': kLingoxCss,
        'isCloze': false,
        'cardTemplates': [
          {
            'Name': kLingoxTemplateName,
            'Front': kLingoxFrontTemplate,
            'Back': kLingoxBackTemplate,
          },
        ],
      });
      return true;
    }

    final existing = await modelFieldNames(s, kLingoxModelName);
    var count = existing.length;
    for (var i = 0; i < kLingoxModelFields.length; i++) {
      final field = kLingoxModelFields[i];
      if (existing.contains(field)) continue;
      await invoke(s, 'modelFieldAdd', {
        'modelName': kLingoxModelName,
        'fieldName': field,
        'index': i < count ? i : count,
      });
      count++;
    }
    await invoke(s, 'updateModelTemplates', {
      'model': {
        'name': kLingoxModelName,
        'templates': {
          kLingoxTemplateName: {
            'Front': kLingoxFrontTemplate,
            'Back': kLingoxBackTemplate,
          },
        },
      },
    });
    await invoke(s, 'updateModelStyling', {
      'model': {'name': kLingoxModelName, 'css': kLingoxCss},
    });
    return false;
  }

  List<String> _stringList(dynamic raw) {
    if (raw is! List) return const [];
    return raw.map((e) => e.toString()).toList();
  }

  Future<dynamic> _send(
    AppSettings s,
    Map<String, dynamic> payload,
    Duration timeout,
  ) async {
    final key = s.ankiConnectKey.trim();
    final body = {...payload, if (key.isNotEmpty) 'key': key};

    final http.Response res;
    try {
      res = await _http
          .post(
            Uri.parse(baseUrl(s)),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(timeout);
    } on http.ClientException {
      // Covers socket-level failures (connection refused, Anki not running).
      throw const AnkiConnectException(kAnkiConnectUnreachableMessage);
    } on TimeoutException {
      throw const AnkiConnectException(kAnkiConnectUnreachableMessage);
    }

    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw AnkiConnectException('AnkiConnect HTTP ${res.statusCode}');
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(res.body);
    } catch (_) {
      throw const AnkiConnectException('AnkiConnect 返回的不是有效 JSON');
    }
    if (decoded is! Map) {
      throw const AnkiConnectException('AnkiConnect 返回格式错误');
    }
    final error = decoded['error'];
    if (error != null) throw AnkiConnectException(error.toString());
    return decoded['result'];
  }
}
