// ignore_for_file: deprecated_member_use

import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/features/cards/card_details.dart';
import 'package:lingox/features/cards/cards_page.dart';

const _phone = Size(390, 844);
const _desktop = Size(1280, 800);
// Non-compact (desktop toolbar shows) but below 1100, so one card column.
const _sortSize = Size(900, 800);

StudyCard _card({
  required int id,
  required String front,
  String createdAt = '',
  String updatedAt = '',
  String? kind,
}) => StudyCard(
  id: id,
  source: 'manual',
  sourceLabel: 'test',
  category: WritingIssueCategory.vocabulary,
  front: front,
  back: 'back of $front',
  createdAt: createdAt,
  updatedAt: updatedAt,
  kind: kind,
);

List<String> _fronts(List<StudyCard> cards) => [for (final c in cards) c.front];

Future<StudyCard> _addCard(
  AppController controller,
  String front, {
  String? kind,
}) => controller.repository.addStudyCard(
  source: 'manual',
  sourceLabel: 'test',
  category: WritingIssueCategory.vocabulary,
  front: front,
  back: 'back of $front',
  kind: kind,
);

Future<AppController> _controllerWith(List<String> fronts) async {
  final repo = LocalFallbackRepository.inMemory();
  final controller = AppController(repository: repo);
  for (final front in fronts) {
    await _addCard(controller, front);
  }
  await controller.initialize();
  return controller;
}

Future<void> _settle(WidgetTester tester) async {
  // Repository reads are real async work.
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
}

