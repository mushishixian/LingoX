import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/core/tts/local_tts_catalog.dart';
import 'package:lingox/core/tts/local_tts_models.dart';
import 'package:path/path.dart' as p;

const _chunkSize = 16384;

/// A small model zip: two text files and a 200 KB binary so that resume and
/// chunked streaming are actually exercised.
/// Incompressible, so the zip stays well above the 100000-byte resume point.
Uint8List _bigBytes() {
  final random = Random(7);
  return Uint8List.fromList(List.generate(200000, (_) => random.nextInt(256)));
}

List<int> _buildZip() {
  final big = _bigBytes();
  final archive = Archive()
    ..addFile(ArchiveFile('alpha.txt', 5, utf8.encode('alpha')))
    ..addFile(ArchiveFile('sub/beta.txt', 4, utf8.encode('beta')))
    ..addFile(ArchiveFile('big.bin', big.length, big));
  return ZipEncoder().encode(archive);
}

LocalTtsCatalog _catalog(List<int> zip, {String? sha}) {
  return parseLocalTtsCatalog(
    jsonEncode({
      'version': 1,
      'baseUrl': 'https://files.test/tts/',
      'models': [
        {
          'id': 'kokoro',
          'kind': 'kokoro',
          'name': 'Kokoro',
          'descriptionZh': '测试模型',
          'license': 'Apache-2.0',
          'sampleRate': 24000,
          'lexicons': {'en-US': 'lexicon-us.txt'},
          'defaultVoice': 'af_heart',
          'voices': [
            {'id': 'af_heart', 'sid': 0, 'labelZh': 'Heart', 'accent': 'en-US'},
          ],
          'packages': {
            'android': {
              'file': 'kokoro.zip',
              'bytes': zip.length,
              'sha256': sha ?? sha256.convert(zip).toString(),
              'installedBytes': 1,
            },
          },
        },
      ],
    }),
  );
}

/// Serves [zip] like a static file host. Honours Range unless told not to, and
/// can stall after the first chunk to simulate a slow connection.
class _FakeServer {
  _FakeServer(this.zip, {this.honourRange = true, this.stallAfterFirst = false});

  final List<int> zip;
  final bool honourRange;
  final bool stallAfterFirst;
  final List<String?> ranges = [];

  late final http.Client client = MockClient.streaming((request, body) async {
    ranges.add(request.headers['Range']);
    var start = 0;
    var status = 200;
    final range = request.headers['Range'];
    if (honourRange && range != null) {
      start = int.parse(range.split('=').last.split('-').first);
      status = 206;
    }
    final bytes = zip.sublist(start);
    return http.StreamedResponse(
      _chunks(bytes),
      status,
      contentLength: bytes.length,
    );
  });

  Stream<List<int>> _chunks(List<int> bytes) async* {
    var first = true;
    for (var i = 0; i < bytes.length; i += _chunkSize) {
      yield bytes.sublist(i, min(i + _chunkSize, bytes.length));
      if (first && stallAfterFirst) {
        await Completer<void>().future;
      }
      first = false;
    }
  }
}

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 400 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue, reason: 'condition was never reached');
}

