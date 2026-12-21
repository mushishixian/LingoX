import 'dart:async';
import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:lingox/core/crash/crash_http_client.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;

import 'changelog.dart';
import 'update_files.dart';
import 'update_manifest.dart';

/// Where `latest.json`, `latest.json.sig` and the installers are served.
const kUpdateBaseUrl = 'https://pb.mushishixian.space/lingox/';

/// Raw 32-byte Ed25519 public key that verifies `latest.json.sig`.
const kUpdatePublicKeyBase64 = 'lqeg04Ws0lptDpzvv8ENYTnDQRcjXrXFtGLWY0NCGnQ=';

/// Changelog file next to latest.json (same base URL).
const kChangelogFileName = 'changelog.json';

/// The copy of the changelog bundled with the app (Flutter asset path).
const kBundledChangelogAsset = 'docs/changelog.json';

/// Automatic checks run at most this often.
const kUpdateCheckInterval = Duration(hours: 12);

/// Message for a manifest whose signature does not verify.
const kUpdateSignatureError = '更新信息校验失败';

/// Result of [UpdateService.check].
sealed class UpdateCheckResult {
  const UpdateCheckResult();
}

class UpdateUpToDate extends UpdateCheckResult {
  const UpdateUpToDate();
}

class UpdateAvailable extends UpdateCheckResult {
  final UpdateManifest manifest;
  const UpdateAvailable(this.manifest);
}

class UpdateCheckError extends UpdateCheckResult {
  final String message;
  const UpdateCheckError(this.message);
}

/// The platform has no in-app update (not Android or Windows).
class UpdateUnsupported extends UpdateCheckResult {
  const UpdateUnsupported();
}

/// What happened after a download was verified and handed to the OS.
enum UpdateInstallOutcome {
  /// Android: the system package installer was opened.
  started,
  /// Android: the "install unknown apps" permission is missing; its settings
  /// page was opened. The user must return and tap again.
  needsPermission,
  /// Windows: the installer was started detached; the app should exit now.
  windowsStarted,
}

/// A user-facing update failure (download, verification or install).
class UpdateException implements Exception {
  final String message;
  const UpdateException(this.message);

  @override
  String toString() => message;
}

/// The user cancelled the download.
class UpdateCancelled extends UpdateException {
  const UpdateCancelled() : super('已取消下载');
}

/// Whether an automatic check is due: never checked, the last check is
/// unparseable, the last check is in the future (clock change) or at least
/// [kUpdateCheckInterval] ago.
bool shouldAutoCheckUpdate(String lastCheckIso, DateTime now) {
  final last = DateTime.tryParse(lastCheckIso);
  if (last == null) return true;
  final elapsed = now.difference(last);
  return elapsed < Duration.zero || elapsed >= kUpdateCheckInterval;
}

typedef UpdateProcessStarter =
    Future<void> Function(String executable, List<String> arguments);

/// Checks, downloads and installs app updates for Android and Windows.
///
/// Every dependency that touches the platform is injectable for tests:
/// [client], [publicKeyBase64], [baseUrl], [platform], [tempRoot],
/// [channel] (Android `lingox/update`), [startDetached] (Windows installer)
/// and [exitApp].
class UpdateService extends ChangeNotifier {
  final http.Client _client;
  final bool _ownsClient;
  final String _publicKeyBase64;
  final Uri _baseUri;
  final TargetPlatform? _platformOverride;
  final Future<String> Function()? _tempRootOverride;
  final MethodChannel _channel;
  final UpdateProcessStarter? _startDetachedOverride;
  final void Function()? _exitOverride;
  final UpdateFiles _files;
  final Future<String> Function() _bundledChangelog;
  final Duration timeout;

