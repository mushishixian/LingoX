import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:lingox/core/state/app_controller.dart';

/// Default loopback port for the LingoX desktop browser extension bridge.
const int kBrowserBridgeDefaultPort = 38471;

/// Lightweight localhost HTTP server on desktop that lets the Chrome/Edge
/// extension forward captured words/sentences directly to LingoX's native
/// [CapturePopup] and auto-reload when files under `browser_extension/` change.
class BrowserBridgeService {
  final AppController controller;
  final Directory? extensionDirOverride;

  HttpServer? _server;

  BrowserBridgeService(this.controller, {this.extensionDirOverride});

  int? get boundPort => _server?.port;

  static bool get _isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  /// Starts the loopback server. Silently no-ops on non-desktop platforms,
  /// in widget tests (unless [allowInTest] is true), or when the port is busy.
  Future<void> start({
    int port = kBrowserBridgeDefaultPort,
    bool allowInTest = false,
  }) async {
    if (!_isDesktop || _server != null) return;
    if (!allowInTest && Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    try {
      final server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        port,
        shared: true,
      );
      _server = server;
      unawaited(_serve(server));
    } catch (e) {
      debugPrint('BrowserBridgeService: failed to bind 127.0.0.1:$port: $e');
    }
  }

  Future<void> stop() async {
    final s = _server;
    _server = null;
    if (s != null) {
      await s.close(force: true);
    }
  }

  Future<void> _serve(HttpServer server) async {
    await for (final req in server) {
      try {
        await _handle(req);
      } catch (e) {
        _sendJson(req.response, HttpStatus.internalServerError, {
          'error': '$e',
        });
      }
    }
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    res.headers
      ..set('Access-Control-Allow-Origin', '*')
      ..set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
      ..set('Access-Control-Allow-Headers', 'Content-Type')
      ..set('Cache-Control', 'no-store');

    if (req.method == 'OPTIONS') {
      res.statusCode = HttpStatus.noContent;
      await res.close();
      return;
    }

    final path = req.uri.path;
    if (req.method == 'GET' && path == '/health') {
      final s = controller.settings;
      _sendJson(res, HttpStatus.ok, {
        'ok': true,
        'app': 'LingoX',
        'version': _extensionVersionSignature(),
        'settings': {
          'ytCaptions': s.browserExtYtCaptions,
          'altClick': s.browserExtAltClick,
          'shiftTranslate': s.browserExtShiftTranslate,
          'autoSelect': s.browserExtAutoSelect,
          'autoReload': s.browserExtAutoReload,
        },
      });
      return;
    }

    if (req.method == 'GET' && path == '/cards/words') {
      final cards = await controller.repository.listStudyCards();
      final words = <String>{
        for (final c in cards)
          if (c.effectiveKind == 'word' && c.front.trim().isNotEmpty)
            c.front.trim().toLowerCase(),
      }.toList();
      _sendJson(res, HttpStatus.ok, {'words': words});
      return;
    }

    if (req.method == 'POST' && path == '/popup') {
      final bodyStr = await utf8.decoder.bind(req).join();
      final decoded = jsonDecode(bodyStr);
      if (decoded is! Map) {
        _sendJson(res, HttpStatus.badRequest, {'error': 'invalid json'});
        return;
      }
      final text = (decoded['text'] ?? '').toString().trim();
      if (text.isEmpty) {
        _sendJson(res, HttpStatus.badRequest, {'error': 'missing text'});
        return;
      }
      final context = (decoded['context'] ?? '').toString().trim();
      final url = (decoded['url'] ?? '').toString().trim();
      final title = (decoded['title'] ?? '').toString().trim();
      final app = (decoded['app'] ?? '').toString().trim();

      await controller.capture.open(
        text: text,
        context: context,
        origin: (app: app.isEmpty ? 'Browser' : app, title: title),
        originUrl: url,
        fromBrowser: true,
      );
      _sendJson(res, HttpStatus.ok, {'ok': true});
      return;
    }

    _sendJson(res, HttpStatus.notFound, {'error': 'not found'});
  }

  /// Computes a cheap mtime+size signature of files in `browser_extension/` so
  /// the unpacked Chrome/Edge extension can auto-reload when edited.
  String _extensionVersionSignature() {
    final dir = extensionDirOverride ?? _findExtensionDir();
    if (dir == null || !dir.existsSync()) return 'none';
    final entries = <String>[];
    try {
      for (final entity in dir.listSync(recursive: true)) {
        if (entity is File) {
          final stat = entity.statSync();
          entries.add(
            '${entity.path}:${stat.modified.millisecondsSinceEpoch}:${stat.size}',
          );
        }
      }
    } catch (_) {
      return 'err';
    }
    entries.sort();
    return entries.join('|').hashCode.toRadixString(16);
  }

  Directory? _findExtensionDir() {
    final candidates = [
      Directory(
        '${Directory.current.path}${Platform.pathSeparator}browser_extension',
      ),
      Directory(
        '${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}browser_extension',
      ),
    ];
    for (final d in candidates) {
      if (d.existsSync()) return d;
    }
    return null;
  }

  void _sendJson(HttpResponse res, int status, Map<String, dynamic> body) {
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
    unawaited(res.close());
  }
}