void main() {
  late Directory tmp;
  late Directory root;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('tts_models_test');
    root = Directory(p.join(tmp.path, 'models'));
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  LocalTtsModelManager manager(LocalTtsCatalog catalog, http.Client client) =>
      LocalTtsModelManager(
        catalog: catalog,
        rootDir: () async => root,
        client: client,
        platformKey: 'android',
      );

  File partFile() => File(p.join(root.path, 'kokoro.zip.part'));
  Directory modelDir() => Directory(p.join(root.path, 'kokoro'));

  void expectExtracted(List<int> zip) {
    expect(File(p.join(modelDir().path, 'alpha.txt')).readAsStringSync(),
        'alpha');
    expect(File(p.join(modelDir().path, 'sub', 'beta.txt')).readAsStringSync(),
        'beta');
    expect(
      File(p.join(modelDir().path, 'big.bin')).readAsBytesSync(),
      _bigBytes(),
    );
    expect(
      File(p.join(modelDir().path, '.installed')).readAsStringSync(),
      sha256.convert(zip).toString(),
    );
  }

  test('full download installs and extracts with the marker', () async {
    final zip = _buildZip();
    final server = _FakeServer(zip);
    final m = manager(_catalog(zip), server.client);

    await m.download('kokoro');

    expect(m.statusOf('kokoro').state, LocalTtsInstallState.installed);
    expect(m.isInstalled('kokoro'), isTrue);
    expect(server.ranges, [null]);
    expect(partFile().existsSync(), isFalse);
    expect((await m.installedDir('kokoro'))!.path, modelDir().path);
    expectExtracted(zip);
  });

  test('a second download call while one runs is ignored', () async {
    final zip = _buildZip();
    final server = _FakeServer(zip);
    final m = manager(_catalog(zip), server.client);

    await Future.wait([m.download('kokoro'), m.download('kokoro')]);

    expect(server.ranges, hasLength(1));
    expect(m.isInstalled('kokoro'), isTrue);
  });

  test('resumes from a partial file with a Range request', () async {
    final zip = _buildZip();
    const done = 100000;
    await root.create(recursive: true);
    await partFile().writeAsBytes(zip.sublist(0, done));
    final server = _FakeServer(zip);
    final m = manager(_catalog(zip), server.client);

    await m.download('kokoro');

    expect(server.ranges.single, 'bytes=$done-');
    expect(m.isInstalled('kokoro'), isTrue);
    expectExtracted(zip);
  });

  test('a server that ignores Range restarts and still installs', () async {
    final zip = _buildZip();
    const done = 100000;
    await root.create(recursive: true);
    await partFile().writeAsBytes(zip.sublist(0, done));
    final server = _FakeServer(zip, honourRange: false);
    final m = manager(_catalog(zip), server.client);

    await m.download('kokoro');

    expect(server.ranges.single, 'bytes=$done-');
    expect(m.isInstalled('kokoro'), isTrue);
    expectExtracted(zip);
  });

  test('a checksum mismatch fails and deletes the partial file', () async {
    final zip = _buildZip();
    final server = _FakeServer(zip);
    final m = manager(_catalog(zip, sha: '0' * 64), server.client);

    await m.download('kokoro');

    final status = m.statusOf('kokoro');
    expect(status.state, LocalTtsInstallState.failed);
    expect(status.error, '文件校验失败，请重新下载');
    expect(partFile().existsSync(), isFalse);
    expect(modelDir().existsSync(), isFalse);
  });

  test('delete removes the model and its files', () async {
    final zip = _buildZip();
    final m = manager(_catalog(zip), _FakeServer(zip).client);
    await m.download('kokoro');
    expect(modelDir().existsSync(), isTrue);

    await m.delete('kokoro');

    expect(m.statusOf('kokoro').state, LocalTtsInstallState.notInstalled);
    expect(modelDir().existsSync(), isFalse);
    expect(partFile().existsSync(), isFalse);
  });

  test('refresh on a fresh manager detects an installed model', () async {
    final zip = _buildZip();
    final first = manager(_catalog(zip), _FakeServer(zip).client);
    await first.download('kokoro');

    final fresh = manager(_catalog(zip), _FakeServer(zip).client);
    expect(fresh.isInstalled('kokoro'), isFalse);
    await fresh.refresh();

    expect(fresh.isInstalled('kokoro'), isTrue);
    expect(await fresh.installedDir('kokoro'), isNotNull);
  });

  test('cancel mid-way keeps the partial file for resume', () async {
    final zip = _buildZip();
    final server = _FakeServer(zip, stallAfterFirst: true);
    final m = manager(_catalog(zip), server.client);

    final download = m.download('kokoro');
    await _until(() => m.statusOf('kokoro').receivedBytes > 0);
    m.cancel('kokoro');
    await download;

    final status = m.statusOf('kokoro');
    expect(status.state, LocalTtsInstallState.notInstalled);
    expect(status.receivedBytes, greaterThan(0));
    expect(partFile().lengthSync(), status.receivedBytes);
    expect(m.isInstalled('kokoro'), isFalse);
  });
}
