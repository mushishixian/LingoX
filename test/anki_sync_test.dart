import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/anki_connect_client.dart';
import 'package:lingox/core/services/anki_fields.dart';
import 'package:lingox/core/services/anki_lingox_model.dart';
import 'package:lingox/core/services/anki_sync_service.dart';

class _AnkiError implements Exception {
  final String message;
  _AnkiError(this.message);
}

typedef FakeNote = ({
  String model,
  Map<String, String> fields,
  List<String> tags,
});

/// In-memory stand-in for the AnkiConnect add-on (API version 6).
class FakeAnki {
  final Set<String> decks = {'Default'};
  final Map<String, List<String>> models = {
    'Basic': ['Front', 'Back', 'Extra'],
  };
  final Map<int, FakeNote> notes = {};
  final List<Map<String, dynamic>> requests = [];
  final List<Map<String, dynamic>> subActions = [];
  int _nextId = 1000;
  bool offline = false;

  late final http.Client client = MockClient(_handle);

  int addRaw(String model, Map<String, String> fields) {
    final id = _nextId++;
    notes[id] = (model: model, fields: fields, tags: const []);
    return id;
  }

  Future<http.Response> _handle(http.Request req) async {
    if (offline) throw http.ClientException('Connection refused', req.url);
    final body = jsonDecode(req.body) as Map<String, dynamic>;
    requests.add(body);
    try {
      final result = _dispatch(
        body['action'] as String,
        (body['params'] as Map? ?? {}).cast<String, dynamic>(),
        body['version'],
      );
      return http.Response(jsonEncode({'result': result, 'error': null}), 200);
    } on _AnkiError catch (e) {
      return http.Response(
        jsonEncode({'result': null, 'error': e.message}),
        200,
      );
    }
  }

  dynamic _dispatch(String action, Map<String, dynamic> p, Object? version) {
    if (version != 6) throw _AnkiError('unsupported version: $version');
    switch (action) {
      case 'version':
        return 6;
      case 'createDeck':
        decks.add(p['deck'] as String);
        return 1;
      case 'modelNamesAndIds':
        return {
          for (final name in models.keys)
            name: models.keys.toList().indexOf(name) + 1,
        };
      case 'modelFieldNames':
        final name = p['modelName'] as String;
        final fields = models[name];
        if (fields == null) throw _AnkiError('model was not found: $name');
        return fields;
      case 'notesInfo':
        return [
          for (final id in (p['notes'] as List).cast<int>())
            if (notes.containsKey(id))
              {
                'noteId': id,
                'modelName': notes[id]!.model,
                'tags': notes[id]!.tags,
                'fields': {
                  for (final e in notes[id]!.fields.entries)
                    e.key: {'value': e.value, 'order': 0},
                },
              }
            else
              <String, dynamic>{},
        ];
      case 'addNote':
        return _addNote((p['note'] as Map).cast<String, dynamic>());
      case 'updateNote':
        final note = (p['note'] as Map).cast<String, dynamic>();
        final id = note['id'] as int;
        final existing = notes[id];
        if (existing == null) throw _AnkiError('Note was not found: $id');
        notes[id] = (
          model: existing.model,
          fields: (note['fields'] as Map).cast<String, String>(),
          tags: (note['tags'] as List).cast<String>(),
        );
        return null;
      case 'deleteNotes':
        for (final id in (p['notes'] as List).cast<int>()) {
          notes.remove(id);
        }
        return null;
      case 'modelNames':
        return models.keys.toList();
      case 'createModel':
        final name = p['modelName'] as String;
        if (models.containsKey(name)) {
          throw _AnkiError('Model name already exists');
        }
        models[name] = List<String>.from(p['inOrderFields'] as List);
        return {'id': 1, 'name': name};
      case 'modelFieldAdd':
        final name = p['modelName'] as String;
        final fields = models[name];
        if (fields == null) throw _AnkiError('model was not found: $name');
        final index = (p['index'] as int?) ?? fields.length;
        fields.insert(index.clamp(0, fields.length), p['fieldName'] as String);
        return null;
      case 'updateModelTemplates':
      case 'updateModelStyling':
        return null;
      case 'multi':
        return [
          for (final a in (p['actions'] as List).cast<Map>())
            _subAction(a.cast<String, dynamic>()),
        ];
      default:
        throw _AnkiError('unsupported action: $action');
    }
  }

  Map<String, dynamic> _subAction(Map<String, dynamic> a) {
    subActions.add(a);
    try {
      final result = _dispatch(
        a['action'] as String,
        (a['params'] as Map? ?? {}).cast<String, dynamic>(),
        a['version'],
      );
      return {'result': result, 'error': null};
    } on _AnkiError catch (e) {
      return {'result': null, 'error': e.message};
    }
  }

