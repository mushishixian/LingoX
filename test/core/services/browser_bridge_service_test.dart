import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/browser_bridge_service_io.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/features/capture/capture_card.dart';

void main() {
  test(
    'health exposes extension version signature and changes on file edit',
    () async {
      final repo = LocalFallbackRepository();
      await repo.init();
      final controller = AppController(repository: repo);
      final extDir = await Directory.systemTemp.createTemp('lingox_ext_test_');
      final scriptFile = File('${extDir.path}${Platform.pathSeparator}c.js')
        ..writeAsStringSync('console.log(1);');

      final bridge = BrowserBridgeService(
        controller,
        extensionDirOverride: extDir,
      );
      addTearDown(() async {
        await bridge.stop();
        controller.dispose();
        if (extDir.existsSync()) extDir.deleteSync(recursive: true);
      });

      await bridge.start(port: 0, allowInTest: true);
      final port = bridge.boundPort;
      expect(port, isNotNull);

      final client = HttpClient();
      addTearDown(client.close);

      Future<Map<String, dynamic>> getHealth() async {
        final req = await client.getUrl(
          Uri.parse('http://127.0.0.1:$port/health'),
        );
        final res = await req.close();
        expect(res.statusCode, HttpStatus.ok);
        return jsonDecode(await utf8.decoder.bind(res).join())
            as Map<String, dynamic>;
      }

      final first = await getHealth();
      expect(first['ok'], isTrue);
      expect(first['app'], 'LingoX');
      expect(first['settings'], {
        'ytCaptions': true,
        'wordTrigger': 'ctrl_hover',
        'shiftTranslate': true,
        'autoSelect': false,
        'autoReload': true,
      });
      final v1 = first['version'] as String;
      expect(v1, isNot('none'));

      scriptFile.writeAsStringSync('console.log(123456);');
      final second = await getHealth();
      expect(second['version'], isNot(v1));
    },
  );

  test(
    'POST /popup opens native capture state and preserves originUrl on save',
    () async {
      final repo = LocalFallbackRepository();
      await repo.init();
      final controller = AppController(repository: repo);
      final bridge = BrowserBridgeService(controller);
      addTearDown(() async {
        await bridge.stop();
        controller.dispose();
      });

      await bridge.start(port: 0, allowInTest: true);
      final port = bridge.boundPort!;

      final client = HttpClient();
      addTearDown(client.close);

      final req = await client.postUrl(
        Uri.parse('http://127.0.0.1:$port/popup'),
      );
      req.headers.contentType = ContentType.json;
      req.write(
        jsonEncode({
          'text': 'serendipity',
          'context': 'It was pure serendipity that we met.',
          'url': 'https://www.youtube.com/watch?v=abc&t=42s',
          'title': 'English Podcast - YouTube',
          'app': 'YouTube',
        }),
      );
      final res = await req.close();
      expect(res.statusCode, HttpStatus.ok);
      final body =
          jsonDecode(await utf8.decoder.bind(res).join())
              as Map<String, dynamic>;
      expect(body['ok'], isTrue);
      expect(controller.capture.isOpen, isTrue);
      expect(controller.capture.openMode, 'translate');

      await controller.capture.saveCard(
        const CaptureCardDraft(
          front: 'serendipity',
          back: '意外发现珍奇事物的本领',
          category: WritingIssueCategory.vocabulary,
        ),
        origin: (app: 'YouTube', title: 'English Podcast - YouTube'),
        originUrl: 'https://www.youtube.com/watch?v=abc&t=42s',
      );

      final saved = await repo.findStudyCardByFront('serendipity');
      expect(saved, isNotNull);
      expect(saved!.originApp, 'YouTube');
      expect(saved.originTitle, 'English Podcast - YouTube');
      expect(saved.originUrl, 'https://www.youtube.com/watch?v=abc&t=42s');
      expect(saved.originContext, 'It was pure serendipity that we met.');

      final queryReq = await client.postUrl(
        Uri.parse('http://127.0.0.1:$port/query'),
      );
      queryReq.headers.contentType = ContentType.json;
      queryReq.write(jsonEncode({'text': 'Analyze this paragraph.'}));
      final queryRes = await queryReq.close();
      expect(queryRes.statusCode, HttpStatus.ok);
      expect(controller.capture.isOpen, isTrue);
      expect(controller.capture.openMode, 'query');
    },
  );
}
