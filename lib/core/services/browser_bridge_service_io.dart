import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:lingox/core/audio/listening_aligner.dart';
import 'package:lingox/core/audio/wav_editor.dart';
import 'package:lingox/core/cards/listening_card.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/storage/listening_audio.dart';

/// Default loopback port for the LingoX desktop browser extension bridge.
const int kBrowserBridgeDefaultPort = 38471;

/// Lightweight localhost HTTP server on desktop that lets the Chrome/Edge
/// extension forward captured words/sentences directly to LingoX's native
/// [CapturePopup] and auto-reload when files under `browser_extension/` change.
class BrowserBridgeService {
  final AppController controller;
  final Directory? extensionDirOverride;
  final String? listeningAudioDirOverride;

  HttpServer? _server;

  BrowserBridgeService(
    this.controller, {
    this.extensionDirOverride,
    this.listeningAudioDirOverride,
  });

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
          'wordTrigger': s.browserExtWordTrigger,
          'shiftTranslate': s.browserExtShiftTranslate,
          'autoSelect': s.browserExtAutoSelect,
          'autoReload': s.browserExtAutoReload,
          'listeningAlignerReady': ListeningAligner.instance.isInstalled,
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

    if (req.method == 'POST' && path == '/translate') {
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
      final target = (decoded['target'] ?? 'auto').toString().trim();
      final fast = await _fastTranslate(text, target);
      if (fast != null) {
        _sendJson(res, HttpStatus.ok, {
          'ok': true,
          'translation': fast,
          'engine': 'fast',
        });
        return;
      }
      final result = await controller.aiClient.captureTranslate(
        settings: controller.settings,
        text: text,
        target: target.isEmpty ? 'auto' : target,
      );
      final translation = result?.translation.trim() ?? '';
      if (translation.isEmpty) {
        _sendJson(res, HttpStatus.ok, {
          'ok': false,
          'error': '翻译不可用，请检查网络或 LingoX AI 配置',
        });
        return;
      }
      _sendJson(res, HttpStatus.ok, {
        'ok': true,
        'translation': translation,
        'engine': 'ai',
      });
      return;
    }

    if (req.method == 'POST' && path == '/query') {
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
      await controller.capture.openQuery(text: text);
      _sendJson(res, HttpStatus.ok, {'ok': true});
      return;
    }

    if (req.method == 'POST' && path == '/listening') {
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
      var translation = (decoded['translation'] ?? '').toString().trim();
      if (translation.isEmpty) {
        translation = await _fastTranslate(text, 'zh') ?? '';
      }
      final url = (decoded['url'] ?? '').toString().trim();
      final title = (decoded['title'] ?? '').toString().trim();
      final audioBase64 = (decoded['audioBase64'] ?? '').toString().trim();
      final audioExt = (decoded['audioExt'] ?? 'wav').toString().trim();

      String? audioFileName;
      var aligned = false;
      if (audioBase64.isNotEmpty && audioBase64.length <= 3 * 1024 * 1024) {
        try {
          var bytes = base64Decode(audioBase64);
          if (audioExt.toLowerCase() == 'wav') {
            final alignedBytes = await ListeningAligner.instance
                .alignAndTrimWav(bytes, text, fadeSec: 0.15);
            if (alignedBytes != null) {
              bytes = alignedBytes;
              aligned = true;
            } else {
              final clip = parseWavPcm16(bytes);
              if (clip != null) {
                bytes = autoTrimAndFadeWav(clip, fadeSec: 0.15);
              }
            }
          }
          audioFileName = await saveListeningAudio(
            bytes,
            ext: audioExt,
            dirOverride: listeningAudioDirOverride,
          );
        } catch (_) {}
      }

      final repo = controller.repository;
      final existing = await repo.findStudyCardByFront(text);
      final StudyCard card;
      if (existing != null) {
        final nextTags = <String>[
          for (final t in existing.tags)
            if (audioFileName == null ||
                !t.startsWith(kListeningAudioTagPrefix))
              t,
          if (!existing.tags.contains(kListeningTag)) kListeningTag,
          if (audioFileName != null) listeningAudioTag(audioFileName),
        ];
        card = await repo.updateStudyCard(
          existing.copyWith(
            back: existing.back.trim().isEmpty && translation.isNotEmpty
                ? translation
                : existing.back,
            tags: nextTags,
            originApp: existing.originApp.isEmpty
                ? 'YouTube'
                : existing.originApp,
            originTitle: existing.originTitle.isEmpty && title.isNotEmpty
                ? title
                : existing.originTitle,
            originUrl: existing.originUrl.isEmpty && url.isNotEmpty
                ? url
                : existing.originUrl,
          ),
        );
      } else {
        card = await repo.addStudyCard(
          source: 'youtube',
          sourceLabel: 'YouTube 听力',
          category: WritingIssueCategory.other,
          kind: 'sentence',
          front: text,
          back: translation,
          typingAnswer: text,
          tags: [
            kListeningTag,
            if (audioFileName != null) listeningAudioTag(audioFileName),
          ],
          originApp: 'YouTube',
          originTitle: title,
          originContext: text,
          originUrl: url,
        );
      }
      controller.notifyCardsChanged();
      _sendJson(res, HttpStatus.ok, {
        'ok': true,
        'id': card.id,
        'hasAudio': audioFileName != null,
        'aligned': aligned,
      });
      return;
    }

    _sendJson(res, HttpStatus.notFound, {'error': 'not found'});
  }

  Future<String?> _fastTranslate(String text, String target) async {
    final hasChinese = RegExp(r'[\u4e00-\u9fff]').hasMatch(text);
    final tl = switch (target) {
      'en' => 'en',
      'zh' => 'zh-CN',
      _ => hasChinese ? 'en' : 'zh-CN',
    };
    final uri = Uri.https('translate.googleapis.com', '/translate_a/single', {
      'client': 'gtx',
      'sl': 'auto',
      'tl': tl,
      'dt': 't',
      'q': text,
    });
    try {
      final res = await http.get(uri).timeout(const Duration(seconds: 4));
      if (res.statusCode != 200) return null;
      final decoded = jsonDecode(res.body);
      if (decoded is! List || decoded.isEmpty || decoded[0] is! List) {
        return null;
      }
      final buf = StringBuffer();
      for (final seg in decoded[0] as List) {
        if (seg is List && seg.isNotEmpty && seg[0] != null) {
          buf.write(seg[0].toString());
        }
      }
      final out = buf.toString().trim();
      return out.isEmpty ? null : out;
    } catch (_) {
      return null;
    }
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
