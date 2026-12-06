import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';

const _tokenSettings = AppSettings(maimemoToken: 'test-token');

http.Response _ok(Map<String, Object?> data) => http.Response(
  jsonEncode({'success': true, 'errors': [], 'data': data}),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, dynamic> _bodyOf(http.Request req) =>
    jsonDecode(req.body) as Map<String, dynamic>;

/// Mock 墨墨 API. [planCounts] answers the as_count queries: the plan total
/// (no date filter), tomorrow (start and end on one day) and the next 7 days.
http.Response Function(http.Request) _mockHandler({
  required List<http.Request> requests,
  int finished = 3,
  int total = 10,
  int planTotal = 25,
  int tomorrow = 7,
  int next7 = 13,
  List<String> upcoming = const ['alpha', 'beta'],
  Set<String> knownSpellings = const {'apple', 'take off'},
  int addedCount = 2,
}) {
  return (req) {
    requests.add(req);
    final path = req.url.path;
    final body = _bodyOf(req);
    if (path.endsWith('/memo/study/get_study_progress')) {
      return _ok({
        'progress': {'finished': finished, 'total': total, 'study_time': 0},
      });
    }
    if (path.endsWith('/memo/study/query_study_records')) {
      if (body['as_count'] == true) {
        final range = body['next_study_date'] as Map<String, dynamic>?;
        if (range == null) return _ok({'records': [], 'count': planTotal});
        final start = (range['start'] as String).substring(0, 10);
        final end = (range['end'] as String).substring(0, 10);
        return _ok({'records': [], 'count': start == end ? tomorrow : next7});
      }
      return _ok({
        'records': [
          for (var i = 0; i < upcoming.length; i++)
            {
              'voc_id': 'u$i',
              'voc_spelling': upcoming[i],
              'study_count': 1,
              'next_study_date': '2026-12-07T00:00:00+08:00',
              'tags': '',
            },
        ],
      });
    }
    if (path.endsWith('/memo/vocabulary/query')) {
      final spellings = (body['spellings'] as List).cast<String>();
      return _ok({
        'voc': [
          for (final s in spellings)
            if (knownSpellings.contains(s.toLowerCase()))
              {'id': 'id-${s.replaceAll(' ', '-')}', 'spelling': s},
        ],
      });
    }
    if (path.endsWith('/memo/study/add_words')) {
      return _ok({'added_count': addedCount});
    }
    return http.Response('not mocked: $path', 404);
  };
}

/// Runs [body] with the 墨墨 HTTP calls answered by [handler]. The whole
/// test body runs inside the zone so taps and timers reach the mock.
Future<void> _withMock(
  http.Response Function(http.Request) handler,
  Future<void> Function() body,
) {
  return http.runWithClient(
    body,
    () => MockClient((req) async => handler(req)),
  );
}

Future<AppController> _controller({AppSettings? settings}) async {
  final repo = LocalFallbackRepository.inMemory();
  final c = AppController(repository: repo);
  await c.initialize();
  if (settings != null) {
    await c.updateSettings(settings);
  }
  return c;
}

void _sizeFor(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

Future<void> _tapText(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text).first);
  await tester.pumpAndSettle();
  await tester.tap(find.text(text).first);
  await tester.pumpAndSettle();
}

const _sizes = [Size(390, 844), Size(1280, 800)];