  int _addNote(Map<String, dynamic> note) {
    final deck = note['deckName'] as String;
    if (!decks.contains(deck)) throw _AnkiError('deck was not found: $deck');
    final model = note['modelName'] as String;
    final order = models[model];
    if (order == null) throw _AnkiError('model was not found: $model');
    final fields = (note['fields'] as Map).cast<String, String>();
    final first = fields[order.first] ?? '';
    if (first.isEmpty) {
      throw _AnkiError('cannot create note because it is empty');
    }
    final options = (note['options'] as Map?) ?? {};
    if (options['allowDuplicate'] != true) {
      for (final n in notes.values) {
        if (n.model == model && n.fields[order.first] == first) {
          throw _AnkiError('cannot create note because it is a duplicate');
        }
      }
    }
    final id = _nextId++;
    notes[id] = (
      model: model,
      fields: fields,
      tags: (note['tags'] as List).cast<String>(),
    );
    return id;
  }
}

AppSettings _settings({String key = ''}) => AppSettings(
  ankiConnectUrl: 'http://127.0.0.1:8765/',
  ankiConnectKey: key,
  ankiDeck: 'LingoX',
  ankiModel: 'Basic',
  ankiModelFields: const ['Front', 'Back', 'Extra'],
  ankiFieldMap: const {
    'Front': 'front',
    'Back': 'back',
    'Extra': 'originalText',
  },
  ankiExtraTags: 'LingoX',
);

class _Harness {
  _Harness() {
    fake = FakeAnki();
    repo = LocalFallbackRepository.inMemory();
    service = AnkiSyncService(
      repository: repo,
      client: AnkiConnectClient(httpClient: fake.client),
    );
  }

  late final FakeAnki fake;
  late final LocalFallbackRepository repo;
  late final AnkiSyncService service;

  Future<StudyCard> card({
    required String front,
    String back = '',
    List<String> tags = const [],
    String originalText = '',
  }) => repo.addStudyCard(
    source: 'manual',
    sourceLabel: 'test',
    category: WritingIssueCategory.grammar,
    front: front,
    back: back,
    tags: tags,
    originalText: originalText,
  );

  Future<StudyCard> reload(int id) async =>
      (await repo.listStudyCards()).firstWhere((c) => c.id == id);
}

