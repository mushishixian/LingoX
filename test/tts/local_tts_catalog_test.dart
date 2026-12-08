import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/tts/local_tts_catalog.dart';

const _manifest = '''
{"version":1,"baseUrl":"https://pb.example.test/lingox/tts/",
 "models":[{"id":"kokoro","kind":"kokoro","name":"Kokoro","descriptionZh":"测试","license":"Apache-2.0","sampleRate":24000,
   "lexicons":{"en-US":"lexicon-us.txt","en-GB":"lexicon-gb.txt"},"defaultVoice":"af_heart",
   "voices":[{"id":"af_heart","sid":3,"labelZh":"Heart","accent":"en-US"},
             {"id":"bf_emma","sid":7,"labelZh":"Emma","accent":"en-GB"}],
   "packages":{"android":{"file":"kokoro-v1_0-int8.zip","bytes":123,"sha256":"ab","installedBytes":456},
               "windows":{"file":"kokoro-v1_0-fp32.zip","bytes":1,"sha256":"cd","installedBytes":2}}}]}
''';

const _brokenModel = '''
{"id":"broken","kind":"kokoro","name":"Broken"}
''';

void main() {
  group('parseLocalTtsCatalog', () {
    test('parses top level and model fields', () {
      final catalog = parseLocalTtsCatalog(_manifest);
      expect(catalog.version, 1);
      expect(catalog.baseUrl, 'https://pb.example.test/lingox/tts/');
      expect(catalog.models, hasLength(1));

      final kokoro = catalog.byId('kokoro')!;
      expect(kokoro.name, 'Kokoro');
      expect(kokoro.sampleRate, 24000);
      expect(kokoro.lexicons['en-GB'], 'lexicon-gb.txt');
      expect(kokoro.defaultVoice, 'af_heart');
      expect(kokoro.voices.map((v) => v.sid), [3, 7]);
      expect(kokoro.voices.first.labelZh, 'Heart');
      expect(kokoro.voices.first.accent, 'en-US');
      expect(catalog.byId('missing'), isNull);
    });

    test('skips a model with missing fields and keeps the others', () {
      final raw = _manifest.replaceFirst(
        '"models":[',
        '"models":[$_brokenModel,',
      );
      final catalog = parseLocalTtsCatalog(raw);
      expect(catalog.models.map((m) => m.id), ['kokoro']);
    });

    test('a model without voices is skipped', () {
      final root = jsonDecode(_manifest) as Map<String, dynamic>;
      final model = (root['models'] as List).first as Map<String, dynamic>;
      model['voices'] = <Object>[];
      expect(parseLocalTtsCatalog(jsonEncode(root)).models, isEmpty);
    });

    test('a broken top level throws FormatException', () {
      expect(
        () => parseLocalTtsCatalog('{"version":1}'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('LocalTtsModel', () {
    final model = parseLocalTtsCatalog(_manifest).byId('kokoro')!;

    test('packageFor returns the platform package or null', () {
      expect(model.packageFor('android')!.file, 'kokoro-v1_0-int8.zip');
      expect(model.packageFor('windows')!.installedBytes, 2);
      expect(model.packageFor('linux'), isNull);
    });

    test('voiceOrDefault uses the id, then the default, then the first', () {
      expect(model.voiceOrDefault('bf_emma').sid, 7);
      expect(model.voiceOrDefault('nobody').id, 'af_heart');

      final noDefault = LocalTtsModel.fromJson({
        ...model.toJsonForTest(),
        'defaultVoice': 'gone',
      });
      expect(noDefault.voiceOrDefault('gone').id, 'af_heart');
    });

    test('lexiconFor uses the exact accent, then en-US, then the first', () {
      expect(model.lexiconFor('en-GB'), 'lexicon-gb.txt');
      expect(model.lexiconFor('en-AU'), 'lexicon-us.txt');

      final onlyGb = LocalTtsModel.fromJson({
        ...model.toJsonForTest(),
        'lexicons': {'en-GB': 'lexicon-gb.txt'},
      });
      expect(onlyGb.lexiconFor('en-AU'), 'lexicon-gb.txt');
    });
  });

  test('urlFor joins the base URL and the package file', () {
    final catalog = parseLocalTtsCatalog(_manifest);
    final pkg = catalog.byId('kokoro')!.packageFor('android')!;
    expect(
      catalog.urlFor(pkg).toString(),
      'https://pb.example.test/lingox/tts/kokoro-v1_0-int8.zip',
    );
  });

  group('localTtsPlatformKey', () {
    test('android and windows have keys', () {
      expect(
        localTtsPlatformKey(platform: TargetPlatform.android, isWeb: false),
        'android',
      );
      expect(
        localTtsPlatformKey(platform: TargetPlatform.windows, isWeb: false),
        'windows',
      );
    });

    test('linux and web have none', () {
      expect(
        localTtsPlatformKey(platform: TargetPlatform.linux, isWeb: false),
        isNull,
      );
      expect(
        localTtsPlatformKey(platform: TargetPlatform.android, isWeb: true),
        isNull,
      );
    });
  });

  test('loadLocalTtsCatalog falls back to empty when the asset is missing',
      () async {
    final catalog = await loadLocalTtsCatalog(bundle: _ThrowingBundle());
    expect(catalog.models, isEmpty);
  });
}

class _ThrowingBundle extends CachingAssetBundle {
  @override
  Future<String> loadString(String key, {bool cache = true}) =>
      Future.error(FlutterError('no such asset: $key'));

  @override
  Future<ByteData> load(String key) => Future.error(StateError('unused'));
}

extension on LocalTtsModel {
  /// The fields of this model as the manifest JSON, for building variants.
  Map<String, dynamic> toJsonForTest() => {
    'id': id,
    'kind': kind,
    'name': name,
    'descriptionZh': descriptionZh,
    'license': license,
    'sampleRate': sampleRate,
    'lexicons': lexicons,
    'defaultVoice': defaultVoice,
    'voices': [
      for (final v in voices)
        {'id': v.id, 'sid': v.sid, 'labelZh': v.labelZh, 'accent': v.accent},
    ],
    'packages': {
      for (final e in packages.entries)
        e.key: {
          'file': e.value.file,
          'bytes': e.value.bytes,
          'sha256': e.value.sha256,
          'installedBytes': e.value.installedBytes,
        },
    },
  };
}