Future<void> _pump(
  WidgetTester tester,
  AppController controller, {
  Size size = _desktop,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final compact = size.width < 600;
  await tester.pumpWidget(
    Localizations(
      locale: const Locale('zh'),
      delegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: MediaQueryData(size: size),
          child: FTheme(
            data: buildLingoTheme(
              controller.settings,
              Brightness.light,
              touch: compact,
            ),
            child: LxScope(
              glass: false,
              compact: compact,
              accent: controller.settings.themeColor,
              child: FToaster(
                child: SizedBox(
                  width: size.width,
                  height: size.height,
                  child: CardsPage(controller: controller),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await _settle(tester);
}

void main() {
  group('sortCards', () {
    test('created: newest first, unparsable times last', () {
      final cards = [
        _card(id: 1, front: 'old', createdAt: '2026-01-01T00:00:00Z'),
        _card(id: 2, front: 'new', createdAt: '2026-01-03T00:00:00Z'),
        _card(id: 3, front: 'empty', createdAt: ''),
        _card(id: 4, front: 'bad', createdAt: 'not-a-date'),
      ];
      expect(_fronts(sortCards(cards, 'created')), [
        'new',
        'old',
        'empty',
        'bad',
      ]);
      // Unknown sort values fall back to created.
      expect(_fronts(sortCards(cards, 'unknown')), [
        'new',
        'old',
        'empty',
        'bad',
      ]);
    });

    test('updated: newest updatedAt first, not createdAt', () {
      final cards = [
        _card(
          id: 1,
          front: 'a',
          createdAt: '2026-01-10T00:00:00Z',
          updatedAt: '2026-01-01T00:00:00Z',
        ),
        _card(
          id: 2,
          front: 'b',
          createdAt: '2026-01-01T00:00:00Z',
          updatedAt: '2026-01-10T00:00:00Z',
        ),
        _card(
          id: 3,
          front: 'c',
          createdAt: '2026-01-05T00:00:00Z',
          updatedAt: '2026-01-05T00:00:00Z',
        ),
      ];
      expect(_fronts(sortCards(cards, 'updated')), ['b', 'c', 'a']);
      expect(_fronts(sortCards(cards, 'created')), ['a', 'c', 'b']);
    });

    test('kind: by kind order, newest created first within a kind', () {
      final cards = [
        _card(
          id: 1,
          front: 'sentence',
          createdAt: '2026-01-10T00:00:00Z',
          kind: 'sentence',
        ),
        _card(
          id: 2,
          front: 'phrase old',
          createdAt: '2026-01-01T00:00:00Z',
          kind: 'phrase',
        ),
        _card(
          id: 3,
          front: 'word old',
          createdAt: '2026-01-02T00:00:00Z',
          kind: 'word',
        ),
        _card(
          id: 4,
          front: 'mystery',
          createdAt: '2026-01-20T00:00:00Z',
          kind: 'mystery',
        ),
        _card(
          id: 5,
          front: 'word new',
          createdAt: '2026-01-05T00:00:00Z',
          kind: 'word',
        ),
        _card(
          id: 6,
          front: 'phrase new',
          createdAt: '2026-01-06T00:00:00Z',
          kind: 'phrase',
        ),
      ];
      expect(_fronts(sortCards(cards, 'kind')), [
        'word new',
        'word old',
        'phrase new',
        'phrase old',
        'sentence',
        'mystery',
      ]);
    });

    test('stable tie-break keeps the input order', () {
      const time = '2026-01-01T00:00:00Z';
      final cards = [
        _card(id: 1, front: 'x', createdAt: time, updatedAt: time),
        _card(id: 2, front: 'y', createdAt: time, updatedAt: time),
        _card(id: 3, front: 'z', createdAt: time, updatedAt: time),
      ];
      expect(_fronts(sortCards(cards, 'created')), ['x', 'y', 'z']);
      expect(_fronts(sortCards(cards, 'updated')), ['x', 'y', 'z']);
    });

    test('does not mutate the input list', () {
      final cards = [
        _card(id: 1, front: 'old', createdAt: '2026-01-01T00:00:00Z'),
        _card(id: 2, front: 'new', createdAt: '2026-01-03T00:00:00Z'),
      ];
      final sorted = sortCards(cards, 'created');
      expect(_fronts(sorted), ['new', 'old']);
      expect(_fronts(cards), ['old', 'new']);
    });
  });

  group('卡片整理 page', () {
    testWidgets('switching back to the cards tab reloads the list', (
      tester,
    ) async {
      final controller = await _controllerWith(['alpha card']);
      await _pump(tester, controller);
      expect(find.text('alpha card'), findsOneWidget);

      await tester.runAsync(() async {
        await _addCard(controller, 'beta card');
      });
      await tester.pump();
      expect(find.text('beta card'), findsNothing);

      controller.setTab(LxTabs.settings);
      await tester.pump();
      controller.setTab(LxTabs.cards);
      await _settle(tester);
      expect(find.text('beta card'), findsOneWidget);
    });

    testWidgets('each row shows its creation time', (tester) async {
      final repo = LocalFallbackRepository.inMemory();
      final controller = AppController(repository: repo);
      final card = await _addCard(controller, 'only card');
      await controller.initialize();

      await _pump(tester, controller);
      expect(
        find.text('创建 ${formatCardDetailTime(card.createdAt)}'),
        findsOneWidget,
      );

      await _pump(tester, controller, size: _phone);
      expect(tester.takeException(), isNull);
      expect(
        find.text('创建 ${formatCardDetailTime(card.createdAt)}'),
        findsOneWidget,
      );
    });

    testWidgets('tapping the 类型 sort chip orders by kind', (tester) async {
      final repo = LocalFallbackRepository.inMemory();
      final controller = AppController(repository: repo);
      await _addCard(controller, 'zebra word', kind: 'word');
      await _addCard(controller, 'apple phrase', kind: 'phrase');
      await controller.initialize();

      await _pump(tester, controller, size: _sortSize);
      expect(find.widgetWithText(LxChip, '类型'), findsOneWidget);
      // Default 创建时间 sort puts the later-added phrase first.
      expect(
        tester.getTopLeft(find.text('apple phrase')).dy,
        lessThan(tester.getTopLeft(find.text('zebra word')).dy),
      );

      await tester.tap(find.widgetWithText(LxChip, '类型'));
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('zebra word')).dy,
        lessThan(tester.getTopLeft(find.text('apple phrase')).dy),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