  UpdateService({
    http.Client? client,
    String publicKeyBase64 = kUpdatePublicKeyBase64,
    String baseUrl = kUpdateBaseUrl,
    TargetPlatform? platform,
    Future<String> Function()? tempRoot,
    MethodChannel? channel,
    UpdateProcessStarter? startDetached,
    void Function()? exitApp,
    UpdateFiles files = const UpdateFiles(),
    Future<String> Function()? bundledChangelog,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? CrashBreadcrumbClient(http.Client()),
       _ownsClient = client == null,
       _publicKeyBase64 = publicKeyBase64,
       _baseUri = Uri.parse(baseUrl),
       _platformOverride = platform,
       _tempRootOverride = tempRoot,
       _channel = channel ?? const MethodChannel('lingox/update'),
       _startDetachedOverride = startDetached,
       _exitOverride = exitApp,
       _files = files,
       _bundledChangelog = bundledChangelog ??
           (() => rootBundle.loadString(kBundledChangelogAsset));

  Future<List<ChangelogEntry>>? _changelogFuture;

  /// Version history, newest first: `changelog.json` from the update server,
  /// or the copy bundled with the app when the server is unreachable or
  /// returns something unreadable. Cached for the session unless [refresh].
  /// The entries are display-only text.
  Future<List<ChangelogEntry>> loadChangelog({bool refresh = false}) {
    if (refresh || _changelogFuture == null) {
      _changelogFuture = _fetchChangelog();
    }
    return _changelogFuture!;
  }

  Future<List<ChangelogEntry>> _fetchChangelog() async {
    try {
      final response = await _client
          .get(_baseUri.resolve(kChangelogFileName))
          .timeout(timeout);
      if (response.statusCode == 200) {
        return parseChangelog(utf8.decode(response.bodyBytes));
      }
    } catch (_) {
      // Fall through to the bundled copy.
    }
    try {
      return parseChangelog(await _bundledChangelog());
    } catch (_) {
      return const [];
    }
  }

  /// The platform checked against (defaultTargetPlatform unless injected).
  TargetPlatform get platform => _platformOverride ?? defaultTargetPlatform;

  /// In-app updates exist on Android and Windows only.
  bool get supported =>
      !kIsWeb &&
      (platform == TargetPlatform.android || platform == TargetPlatform.windows);

  Future<({String version, int build})>? _versionFuture;

  /// Installed version and build number, from package_info_plus (cached).
  Future<({String version, int build})> currentVersion() =>
      _versionFuture ??= () async {
        final info = await PackageInfo.fromPlatform();
        return (
          version: info.version,
          build: int.tryParse(info.buildNumber) ?? 0,
        );
      }();

  bool _checking = false;
  bool get checking => _checking;

  UpdateManifest? _pendingPrompt;

  /// A newer manifest found by a non-manual check that has not been shown
  /// yet. The shell shows a prompt for it and calls [consumePrompt].
  UpdateManifest? get pendingPrompt => _pendingPrompt;

  void consumePrompt() {
    _pendingPrompt = null;
  }

  /// Fetches and verifies `latest.json`, then compares build numbers.
  /// Non-manual checks record a newer manifest as [pendingPrompt].
  Future<UpdateCheckResult> check({bool manual = false}) async {
    if (!supported) return const UpdateUnsupported();
    _checking = true;
    notifyListeners();
    UpdateCheckResult result;
    try {
      result = await _check();
    } catch (_) {
      result = const UpdateCheckError('检查更新失败');
    } finally {
      _checking = false;
      notifyListeners();
    }
    if (!manual && result is UpdateAvailable) {
      _pendingPrompt = result.manifest;
      notifyListeners();
    }
    return result;
  }

  Future<UpdateCheckResult> _check() async {
    final http.Response json;
    final http.Response sig;
    try {
      json = await _client.get(_baseUri.resolve('latest.json')).timeout(timeout);
      sig = await _client
          .get(_baseUri.resolve('latest.json.sig'))
          .timeout(timeout);
    } on TimeoutException {
      return const UpdateCheckError('连接更新服务器超时');
    } catch (_) {
      return const UpdateCheckError('无法连接更新服务器');
    }
    if (json.statusCode != 200 || sig.statusCode != 200) {
      return UpdateCheckError('无法获取更新信息（HTTP ${json.statusCode}）');
    }
    // The signature covers the raw bytes, so verify before parsing.
    if (!await _verify(json.bodyBytes, sig.body)) {
      return const UpdateCheckError(kUpdateSignatureError);
    }
    final UpdateManifest manifest;
    try {
      manifest = UpdateManifest.parse(utf8.decode(json.bodyBytes));
    } on FormatException {
      return const UpdateCheckError('更新信息格式错误');
    }
    final current = await currentVersion();
    if (manifest.build <= current.build) return const UpdateUpToDate();
    // A release may ship one platform only (release.sh --skip-windows /
    // --skip-android): the other platform simply has nothing new.
    if (manifest.artifactFor(platform) == null) return const UpdateUpToDate();
    return UpdateAvailable(manifest);
  }

  Future<bool> _verify(List<int> message, String signatureBase64) async {
    try {
      final signature = base64Decode(signatureBase64.trim());
      final publicKey = SimplePublicKey(
        base64Decode(_publicKeyBase64),
        type: KeyPairType.ed25519,
      );
      return await Ed25519().verify(
        message,
        signature: Signature(signature, publicKey: publicKey),
      );
    } catch (_) {
      return false;
    }
  }

  bool _downloading = false;
  bool _cancelRequested = false;
  double? _downloadProgress;

  bool get downloading => _downloading;

  /// 0..1 while downloading, otherwise null.
  double? get downloadProgress => _downloadProgress;

  void cancelDownload() {
    if (_downloading) _cancelRequested = true;
  }

  /// Installer location for Windows: `%LOCALAPPDATA%\Programs\LingoX`.
  String? get windowsInstallDir {
    final base = _files.localAppData;
    if (base == null || base.isEmpty) return null;
    return p.join(base, 'Programs', 'LingoX');
  }

  /// False when the exe runs from somewhere other than [windowsInstallDir]
  /// (a dev build or an unzipped folder); the installer then installs a copy
  /// there.
  bool get runningFromInstallDir {
    final dir = windowsInstallDir;
    final exe = _files.executablePath;
    if (dir == null || exe.isEmpty) return false;
    return exe.toLowerCase().startsWith(dir.toLowerCase());
  }

  /// Downloads [manifest]'s installer for this platform with progress,
  /// verifies size and SHA-256, then installs it. An installer a previous
  /// attempt already downloaded and verified is reused, not downloaded
  /// again. Throws [UpdateException] (or [UpdateCancelled]) with a
  /// user-facing message on failure.
  Future<UpdateInstallOutcome> downloadAndInstall(UpdateManifest manifest) async {
    final artifact = manifest.artifactFor(platform);
    if (!supported || artifact == null) {
      throw const UpdateException('当前平台没有可用的安装包');
    }
    if (_downloading) throw const UpdateException('正在下载更新');
    _downloading = true;
    _cancelRequested = false;
    _downloadProgress = 0;
    notifyListeners();
    try {
      final file = await _download(artifact);
      return await _install(file);
    } finally {
      _downloading = false;
      _downloadProgress = null;
      notifyListeners();
    }
  }

  Future<String> _updatesDir() async {
    final root = await (_tempRootOverride?.call() ?? _files.tempRoot());
    return p.join(
      root,
      platform == TargetPlatform.android ? 'updates' : 'LingoX-updates',
    );
  }

  Future<String> _download(UpdateArtifact artifact) async {
    final dir = await _updatesDir();
    await _files.ensureDir(dir);
    final url = Uri.parse(artifact.url);
    final name = url.pathSegments.isEmpty ? 'update.bin' : url.pathSegments.last;
    final target = p.join(dir, name);
    final part = '$target.part';

    // A previous attempt may already have downloaded and verified this
    // exact installer (versioned, immutable filename): the Android
    // permission round-trip ends here, and tapping update again must go
    // straight to installing instead of downloading the same file once
    // more.
    if (await _isVerifiedDownload(target, artifact)) {
      _downloadProgress = 1.0;
      notifyListeners();
      return target;
    }
    await _files.delete(target);
    await _files.delete(part);

    final http.StreamedResponse response;
    try {
      response = await _client.send(http.Request('GET', url)).timeout(timeout);
    } catch (_) {
      throw const UpdateException('下载失败，请检查网络');
    }
    if (response.statusCode != 200) {
      await response.stream.drain<void>().catchError((_) {});
      throw UpdateException('下载失败（HTTP ${response.statusCode}）');
    }

    final int received;
    try {
      received = await _files.writeChunks(
        part,
        response.stream,
        onBytes: (total) {
          _downloadProgress = artifact.size <= 0
              ? 0
              : (total / artifact.size).clamp(0.0, 1.0).toDouble();
          notifyListeners();
        },
        isCancelled: () => _cancelRequested,
      );
    } on UpdateFileCancelled {
      throw const UpdateCancelled();
    } catch (_) {
      await _files.delete(part);
      throw const UpdateException('下载中断，请重试');
    }

    if (received != artifact.size) {
      await _files.delete(part);
      throw const UpdateException('安装包大小不正确，已删除');
    }
    final digest = await _files.sha256Hex(part);
    if (digest != artifact.sha256) {
      await _files.delete(part);
      throw const UpdateException('安装包校验失败，已删除');
    }
    await _files.delete(target);
    await _files.rename(part, target);
    return target;
  }

  /// Whether [path] is already the exact installer [artifact] describes
  /// (right size and SHA-256). A missing or unreadable file is a miss.
  Future<bool> _isVerifiedDownload(String path, UpdateArtifact artifact) async {
    try {
      if (await _files.length(path) != artifact.size) return false;
      return await _files.sha256Hex(path) == artifact.sha256;
    } catch (_) {
      return false;
    }
  }

  Future<UpdateInstallOutcome> _install(String path) async {
    switch (platform) {
      case TargetPlatform.android:
        try {
          final result = await _channel.invokeMethod<String>('installApk', {
            'path': path,
          });
          return result == 'needsPermission'
              ? UpdateInstallOutcome.needsPermission
              : UpdateInstallOutcome.started;
        } on PlatformException catch (e) {
          throw UpdateException(e.message ?? '无法打开安装程序');
        } on MissingPluginException {
          throw const UpdateException('当前版本不支持应用内安装');
        }
      case TargetPlatform.windows:
        try {
          final start = _startDetachedOverride ?? _files.startDetached;
          await start(path, const [
            '/SILENT',
            '/SUPPRESSMSGBOXES',
            '/NORESTART',
            '/CLOSEAPPLICATIONS',
          ]);
        } catch (_) {
          throw const UpdateException('无法启动安装程序');
        }
        return UpdateInstallOutcome.windowsStarted;
      default:
        throw const UpdateException('当前平台不支持应用内更新');
    }
  }

  /// Exits the app so the started installer can replace the files.
  void exitForInstall() {
    (_exitOverride ?? _files.exitProcess)();
  }

  @override
  void dispose() {
    if (_ownsClient) _client.close();
    super.dispose();
  }
}
