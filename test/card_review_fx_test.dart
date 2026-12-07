// The localization delegates are deprecated in the material package but are
// what lingox/app/app.dart uses too.
// ignore_for_file: deprecated_member_use

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/haptics.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/ui/components.dart';
import 'package:lingox/features/cards/card_review_view.dart';

const _phone = Size(390, 844);
const _desktop = Size(1280, 800);

final _particles = find.byKey(const ValueKey('answer-fx-particles'));
final _layer = find.byKey(const ValueKey('answer-fx-layer'));
final _ghost = find.byKey(const ValueKey('answer-fx-ghost'));

Future<AppController> _controllerWith(List<Map<String, String?>> cards) async {
  final repo = LocalFallbackRepository.inMemory();
  for (final c in cards) {
    await repo.addStudyCard(
      source: 'manual',
      sourceLabel: 'test',
      category: WritingIssueCategory.vocabulary,
      front: c['front']!,
      back: c['back']!,
      typingAnswer: c['typing'],
    );
  }
  final controller = AppController(repository: repo);
  await controller.initialize();
  return controller;
}

Future<void> _pump(
  WidgetTester tester,
  AppController controller, {
  Size size = _desktop,
  bool disableAnimations = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final compact = size.width < 600;
  final view = SizedBox(
    width: size.width,
    height: size.height,
    child: CardReviewView(controller: controller),
  );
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
        child: Overlay(
          initialEntries: [
            OverlayEntry(
              builder: (_) => MediaQuery(
                data: MediaQueryData(
                  size: size,
                  disableAnimations: disableAnimations,
                ),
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
                    child: view,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _reveal(WidgetTester tester) async {
  await tester.tap(find.textContaining('显示答案'));
  await tester.pumpAndSettle();
}

void main() {
  final plays = <String>[];

  setUp(() {
    plays.clear();
    Haptics.onPlay = plays.add;
  });

  tearDown(() {
    Haptics.onPlay = null;
  });

  testWidgets('phone easy answer: particle burst, haptic, next card at once', (
    tester,
  ) async {
    final controller = await _controllerWith([
      {'front': 'first front', 'back': 'first back'},
      {'front': 'second front', 'back': 'second back'},
    ]);
    await _pump(tester, controller, size: _phone);
    await _reveal(tester);
    plays.clear();

    await tester.tap(find.text('简单'));
    await tester.pump();
    expect(_particles, findsOneWidget);
    expect(plays, ['happy']);
    // The card moves on without waiting for the effect.
    expect(find.text('second front'), findsOneWidget);
    expect(find.text('first front'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 1));
    expect(_particles, findsNothing);
    expect(_layer, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone hard answer nudges the ghost sideways mid-effect', (
    tester,
  ) async {
    final controller = await _controllerWith([
      {'front': 'first front', 'back': 'first back'},
      {'front': 'second front', 'back': 'second back'},
    ]);
    await _pump(tester, controller, size: _phone);
    await _reveal(tester);
    plays.clear();

    await tester.tap(find.text('困难'));
    // The first frame starts the timeline; the next one advances 100 ms.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(_layer, findsOneWidget);
    final transform = tester.widget<Transform>(_ghost);
    final dx = transform.transform.getTranslation().x;
    expect(dx.abs(), greaterThan(0.5));
    expect(plays, hasLength(1));
    expect(tester.takeException(), isNull);

    await tester.pumpAndSettle();
    expect(_layer, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion: no particle layer, colour flash only', (
    tester,
  ) async {
    final controller = await _controllerWith([
      {'front': 'first front', 'back': 'first back'},
      {'front': 'second front', 'back': 'second back'},
    ]);
    await _pump(tester, controller, size: _phone, disableAnimations: true);
    await _reveal(tester);

    await tester.tap(find.text('简单'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(_particles, findsNothing);
    expect(_layer, findsOneWidget);
    final transform = tester.widget<Transform>(_ghost);
    expect(transform.transform.getTranslation().x, 0);
    expect(tester.takeException(), isNull);

    await tester.pumpAndSettle();
    expect(_layer, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a double tap answers the card once', (tester) async {
    final controller = await _controllerWith([
      {'front': 'first front', 'back': 'first back'},
      {'front': 'second front', 'back': 'second back'},
    ]);
    await _pump(tester, controller, size: _phone);
    await _reveal(tester);

    final rate = find.text('简单');
    await tester.tap(rate);
    await tester.tap(rate, warnIfMissed: false);
    await tester.pumpAndSettle();

    final cards = await controller.repository.listStudyCards();
    final first = cards.firstWhere((c) => c.front == 'first front');
    final second = cards.firstWhere((c) => c.front == 'second front');
    expect(first.reviewLogs, hasLength(1));
    expect(second.reviewLogs, isEmpty);
    expect(find.text('second front'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('auto advance plays no effect and no haptics', (tester) async {
    final controller = await _controllerWith([
      {'front': 'first front', 'back': 'first back'},
      {'front': 'second front', 'back': 'second back'},
    ]);
    await controller.updateSettings(
      controller.settings.copyWith(
        srsAutoShowAnswerSeconds: 1,
        srsAutoAnswerSeconds: 1,
      ),
    );
    await _pump(tester, controller, size: _phone);

    // First tick: the answer is shown automatically.
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('first back'), findsOneWidget);
    expect(_layer, findsNothing);

    // Second tick: the card is answered automatically and the next one shows.
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('second front'), findsOneWidget);
    expect(_layer, findsNothing);
    expect(_particles, findsNothing);
    expect(plays, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop keyboard answer plays the effect but no haptics', (
    tester,
  ) async {
    final controller = await _controllerWith([
      {'front': 'first front', 'back': 'first back'},
      {'front': 'second front', 'back': 'second back'},
    ]);
    await _pump(tester, controller);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.text('first back'), findsOneWidget);
    expect(plays, isEmpty);

    await tester.sendKeyEvent(LogicalKeyboardKey.digit4);
    await tester.pump();
    expect(_particles, findsOneWidget);
    expect(plays, isEmpty);
    expect(tester.takeException(), isNull);

    await tester.pumpAndSettle();
    expect(find.text('second front'), findsOneWidget);
    expect(_particles, findsNothing);
    expect(tester.takeException(), isNull);
  });
}