void main() {
  test(
    '(a) pending card is added with escaped fields, tags and noteId',
    () async {
      final h = _Harness();
      await h.repo.init();
      final card = await h.card(
        front: 'a<b',
        back: 'x & y\nline2',
        tags: const ['vocab word'],
        originalText: 'orig',
      );

      final report = await h.service.sync(_settings());

      expect(report.ok, isTrue);
      expect(report.added, 1);
      final synced = await h.reload(card.id);
      expect(synced.ankiSyncStatus, 'synced');
      expect(synced.ankiNoteId, isNotNull);
      final note = h.fake.notes[synced.ankiNoteId]!;
      expect(note.model, 'Basic');
      expect(note.fields, {
        'Front': 'a&lt;b',
        'Back': 'x &amp; y<br>line2',
        'Extra': 'orig',
      });
      expect(note.tags, ['vocab_word', 'LingoX']);
      expect(
        h.fake.subActions.every((a) => a['version'] == 6),
        isTrue,
        reason: 'every multi sub-action must carry version 6',
      );
    },
  );

  test(
    '(b2) pending card that already has a note id updates, never duplicates',
    () async {
      final h = _Harness();
      await h.repo.init();
      final card = await h.card(front: 'hello', back: 'hi');
      await h.service.sync(_settings());
      final noteId = (await h.reload(card.id)).ankiNoteId!;
      await h.repo.setStudyCardAnkiState(card.id, status: 'pending');

      final report = await h.service.sync(_settings());

      expect(report.ok, isTrue);
      expect(report.added, 0);
      expect(report.updated, 1);
      expect(h.fake.notes.length, 1);
      final after = await h.reload(card.id);
      expect(after.ankiNoteId, noteId);
      expect(after.ankiSyncStatus, 'synced');
    },
  );

  test('(b) dirty card updates its existing note', () async {
    final h = _Harness();
    await h.repo.init();
    final card = await h.card(front: 'hello', back: 'hi');
    await h.service.sync(_settings());
    final first = await h.reload(card.id);

    await h.repo.updateStudyCard(first.copyWith(back: 'hey'));
    expect((await h.reload(card.id)).ankiSyncStatus, 'dirty');

    final report = await h.service.sync(_settings());

    expect(report.updated, 1);
    expect(report.recreated, 0);
    final after = await h.reload(card.id);
    expect(after.ankiSyncStatus, 'synced');
    expect(after.ankiNoteId, first.ankiNoteId);
    expect(h.fake.notes[first.ankiNoteId]!.fields['Back'], 'hey');
  });

  test(
    '(c) dirty card whose note is gone is recreated with a new id',
    () async {
      final h = _Harness();
      await h.repo.init();
      final card = await h.card(front: 'gone', back: 'b');
      await h.service.sync(_settings());
      final oldId = (await h.reload(card.id)).ankiNoteId!;

      h.fake.notes.remove(oldId);
      await h.repo.updateStudyCard((await h.reload(card.id)));

      final report = await h.service.sync(_settings());

      expect(report.recreated, 1);
      expect(report.updated, 0);
      final after = await h.reload(card.id);
      expect(after.ankiSyncStatus, 'synced');
      expect(after.ankiNoteId, isNot(oldId));
      expect(h.fake.notes[after.ankiNoteId]!.fields['Front'], 'gone');
    },
  );

  test('(d) deleted synced card is removed from Anki via tombstone', () async {
    final h = _Harness();
    await h.repo.init();
    final card = await h.card(front: 'bye', back: 'b');
    await h.service.sync(_settings());
    final noteId = (await h.reload(card.id)).ankiNoteId!;

    await h.repo.deleteStudyCard(card.id);
    expect(await h.repo.listPendingAnkiDeletions(), [noteId]);

    final report = await h.service.sync(_settings());

    expect(report.deleted, 1);
    expect(h.fake.notes.containsKey(noteId), isFalse);
    expect(await h.repo.listPendingAnkiDeletions(), isEmpty);
  });

  test('(d2) deleting with deleteInAnki false leaves no tombstone', () async {
    final h = _Harness();
    await h.repo.init();
    final card = await h.card(front: 'keep', back: 'b');
    await h.service.sync(_settings());

    await h.repo.deleteStudyCard(card.id, deleteInAnki: false);

    expect(await h.repo.listPendingAnkiDeletions(), isEmpty);
  });

  test('(e) duplicate is reported and the other cards still sync', () async {
    final h = _Harness();
    await h.repo.init();
    h.fake.addRaw('Basic', {'Front': 'dup', 'Back': 'existing'});
    final dup = await h.card(front: 'dup', back: 'new');
    final ok = await h.card(front: 'fresh', back: 'ok');

    final report = await h.service.sync(_settings());

    expect(report.added, 1);
    expect(report.ok, isFalse);
    expect(report.failures, hasLength(1));
    expect(report.failures.single.card, 'dup');
    expect(report.failures.single.error, 'Anki 中已有重复笔记');

    final dupAfter = await h.reload(dup.id);
    expect(dupAfter.ankiSyncStatus, 'pending');
    expect(dupAfter.ankiNoteId, isNull);
    expect((await h.reload(ok.id)).ankiSyncStatus, 'synced');
  });

  test(
    '(f) connection refused raises the friendly AnkiConnect message',
    () async {
      final h = _Harness();
      await h.repo.init();
      await h.card(front: 'x', back: 'y');
      h.fake.offline = true;

      await expectLater(
        h.service.sync(_settings()),
        throwsA(
          isA<AnkiConnectException>().having(
            (e) => e.message,
            'message',
            '无法连接 AnkiConnect：请先打开 Anki，并确认已安装 AnkiConnect 插件（2055492159）',
          ),
        ),
      );
    },
  );

  test('(f2) API key is sent only when configured', () async {
    final h = _Harness();
    await h.repo.init();
    await h.service.sync(_settings());
    expect(h.fake.requests.first.containsKey('key'), isFalse);
    expect(h.fake.requests.first['version'], 6);

    h.fake.requests.clear();
    await h.service.sync(_settings(key: 'secret'));
    expect(h.fake.requests.first['key'], 'secret');
  });

  test('(g) suggestFieldMap heuristics', () {
    expect(suggestFieldMap(['Front', 'Back']), {
      'Front': 'front',
      'Back': 'back',
    });
    expect(suggestFieldMap(['正面', '背面', '拼写']), {
      '正面': 'front',
      '背面': 'back',
      '拼写': 'typingAnswer',
    });
    expect(suggestFieldMap(['Text', 'Extra']), {
      'Text': 'front',
      'Extra': 'back',
    });
    expect(suggestFieldMap(['Alpha', 'Beta', 'Gamma']), {
      'Alpha': 'front',
      'Beta': 'back',
    });
  });

  test('(h) markAllSyncedCardsDirty only touches synced cards', () async {
    final h = _Harness();
    await h.repo.init();
    final a = await h.card(front: 'a');
    final b = await h.card(front: 'b');
    await h.card(front: 'c');
    await h.repo.setStudyCardAnkiState(a.id, noteId: 1, status: 'synced');
    await h.repo.setStudyCardAnkiState(b.id, noteId: 2, status: 'synced');

    final count = await h.repo.markAllSyncedCardsDirty();

    expect(count, 2);
    final cards = await h.repo.listStudyCards();
    expect(cards.where((c) => c.ankiSyncStatus == 'dirty').length, 2);
    expect(cards.where((c) => c.ankiSyncStatus == 'pending').length, 1);
  });

  List<Map<String, dynamic>> actionCalls(_Harness h, String action) => [
    for (final r in h.fake.requests)
      if (r['action'] == action) r,
  ];

  test('(i) ensureLingoxModel creates the LingoX model when absent', () async {
    final h = _Harness();
    await h.repo.init();
    final client = AnkiConnectClient(httpClient: h.fake.client);

    final created = await client.ensureLingoxModel(_settings());

    expect(created, isTrue);
    final create = actionCalls(h, 'createModel').single['params'] as Map;
    expect(create['modelName'], kLingoxModelName);
    expect(create['inOrderFields'], kLingoxModelFields);
    expect(create['isCloze'], isFalse);
    final templates = create['cardTemplates'] as List;
    expect(templates, hasLength(1));
    final front = (templates.single as Map)['Front'] as String;
    expect(front, contains('{{type:TypeAnswer}}'));
    expect(front, contains('{{#TypeAnswer}}'));
    expect(h.fake.models[kLingoxModelName], kLingoxModelFields);
  });

  test('(i2) ensureLingoxModel on an existing model only updates it', () async {
    final h = _Harness();
    await h.repo.init();
    final client = AnkiConnectClient(httpClient: h.fake.client);
    await client.ensureLingoxModel(_settings());
    h.fake.requests.clear();

    final created = await client.ensureLingoxModel(_settings());

    expect(created, isFalse);
    expect(actionCalls(h, 'createModel'), isEmpty);
    expect(actionCalls(h, 'updateModelTemplates'), hasLength(1));
    expect(actionCalls(h, 'updateModelStyling'), hasLength(1));
    expect(actionCalls(h, 'modelFieldAdd'), isEmpty);
  });

  test('(i3) existing LingoX model missing Source gets the field added', () async {
    final h = _Harness();
    await h.repo.init();
    h.fake.models[kLingoxModelName] = [
      'Front',
      'Back',
      'TypeAnswer',
      'Original',
      'Suggestion',
    ];
    final client = AnkiConnectClient(httpClient: h.fake.client);

    final created = await client.ensureLingoxModel(_settings());

    expect(created, isFalse);
    final adds = actionCalls(h, 'modelFieldAdd');
    expect(adds, hasLength(1));
    expect(adds.single['params'], {
      'modelName': kLingoxModelName,
      'fieldName': 'Source',
      'index': 5,
    });
    expect(h.fake.models[kLingoxModelName], kLingoxModelFields);
  });

  test('(i4) kLingoxFieldMap covers the model fields with valid columns', () {
    expect(kLingoxFieldMap.keys.toList(), kLingoxModelFields);
    final columns = kAnkiColumns.map((c) => c.key);
    for (final key in kLingoxFieldMap.values) {
      expect(columns, contains(key));
    }
  });

  test('(j) LingoX sync puts the typing answer into TypeAnswer', () async {
    final h = _Harness();
    await h.repo.init();
    final client = AnkiConnectClient(httpClient: h.fake.client);
    await client.ensureLingoxModel(_settings());
    final card = await h.repo.addStudyCard(
      source: 'manual',
      sourceLabel: 'test',
      category: WritingIssueCategory.grammar,
      front: 'take off the coat',
      back: 'to remove',
      typingAnswer: 'take off',
    );
    final lingoxSettings = _settings().copyWith(
      ankiModel: kLingoxModelName,
      ankiModelFields: kLingoxModelFields,
      ankiFieldMap: kLingoxFieldMap,
    );

    final report = await h.service.sync(lingoxSettings);

    expect(report.ok, isTrue);
    final synced = await h.reload(card.id);
    final note = h.fake.notes[synced.ankiNoteId]!;
    expect(note.model, kLingoxModelName);
    expect(note.fields['TypeAnswer'], 'take off');
  });

  test('AppSettings round-trips the Anki fields through JSON', () {
    final s = _settings(key: 'k').copyWith(ankiAllowDuplicate: true);
    final back = AppSettings.fromJson(s.toJson());
    expect(back.ankiConnectUrl, s.ankiConnectUrl);
    expect(back.ankiConnectKey, 'k');
    expect(back.ankiDeck, 'LingoX');
    expect(back.ankiModel, 'Basic');
    expect(back.ankiModelFields, ['Front', 'Back', 'Extra']);
    expect(back.ankiFieldMap['Extra'], 'originalText');
    expect(back.ankiExtraTags, 'LingoX');
    expect(back.ankiAllowDuplicate, isTrue);
    expect(const AppSettings().ankiConnectUrl, 'http://127.0.0.1:8765');
  });
}
