import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:lingox/core/crash/crash_http_client.dart';
import 'package:path/path.dart' as p;

import 'local_tts_catalog.dart';

/// Marker file inside an installed model folder; holds the installed sha256.
const kLocalTtsInstalledMarker = '.installed';

const _notifyInterval = Duration(milliseconds: 150);

/// Where a model is in its install lifecycle.
enum LocalTtsInstallState {
  notInstalled,
  downloading,
  verifying,
  extracting,
  installed,
  failed,
}

/// What the UI needs to show for one model.
class LocalTtsModelStatus {
  const LocalTtsModelStatus({
    required this.state,
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.error,
  });

  final LocalTtsInstallState state;

  /// Bytes of the download on disk, including bytes kept from earlier tries.
  final int receivedBytes;

  /// Size of the download, or 0 when unknown.
  final int totalBytes;

  /// A short Chinese message when [state] is [LocalTtsInstallState.failed].
  final String? error;

  /// Download progress from 0 to 1, or null when the total is unknown.
  double? get progress => totalBytes > 0
      ? (receivedBytes / totalBytes).clamp(0.0, 1.0).toDouble()
      : null;
}

/// Downloads, verifies, extracts and removes offline voice models. Each model
/// lives in `<root>/<id>/`; a partial download waits in `<root>/<id>.zip.part`
/// so it can resume. Never throws: problems are reported through [statusOf].
class LocalTtsModelManager extends ChangeNotifier {
  /// [rootDir] is where models live. [client] and [platformKey] default to a
  /// new [http.Client] and [localTtsPlatformKey].
  LocalTtsModelManager({
    required LocalTtsCatalog catalog,
    required Future<Directory> Function() rootDir,
    http.Client? client,
    String? platformKey,
  }) : _catalog = catalog,
       _rootDir = rootDir,
       _client = client ?? CrashBreadcrumbClient(http.Client()),
       _ownsClient = client == null,
       _platformKey = platformKey ?? localTtsPlatformKey();

  final LocalTtsCatalog _catalog;
  final Future<Directory> Function() _rootDir;
  final http.Client _client;
  final bool _ownsClient;
  final String? _platformKey;

  final Map<String, LocalTtsModelStatus> _status = {};
  final Map<String, _ActiveDownload> _active = {};
  bool _disposed = false;

  /// Catalog models that have a package for this platform.
  List<LocalTtsModel> get models => [
    for (final m in _catalog.models)
      if (_packageOf(m) != null) m,
  ];

  /// The status of model [id]. Call [refresh] first to learn about models
  /// installed by an earlier run.
  LocalTtsModelStatus statusOf(String id) =>
      _status[id] ??
      const LocalTtsModelStatus(state: LocalTtsInstallState.notInstalled);

  /// Whether model [id] is installed and ready.
  bool isInstalled(String id) =>
      statusOf(id).state == LocalTtsInstallState.installed;

  /// The folder of installed model [id], or null when it is not installed.
  Future<Directory?> installedDir(String id) async {
    if (!isInstalled(id)) return null;
    return Directory(p.join((await _rootDir()).path, id));
  }

  /// Reads the install markers and partial downloads on disk. Models with a
  /// download in progress are left alone.
  Future<void> refresh() async {
    try {
      final root = (await _rootDir()).path;
      for (final model in models) {
        if (_active.containsKey(model.id)) continue;
        final package = _packageOf(model)!;
        final marker = File(p.join(root, model.id, kLocalTtsInstalledMarker));
        if (await marker.exists() &&
            (await marker.readAsString()).trim() == package.sha256) {
          _status[model.id] = LocalTtsModelStatus(
            state: LocalTtsInstallState.installed,
            receivedBytes: package.bytes,
            totalBytes: package.bytes,
          );
        } else {
          _status[model.id] = LocalTtsModelStatus(
            state: LocalTtsInstallState.notInstalled,
            receivedBytes: await _partLength(_partFile(root, model.id)),
            totalBytes: package.bytes,
          );
        }
      }
      _notify();
    } catch (e) {
      debugPrint('[tts] refresh failed: $e');
    }
  }

