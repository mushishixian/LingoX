import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/pocketbase_client.dart';
import 'package:lingox/core/services/pocketbase_sync_service.dart';
import 'package:lingox/core/state/app_controller.dart';

/// Counts syncs. While [gate] is set, each sync waits until it completes.
class _FakeSync extends PocketBaseSyncService {
  _FakeSync(LingoRepository repo)
    : super(repository: repo, client: PocketBaseClient());

  int calls = 0;
  Completer<void>? gate;
  void Function(PocketBaseSyncProgress progress)? lastOnProgress;

  @override
  Future<PocketBaseSyncReport> sync(
    AppSettings settings, {
    bool fullResync = false,
    void Function(PocketBaseSyncProgress progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    calls++;
    lastOnProgress = onProgress;
    final g = gate;
    if (g != null) await g.future;
    if (isCancelled?.call() ?? false) {
      return const PocketBaseSyncReport(ok: false, message: '同步已取消');
    }
    return const PocketBaseSyncReport(ok: true, message: 'ok');
  }
}

/// Fake wall clock, advanced together with the fake timers by [_Harness.wait].
class _Clock {
  DateTime now = DateTime.utc(2026, 12, 7, 9);
}

class _Harness {
  _Harness(this.tester, this.c, this.repo, this.sync, this.clock);

  final WidgetTester tester;
  final AppController c;
  final LocalFallbackRepository repo;
  final _FakeSync sync;
  final _Clock clock;

  /// Advances the fake clock and the fake timers by [d].
  Future<void> wait(Duration d) async {
    clock.now = clock.now.add(d);
    await tester.pump(d);
  }

  /// Makes a local change that goes through the repository mutation hook.
  Future<void> localChange() async {
    await c.updateSettings(
      c.settings.copyWith(dailyNewWords: c.settings.dailyNewWords + 1),
    );
  }

  /// Moves the binding through lifecycle states. The binding only accepts
  /// the transitions the platform makes (resumed -> inactive -> hidden, and
  /// back), so each step is sent explicitly.
  Future<void> _lifecycle(List<AppLifecycleState> steps) async {
    for (final s in steps) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await tester.pump();
  }

  Future<void> hide() =>
      _lifecycle(const [AppLifecycleState.inactive, AppLifecycleState.hidden]);

  Future<void> resume() =>
      _lifecycle(const [AppLifecycleState.inactive, AppLifecycleState.resumed]);
}

/// Starts an app whose startup sync has already finished. The sync count
/// after this call is 1 when auto-sync runs at startup.
Future<_Harness> _setup(
  WidgetTester tester, {
  bool loggedIn = true,
  bool autoSync = true,
}) async {
  final repo = LocalFallbackRepository.inMemory();
  await repo.init();
  await repo.updateSettings(
    (await repo.getSettings()).copyWith(
      pbUrl: 'https://pb.example.test',
      pbToken: loggedIn ? 'tok' : '',
      pbUserId: loggedIn ? 'usr' : '',
      pbAutoSync: autoSync,
    ),
  );
  final sync = _FakeSync(repo);
  final clock = _Clock();
  final h = _Harness(
    tester,
    AppController(
      repository: repo,
      pbSyncService: sync,
      clock: () => clock.now,
    ),
    repo,
    sync,
    clock,
  );
  await h.c.initialize();
  await tester.pump();
  return h;
}

void main() {
  testWidgets('local change syncs after 2 s, not before', (tester) async {
    final h = await _setup(tester);
    final base = h.sync.calls;

    await h.localChange();
    await h.wait(const Duration(milliseconds: 1999));
    expect(h.sync.calls, base);

    await h.wait(const Duration(milliseconds: 1));
    expect(h.sync.calls, base + 1);
    h.c.dispose();
  });

  testWidgets('cold start: resume during the startup sync queues a follow-up', (
    tester,
  ) async {
    final repo = LocalFallbackRepository.inMemory();
    await repo.init();
    await repo.updateSettings(
      (await repo.getSettings()).copyWith(
        pbUrl: 'https://pb.example.test',
        pbToken: 'tok',
        pbUserId: 'usr',
        pbAutoSync: true,
      ),
    );
    final sync = _FakeSync(repo)..gate = Completer<void>();
    final clock = _Clock();
    final c = AppController(
      repository: repo,
      pbSyncService: sync,
      clock: () => clock.now,
    );
    await c.initialize(); // fires the startup sync, now gated
    expect(sync.calls, 1);

    // The first resume lands while the startup sync is still running: it
    // must queue a follow-up instead of leaving the 60 s timer next.
    c.handleBack(); // no-op keep-alive for the binding lifecycle below
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(sync.calls, 1);

    sync.gate!.complete();
    await tester.pump();
    expect(sync.calls, 2, reason: 'follow-up sync right after startup');
    c.dispose();
  });

  testWidgets('periodic pull: 60 s after the last sync, then every 60 s', (
    tester,
  ) async {
    final h = await _setup(tester); // startup sync at t=0
    final base = h.sync.calls;

    await h.wait(const Duration(seconds: 59));
    expect(h.sync.calls, base);

    await h.wait(const Duration(seconds: 1));
    expect(h.sync.calls, base + 1);

    await h.wait(const Duration(seconds: 59));
    expect(h.sync.calls, base + 1);

    await h.wait(const Duration(seconds: 1));
    expect(h.sync.calls, base + 2);
    h.c.dispose();
  });

  testWidgets('a manual sync restarts the 60 s period from its end', (
    tester,
  ) async {
    final h = await _setup(tester); // startup sync at t=0
    final base = h.sync.calls;

    await h.wait(const Duration(seconds: 30));
    await h.c.syncNow();
    expect(h.sync.calls, base + 1);

    // The old pull (due at t=60) must not fire: the period now counts from
    // the manual sync at t=30, so the next pull is at t=90.
    await h.wait(const Duration(seconds: 30));
    expect(h.sync.calls, base + 1);
    await h.wait(const Duration(seconds: 30));
    expect(h.sync.calls, base + 2);
    h.c.dispose();
  });

  testWidgets('resume after 20 s syncs', (tester) async {
    final h = await _setup(tester);
    final base = h.sync.calls;

    await h.wait(const Duration(seconds: 20));
    await h.hide();
    await h.resume();
    expect(h.sync.calls, base + 1);
    h.c.dispose();
  });

  testWidgets('resume 5 s after a sync does not sync, and the pull stays on '
      'its 60 s schedule', (tester) async {
    final h = await _setup(tester); // startup sync at t=0
    final base = h.sync.calls;

    await h.wait(const Duration(seconds: 5));
    await h.hide();
    await h.resume();
    expect(h.sync.calls, base);

    // Still due at t=60 (counted from the startup sync), not t=65.
    await h.wait(const Duration(seconds: 55));
    expect(h.sync.calls, base + 1);
    h.c.dispose();
  });

  testWidgets('pause with a pending local change syncs immediately', (
    tester,
  ) async {
    final h = await _setup(tester);
    final base = h.sync.calls;

    await h.localChange();
    await h.hide();
    expect(h.sync.calls, base + 1);

    // The debounced sync was cancelled, not run a second time.
    await h.wait(const Duration(seconds: 5));
    expect(h.sync.calls, base + 1);
    h.c.dispose();
  });

  testWidgets('pause without a pending change does not sync', (tester) async {
    final h = await _setup(tester);
    final base = h.sync.calls;

    await h.hide();
    expect(h.sync.calls, base);
    h.c.dispose();
  });

  testWidgets('no periodic pulls while hidden', (tester) async {
    final h = await _setup(tester);
    final base = h.sync.calls;

    await h.hide();
    await h.wait(const Duration(minutes: 5));
    expect(h.sync.calls, base);
    h.c.dispose();
  });

  testWidgets(
    'overlapping triggers during a sync cause exactly one follow-up',
    (tester) async {
      final h = await _setup(tester);
      final base = h.sync.calls;

      h.sync.gate = Completer<void>();
      await h.localChange();
      await h.wait(const Duration(seconds: 2)); // sync 1 starts and blocks
      expect(h.sync.calls, base + 1);

      // Three more triggers while sync 1 runs: a resume and two local changes.
      await h.wait(const Duration(seconds: 20));
      await h.hide();
      await h.resume();
      await h.localChange();
      await h.wait(const Duration(seconds: 2));
      await h.localChange();
      await h.wait(const Duration(seconds: 2));
      expect(h.sync.calls, base + 1);

      h.sync.gate!.complete();
      await tester.pump();
      expect(h.sync.calls, base + 2);

      await tester.pump(Duration.zero);
      expect(h.sync.calls, base + 2);
      h.c.dispose();
    },
  );

  testWidgets('manual sync runs even within the resume throttle', (
    tester,
  ) async {
    final h = await _setup(tester);
    final base = h.sync.calls;

    await h.wait(const Duration(seconds: 3));
    await h.c.syncNow();
    expect(h.sync.calls, base + 1);
    h.c.dispose();
  });

  testWidgets('not logged in: no automatic syncs', (tester) async {
    final h = await _setup(tester, loggedIn: false);

    await h.localChange();
    await h.wait(const Duration(seconds: 2));
    await h.hide();
    await h.resume();
    await h.wait(const Duration(minutes: 5));
    expect(h.sync.calls, 0);
    h.c.dispose();
  });

  testWidgets('pbAutoSync off: no automatic syncs', (tester) async {
    final h = await _setup(tester, autoSync: false);

    await h.localChange();
    await h.wait(const Duration(seconds: 2));
    await h.hide();
    await h.resume();
    await h.wait(const Duration(minutes: 5));
    expect(h.sync.calls, 0);
    h.c.dispose();
  });

  testWidgets('turning pbAutoSync off stops the periodic pull', (tester) async {
    final h = await _setup(tester);
    final base = h.sync.calls;

    await h.c.updateSettings(h.c.settings.copyWith(pbAutoSync: false));
    await h.wait(const Duration(minutes: 5));
    expect(h.sync.calls, base);
    h.c.dispose();
  });

  testWidgets('stall watchdog clears stuck isSyncing after 30 s without progress', (
    tester,
  ) async {
    final h = await _setup(tester);
    final base = h.sync.calls;

    final stuckGate = Completer<void>();
    h.sync.gate = stuckGate;
    unawaited(h.c.syncNow());
    await tester.pump();
    expect(h.c.isSyncing, isTrue);
    expect(h.sync.calls, base + 1);

    await h.wait(const Duration(seconds: 29));
    expect(h.c.isSyncing, isTrue);

    await h.wait(const Duration(seconds: 1));
    expect(h.c.isSyncing, isFalse);
    expect(h.c.lastSyncError, contains('超时'));

    // Late completion of the aborted sync must not clobber state.
    stuckGate.complete();
    await tester.pump();
    expect(h.c.isSyncing, isFalse);
    h.c.dispose();
  });

  testWidgets('sync progress keeps watchdog alive during long sync', (
    tester,
  ) async {
    final h = await _setup(tester);

    final gate = Completer<void>();
    h.sync.gate = gate;
    unawaited(h.c.syncNow());
    await tester.pump();
    expect(h.c.isSyncing, isTrue);

    await h.wait(const Duration(seconds: 20));
    h.sync.lastOnProgress?.call(
      const PocketBaseSyncProgress(stage: '上传中', done: 12, total: 60),
    );
    await tester.pump();
    expect(h.c.syncProgress?.label, '上传中 12/60');

    await h.wait(const Duration(seconds: 20));
    expect(h.c.isSyncing, isTrue, reason: 'progress reset the 30 s watchdog');

    gate.complete();
    await tester.pump();
    expect(h.c.isSyncing, isFalse);
    expect(h.c.syncProgress, isNull);
    h.c.dispose();
  });

  testWidgets('resume after stale sync aborts old sync and starts fresh', (
    tester,
  ) async {
    final h = await _setup(tester);
    final base = h.sync.calls;

    final stuckGate = Completer<void>();
    h.sync.gate = stuckGate;
    unawaited(h.c.syncNow());
    await tester.pump();
    expect(h.c.isSyncing, isTrue);
    expect(h.sync.calls, base + 1);

    await h.hide();
    // Simulate time passing while app was suspended (26 s >= 25 s stale threshold,
    // without waiting past the 30 s watchdog).
    await h.wait(const Duration(seconds: 26));
    expect(h.c.isSyncing, isTrue);

    // Next sync should succeed immediately once resumed.
    h.sync.gate = null;
    await h.resume();
    expect(h.sync.calls, base + 2);
    expect(h.c.isSyncing, isFalse);

    // Old sync eventually resolves and is ignored.
    stuckGate.complete();
    await tester.pump();
    expect(h.sync.calls, base + 2);
    h.c.dispose();
  });
}
