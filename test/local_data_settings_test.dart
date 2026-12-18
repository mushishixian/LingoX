// 设置 → 本地存储: the database path and size, the desktop open-folder command,
// export to Downloads (JSON backup format), and import (backup, replace,
// reload, invalid file).

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/app/app.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/state/app_controller.dart';
import 'package:lingox/core/storage/local_state_format.dart';
import 'package:lingox/core/storage/local_storage.dart';
import 'package:lingox/core/storage/local_store.dart';
import 'package:lingox/core/storage/sqlite_local_store.dart';
import 'package:lingox/features/settings/settings_page.dart';

final _clock = DateTime(2026, 12, 7, 14, 3, 5);
final _sep = Platform.pathSeparator;

late Directory _tmp;
late String _dataDir;
late String _dbPath;
LocalStore? _openStore;

String get _backupPath =>
    '$_dataDir${_sep}lingox.backup-20261207-140305.db';

/// Runs one widget test on [platform] (Flutter tests default to Android) and
/// resets the override afterwards, so the invariant check passes.
void _test(
  String name,
  Future<void> Function(WidgetTester tester) body, {
  TargetPlatform platform = TargetPlatform.linux,
}) {
  testWidgets(name, (tester) async {
    debugDefaultTargetPlatformOverride = platform;
    try {
      await body(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

/// Runs real file IO (copies, writes) that FakeAsync would otherwise stall on.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Replaces the database with a fresh one holding a single card with [front].
/// Returns the JSON backup of that database.
Future<String> _storeWithCard(String front) async {
  for (final suffix in const ['', '-wal', '-shm']) {
    final f = File('$_dbPath$suffix');
    if (f.existsSync()) f.deleteSync();
  }
  final opened = openLocalStorage();
  final repo = LocalFallbackRepository(store: opened.store);
  await repo.init();
  await repo.addStudyCard(
    source: 'manual',
    sourceLabel: 'test',
    category: WritingIssueCategory.grammar,
    front: front,
    back: 'back',
  );
  final json = exportLocalStateJson();
  opened.store.close();
  return json;
}

Future<AppController> _pump(WidgetTester tester, {required Size size}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final opened = openLocalStorage();
  _openStore = opened.store;
  final controller = AppController(
    repository: LocalFallbackRepository(store: opened.store),
  );
  await tester.runAsync(() => controller.initialize());
  await tester.pumpWidget(LingoXApp(controller: controller));
  await tester.pumpAndSettle();
  controller.setTab(LxTabs.settings);
  await tester.pumpAndSettle();
  return controller;
}

/// Opens the 本地数据 page (the desktop nav tile, or the phone menu row).
Future<void> _openStorage(WidgetTester tester) async {
  await tester.tap(find.text('语音与本地数据').first);
  await tester.pumpAndSettle();
}

Finder _textMatching(RegExp pattern) => find.byWidgetPredicate(
  (w) => w is Text && w.data != null && pattern.hasMatch(w.data!),
);

void main() {
  setUp(() {
    _tmp = Directory.systemTemp.createTempSync('lingox_local_data_');
    _dataDir = '${_tmp.path}${_sep}state';
    Directory(_dataDir).createSync(recursive: true);
    _dbPath = '$_dataDir${_sep}lingox.db';
    setLocalDataDirectoryForTesting(_dataDir);
    LocalDataTestHooks.clock = () => _clock;
  });

  tearDown(() {
    _openStore?.close();
    _openStore = null;
    setLocalDataDirectoryForTesting(null);
    LocalDataTestHooks.reset();
    _tmp.deleteSync(recursive: true);
  });

  _test('shows the database path, size and time', (tester) async {
    await tester.runAsync(() => _storeWithCard('seed card'));
    final controller = await _pump(tester, size: const Size(1280, 800));
    await _openStorage(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('本地存储与音频'), findsOneWidget);
    expect(find.text(_dbPath), findsOneWidget);
    expect(
      find.textContaining('数据保存在本机的 SQLite 数据库中'),
      findsOneWidget,
    );
    expect(
      _textMatching(
        RegExp(r'^\d+ (B|KB|MB) · (今天|昨天|\d{4}-\d{2}-\d{2}) \d{2}:\d{2}$'),
      ),
      findsOneWidget,
    );
    controller.dispose();
  }, platform: TargetPlatform.windows);

  _test('Windows open-folder calls explorer with /select,<path>', (
    tester,
  ) async {
    await tester.runAsync(() => _storeWithCard('seed card'));
    final calls = <(String, List<String>)>[];
    LocalDataTestHooks.startProcess = (exe, args) async =>
        calls.add((exe, args));

    await _pump(tester, size: const Size(1280, 800));
    await _openStorage(tester);
    await tester.tap(find.text('打开数据文件夹'));
    await tester.pumpAndSettle();

    expect(calls, hasLength(1));
    expect(calls.single.$1, 'explorer.exe');
    expect(calls.single.$2, ['/select,$_dbPath']);
  }, platform: TargetPlatform.windows);

  _test('export writes a JSON backup (old format) to Downloads', (
    tester,
  ) async {
    await tester.runAsync(() => _storeWithCard('export card'));
    final downloads = Directory('${_tmp.path}${_sep}Downloads')
      ..createSync(recursive: true);
    LocalDataTestHooks.downloadsDir = () async => downloads.path;

    await _pump(tester, size: const Size(1280, 800));
    await _openStorage(tester);
    await tester.tap(find.text('导出数据'));
    await _settle(tester);

    final exported = File(
      '${downloads.path}${_sep}LingoX-backup-20261207-1403.json',
    );
    expect(exported.existsSync(), isTrue);
    final text = exported.readAsStringSync();
    expect(validateLocalStateJson(text), isNull);
    expect(text, contains('export card'));
    expect(find.textContaining('已导出到'), findsOneWidget);
  });

  _test('import backs up, replaces, reloads; invalid file changes nothing', (
    tester,
  ) async {
    // The file to import has one card; the live database starts with another.
    final importContent = await tester.runAsync(
      () => _storeWithCard('imported card'),
    );
    final importPath = '${_tmp.path}${_sep}import.json';
    File(importPath).writeAsStringSync(importContent!);
    await tester.runAsync(() => _storeWithCard('old card'));

    final controller = await _pump(tester, size: const Size(1280, 800));
    await _openStorage(tester);
    // The app saves its own state as it starts, so snapshot just before import.
    final liveContent = exportLocalStateJson();

    // Invalid file first: an error toast, no dialog, nothing changed.
    final badPath = '${_tmp.path}${_sep}bad.json';
    File(badPath).writeAsStringSync('{"not": "lingox"}');
    LocalDataTestHooks.pickJson = () async => badPath;
    await tester.tap(find.text('导入数据'));
    await _settle(tester);
    expect(find.text('导入失败'), findsOneWidget);
    expect(find.text('导入数据'), findsOneWidget);
    expect(exportLocalStateJson(), liveContent);
    expect(File(_backupPath).existsSync(), isFalse);

    // Valid file: confirm, then the database is backed up, replaced, reloaded.
    LocalDataTestHooks.pickJson = () async => importPath;
    await tester.tap(find.text('导入数据'));
    await _settle(tester);
    expect(
      find.textContaining('lingox.backup-20261207-140305.db'),
      findsOneWidget,
    );
    await tester.tap(find.text('导入'));
    await _settle(tester);

    final backup = SqliteLocalStore.open(_backupPath, readOnly: true);
    final backedUp = backup.loadSnapshot().rows(LocalCollection.cards);
    backup.close();
    expect(backedUp.map((c) => c['front']), contains('old card'));

    final replaced = exportLocalStateJson();
    expect(replaced, contains('imported card'));
    expect(replaced, isNot(contains('old card')));
    final cards = await tester.runAsync(
      () => controller.repository.listStudyCards(),
    );
    expect(cards!.map((c) => c.front), ['imported card']);
    expect(find.text('已导入，数据已重新载入'), findsOneWidget);
    controller.dispose();
  });

  _test('phone: no open-folder button, shows the Android note', (tester) async {
    await tester.runAsync(() => _storeWithCard('seed card'));
    await _pump(tester, size: const Size(390, 844));
    await _openStorage(tester);

    expect(tester.takeException(), isNull);
    expect(find.text('打开数据文件夹'), findsNothing);
    expect(find.text(_dbPath), findsOneWidget);
    expect(find.textContaining('安卓应用的数据目录无法直接打开'), findsOneWidget);
    expect(find.text('导入数据'), findsOneWidget);
    expect(find.text('导出数据'), findsOneWidget);
  }, platform: TargetPlatform.android);
}