  /// Downloads and installs model [id]. A second call while it runs is
  /// ignored. Resumes from a partial download when one exists.
  Future<void> download(String id) async {
    final model = _catalog.byId(id);
    final package = model == null ? null : _packageOf(model);
    if (model == null || package == null) {
      _set(id, const LocalTtsModelStatus(
        state: LocalTtsInstallState.failed,
        error: '当前平台没有可下载的语音模型',
      ));
      return;
    }
    if (_active.containsKey(id) || isInstalled(id)) return;

    final active = _ActiveDownload();
    _active[id] = active;
    try {
      await _run(model, package, active);
    } catch (e) {
      _set(id, LocalTtsModelStatus(
        state: LocalTtsInstallState.failed,
        error: '下载失败：$e',
      ));
    } finally {
      _active.remove(id);
      active.finish();
    }
  }

  /// Stops the download of model [id]. The partial file is kept so a later
  /// [download] can resume it. Does nothing when no download is running.
  void cancel(String id) => _active[id]?.cancel();

  /// Removes model [id], its partial download and any leftovers. Cancels a
  /// running download first.
  Future<void> delete(String id) async {
    try {
      final active = _active[id];
      if (active != null) {
        active.cancel();
        await active.finished;
      }
      final root = (await _rootDir()).path;
      await _deleteDir(Directory(p.join(root, id)));
      await _deleteDir(Directory(p.join(root, '$id.tmp')));
      await _deleteFile(_partFile(root, id));
      _set(id, const LocalTtsModelStatus(
        state: LocalTtsInstallState.notInstalled,
      ));
    } catch (e) {
      _set(id, LocalTtsModelStatus(
        state: LocalTtsInstallState.failed,
        error: '删除失败：$e',
      ));
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final active in _active.values) {
      active.cancel();
    }
    if (_ownsClient) _client.close();
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _set(String id, LocalTtsModelStatus status) {
    _status[id] = status;
    _notify();
  }

  LocalTtsPackage? _packageOf(LocalTtsModel model) {
    final key = _platformKey;
    return key == null ? null : model.packageFor(key);
  }

  Future<void> _run(
    LocalTtsModel model,
    LocalTtsPackage package,
    _ActiveDownload active,
  ) async {
    final root = (await _rootDir()).path;
    await Directory(root).create(recursive: true);
    final part = _partFile(root, model.id);

    _set(model.id, LocalTtsModelStatus(
      state: LocalTtsInstallState.downloading,
      receivedBytes: await _partLength(part),
      totalBytes: package.bytes,
    ));
    try {
      if (await _partLength(part) < package.bytes) {
        await _fetch(model.id, _catalog.urlFor(package), part, package, active);
      }
    } catch (e) {
      _set(model.id, LocalTtsModelStatus(
        state: LocalTtsInstallState.failed,
        receivedBytes: await _partLength(part),
        totalBytes: package.bytes,
        error: '下载失败：$e',
      ));
      return;
    }

    final received = await _partLength(part);
    if (active.cancelled) {
      _set(model.id, LocalTtsModelStatus(
        state: LocalTtsInstallState.notInstalled,
        receivedBytes: received,
        totalBytes: package.bytes,
      ));
      return;
    }

    _set(model.id, LocalTtsModelStatus(
      state: LocalTtsInstallState.verifying,
      receivedBytes: received,
      totalBytes: package.bytes,
    ));
    final problem = await _verify(part, package);
    if (problem != null) {
      await _deleteFile(part);
      _set(model.id, LocalTtsModelStatus(
        state: LocalTtsInstallState.failed,
        totalBytes: package.bytes,
        error: problem,
      ));
      return;
    }

    _set(model.id, LocalTtsModelStatus(
      state: LocalTtsInstallState.extracting,
      receivedBytes: package.bytes,
      totalBytes: package.bytes,
    ));
    await _install(model.id, root, part, package);
  }

  /// Streams [url] into [part], appending on 206 and restarting on 200.
  Future<void> _fetch(
    String id,
    Uri url,
    File part,
    LocalTtsPackage package,
    _ActiveDownload active,
  ) async {
    var received = await _partLength(part);
    final request = http.Request('GET', url);
    if (received > 0) request.headers['Range'] = 'bytes=$received-';
    final response = await _client.send(request);

    final resumed = response.statusCode == 206;
    if (!resumed && response.statusCode != 200) {
      await response.stream.drain<void>();
      throw HttpException('HTTP ${response.statusCode}');
    }
    if (!resumed) received = 0;

    final sink = part.openWrite(
      mode: resumed ? FileMode.append : FileMode.write,
    );
    final body = Completer<void>();
    var lastNotify = DateTime.fromMillisecondsSinceEpoch(0);
    final sub = response.stream.listen(
      (chunk) {
        sink.add(chunk);
        received += chunk.length;
        final now = DateTime.now();
        if (now.difference(lastNotify) >= _notifyInterval) {
          lastNotify = now;
          _set(id, LocalTtsModelStatus(
            state: LocalTtsInstallState.downloading,
            receivedBytes: received,
            totalBytes: package.bytes,
          ));
        }
      },
      onError: (Object e, StackTrace s) {
        if (!body.isCompleted) body.completeError(e, s);
      },
      onDone: () {
        if (!body.isCompleted) body.complete();
      },
      cancelOnError: true,
    );
    active.onCancel = () {
      if (!body.isCompleted) body.complete();
      sub.cancel();
    };
    try {
      await body.future;
    } finally {
      active.onCancel = null;
      unawaited(sub.cancel());
      await sink.close();
    }
  }

  /// Checks size and sha256. Returns a message for the user, or null when the
  /// file is good.
  Future<String?> _verify(File part, LocalTtsPackage package) async {
    try {
      if (await part.length() != package.bytes) {
        return '文件校验失败，请重新下载';
      }
      final digest = await sha256.bind(part.openRead()).first;
      if (digest.toString() != package.sha256.toLowerCase()) {
        return '文件校验失败，请重新下载';
      }
      return null;
    } catch (e) {
      return '下载失败：$e';
    }
  }

  /// Extracts [part] into `<id>.tmp`, swaps it in as `<id>`, writes the marker
  /// and removes the partial file.
  Future<void> _install(
    String id,
    String root,
    File part,
    LocalTtsPackage package,
  ) async {
    final tmp = Directory(p.join(root, '$id.tmp'));
    final dest = Directory(p.join(root, id));
    final zipPath = part.path;
    final tmpPath = tmp.path;
    try {
      await _deleteDir(tmp);
      await Isolate.run(() => _extractZipTo(zipPath, tmpPath));
      await _deleteDir(dest);
      await tmp.rename(dest.path);
      await File(p.join(dest.path, kLocalTtsInstalledMarker))
          .writeAsString(package.sha256);
      await _deleteFile(part);
      _set(id, LocalTtsModelStatus(
        state: LocalTtsInstallState.installed,
        receivedBytes: package.bytes,
        totalBytes: package.bytes,
      ));
    } catch (e) {
      await _deleteDir(tmp);
      await _deleteFile(part);
      _set(id, LocalTtsModelStatus(
        state: LocalTtsInstallState.failed,
        totalBytes: package.bytes,
        error: '解压失败：$e',
      ));
    }
  }
}

class _ActiveDownload {
  bool cancelled = false;
  void Function()? onCancel;
  final Completer<void> _finished = Completer<void>();