void main() {
  for (final size in _sizes) {
    group('墨墨 hidden without a token at $size', () {
      testWidgets('chat header, quick-add dialog, cards and settings', (
        tester,
      ) async {
        _sizeFor(tester, size);
        final requests = <http.Request>[];
        await _withMock(_handlerOr(requests), () async {
          final repo = LocalFallbackRepository.inMemory();
          final session = await repo.createChatSession('测试对话', '日常');
          await repo.addChatMessage(
            sessionId: session.id,
            role: 'assistant',
            content: 'The plane took off on time.',
          );
          await repo.addStudyCard(
            source: 'manual',
            sourceLabel: '手动',
            category: WritingIssueCategory.vocabulary,
            front: 'apple',
            back: '苹果',
            originalText: 'apple',
          );
          final controller = AppController(repository: repo);
          await controller.initialize();
          expect(controller.settings.maimemoConfigured, isFalse);

          await tester.pumpWidget(LingoXApp(controller: controller));
          await tester.pumpAndSettle();

          controller.setTab(LxTabs.chat);
          await tester.pumpAndSettle();
          expect(find.bySemanticsLabel('墨墨词'), findsNothing);

          await tester.tap(find.text('收词').first);
          await tester.pumpAndSettle();
          expect(find.text('收藏生词'), findsOneWidget);
          expect(find.text('同步到墨墨学习计划并附带例句'), findsNothing);
          await tester.tap(find.text('取消'));
          await tester.pumpAndSettle();

          controller.setTab(LxTabs.cards);
          await tester.pumpAndSettle();
          expect(find.text('加入墨墨'), findsNothing);
          expect(find.bySemanticsLabel('加入墨墨'), findsNothing);

          controller.setTab(LxTabs.settings);
          await tester.pumpAndSettle();
          await _tapText(tester, '墨墨 API');
          expect(find.text('墨墨复习计划'), findsNothing);

          expect(requests, isEmpty);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
        });
      });
    });

    group('墨墨 features with a token at $size', () {
      testWidgets('settings plan card shows the mocked numbers', (
        tester,
      ) async {
        _sizeFor(tester, size);
        final requests = <http.Request>[];
        await _withMock(
          _handlerOr(requests, handler: _mockHandler(requests: requests)),
          () async {
            final controller = await _controller(settings: _tokenSettings);
            await tester.pumpWidget(LingoXApp(controller: controller));
            await tester.pumpAndSettle();
            controller.setTab(LxTabs.settings);
            await tester.pumpAndSettle();
            await _tapText(tester, '墨墨 API');

            expect(find.text('墨墨复习计划'), findsOneWidget);
            expect(find.text('3/10'), findsOneWidget);
            expect(find.text('7'), findsOneWidget);
            expect(find.text('13'), findsOneWidget);
            expect(find.text('25'), findsOneWidget);
            expect(find.textContaining('自动同步'), findsNothing);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
          },
        );
      });

      testWidgets('all-zero plan shows the 自动同步 hint', (tester) async {
        _sizeFor(tester, size);
        final requests = <http.Request>[];
        await _withMock(
          _handlerOr(
            requests,
            handler: _mockHandler(
              requests: requests,
              finished: 0,
              total: 0,
              planTotal: 0,
              tomorrow: 0,
              next7: 0,
            ),
          ),
          () async {
            final controller = await _controller(settings: _tokenSettings);
            await tester.pumpWidget(LingoXApp(controller: controller));
            await tester.pumpAndSettle();
            controller.setTab(LxTabs.settings);
            await tester.pumpAndSettle();
            await _tapText(tester, '墨墨 API');

            expect(find.text('墨墨复习计划'), findsOneWidget);
            expect(find.textContaining('开启自动同步'), findsOneWidget);
            await tester.pumpWidget(const SizedBox.shrink());
          },
        );
      });

      testWidgets('chat picker loads upcoming words', (tester) async {
        _sizeFor(tester, size);
        final requests = <http.Request>[];
        await _withMock(
          _handlerOr(requests, handler: _mockHandler(requests: requests)),
          () async {
            final repo = LocalFallbackRepository.inMemory();
            final session = await repo.createChatSession('测试对话', '日常');
            await repo.addChatMessage(
              sessionId: session.id,
              role: 'assistant',
              content: 'Hello there.',
            );
            final controller = AppController(repository: repo);
            await controller.initialize();
            await controller.updateSettings(_tokenSettings);

            await tester.pumpWidget(LingoXApp(controller: controller));
            await tester.pumpAndSettle();
            controller.setTab(LxTabs.chat);
            await tester.pumpAndSettle();

            await tester.tap(find.bySemanticsLabel('墨墨词'));
            await tester.pumpAndSettle();
            expect(find.textContaining('明天要复习 7 个'), findsOneWidget);
            expect(find.textContaining('未来 7 天 13 个'), findsOneWidget);

            await _tapText(tester, '带入墨墨近期复习词');
            expect(find.text('本轮目标词汇：'), findsOneWidget);
            expect(find.text('alpha'), findsOneWidget);
            expect(find.text('beta'), findsOneWidget);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
          },
        );
      });

      testWidgets('cards batch add sends one lookup and one add request', (
        tester,
      ) async {
        _sizeFor(tester, size);
        final requests = <http.Request>[];
        await _withMock(
          _handlerOr(requests, handler: _mockHandler(requests: requests)),
          () async {
            final repo = LocalFallbackRepository.inMemory();
            for (final front in [
              'apple',
              'take off',
              'The plane took off on time after a long delay at the gate today.',
            ]) {
              await repo.addStudyCard(
                source: 'manual',
                sourceLabel: '手动',
                category: WritingIssueCategory.vocabulary,
                front: front,
                back: '释义',
              );
            }
            final controller = AppController(repository: repo);
            await controller.initialize();
            await controller.updateSettings(_tokenSettings);

            await tester.pumpWidget(LingoXApp(controller: controller));
            await tester.pumpAndSettle();
            controller.setTab(LxTabs.cards);
            await tester.pumpAndSettle();

            if (size.width < 600) {
              await tester.tap(find.bySemanticsLabel('加入墨墨'));
            } else {
              await tester.tap(find.text('加入墨墨'));
            }
            await tester.pumpAndSettle();

            expect(find.text('将 2 个英文单词加入墨墨学习计划'), findsOneWidget);
            expect(find.widgetWithText(FBadge, 'apple'), findsOneWidget);
            expect(find.widgetWithText(FBadge, 'take off'), findsOneWidget);

            await tester.tap(find.text('加入 2 个单词'));
            await tester.pumpAndSettle();

            final lookups = requests
                .where((r) => r.url.path.endsWith('/memo/vocabulary/query'))
                .toList();
            final adds = requests
                .where((r) => r.url.path.endsWith('/memo/study/add_words'))
                .toList();
            expect(lookups, hasLength(1));
            expect(adds, hasLength(1));
            expect(
              (_bodyOf(lookups.single)['spellings'] as List).cast<String>(),
              unorderedEquals(['apple', 'take off']),
            );
            expect(find.text('已加入 2 个单词'), findsOneWidget);
            expect(find.text('找到 2 个'), findsOneWidget);
            expect(tester.takeException(), isNull);
            await tester.pumpWidget(const SizedBox.shrink());
          },
        );
      });
    });
  }
}

/// Returns [handler] when given, else a handler that records requests and
/// fails the test if any 墨墨 request is made.
http.Response Function(http.Request) _handlerOr(
  List<http.Request> requests, {
  http.Response Function(http.Request)? handler,
}) {
  return handler ??
      (req) {
        requests.add(req);
        return http.Response('unexpected 墨墨 request', 500);
      };
}