  /// Completes when the download call has returned.
  Future<void> get finished => _finished.future;

  void finish() {
    if (!_finished.isCompleted) _finished.complete();
  }

  void cancel() {
    cancelled = true;
    onCancel?.call();
  }
}

/// Extracts [zipPath] into [outDir]. Runs in a separate isolate. Entries that
/// would land outside [outDir] are rejected.
Future<void> _extractZipTo(String zipPath, String outDir) async {
  final input = InputFileStream(zipPath);
  try {
    final archive = ZipDecoder().decodeStream(input);
    await Directory(outDir).create(recursive: true);
    for (final entry in archive) {
      if (entry.isSymbolicLink) continue;
      final target = p.normalize(p.join(outDir, entry.name));
      if (!p.isWithin(outDir, target)) {
        throw FormatException('unsafe path ${entry.name}');
      }
      if (entry.isFile) {
        await Directory(p.dirname(target)).create(recursive: true);
        final out = OutputFileStream(target);
        try {
          entry.writeContent(out);
        } finally {
          await out.close();
        }
      } else {
        await Directory(target).create(recursive: true);
      }
    }
  } finally {
    await input.close();
  }
}

File _partFile(String root, String id) => File(p.join(root, '$id.zip.part'));

Future<int> _partLength(File part) async =>
    await part.exists() ? await part.length() : 0;

Future<void> _deleteFile(File f) async {
  if (await f.exists()) await f.delete();
}

Future<void> _deleteDir(Directory d) async {
  if (await d.exists()) await d.delete(recursive: true);
}
