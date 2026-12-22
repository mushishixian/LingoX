import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lingox/core/storage/local_store.dart';
import 'package:lingox/core/storage/rust_local_store.dart';

/// The Rust store on the real `lingox_core` library. Skipped when the
/// release library has not been built (`cargo build --release` in rust/).
void main() {
  const libraryPath = 'rust/target/release/liblingox_core.so';

  setUp(() {
    if (!File(libraryPath).existsSync()) {
      markTestSkipped('rust/target/release/liblingox_core.so not built');
    }
  });

  test('incremental row write survives close and reopen', () async {
    final dir = await Directory.systemTemp.createTemp('lingox_rust_store');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/lingox.db';

    final store = await RustLocalStore.tryOpen(
      path,
      libraryPath: libraryPath,
    );
    expect(store, isNotNull);
    final ok = store!.writeRowsIncremental(
      collection: LocalCollection.cards,
      rows: [
        {'id': '101', 'front': '你好', 'nextReviewAt': '2026-01-01T00:00:00Z'},
      ],
      entityKeys: const {'study_card:101': 'sc_1'},
      entityUpdatedAt: const {'study_card|sc_1': '2026-01-01T00:00:00Z'},
    );
    expect(ok, isTrue);
    await store.flushSaves();
    store.close();
    await store.flushSaves();

    final reopened = await RustLocalStore.tryOpen(
      path,
      libraryPath: libraryPath,
    );
    expect(reopened, isNotNull);
    final snapshot = reopened!.loadSnapshot();
    expect(snapshot.rows(LocalCollection.cards), hasLength(1));
    expect(snapshot.rows(LocalCollection.cards).first['front'], '你好');
    expect(snapshot.entityKeys['study_card:101'], 'sc_1');
    expect(snapshot.entityUpdatedAt['study_card|sc_1'], '2026-01-01T00:00:00Z');
    reopened.close();
    await reopened.flushSaves();
  });

  test('full snapshot write and update survive reopen', () async {
    final dir = await Directory.systemTemp.createTemp('lingox_rust_store');
    addTearDown(() => dir.delete(recursive: true));
    final path = '${dir.path}/lingox.db';

    final store = await RustLocalStore.tryOpen(
      path,
      libraryPath: libraryPath,
    );
    expect(store, isNotNull);
    store!.writeSnapshot(
      LocalSnapshot(
        settings: const {'themeColor': 'blue'},
        nextId: 42,
        collections: {
          LocalCollection.cards: [
            {'id': '7', 'front': 'one'},
          ],
          LocalCollection.vocab: [
            {'id': '1', 'word': 'hi'},
          ],
        },
        deviceId: 'dev-1',
      ),
    );
    await store.flushSaves();

    // Update the same row and drop the vocab row via a second snapshot.
    store.writeSnapshot(
      LocalSnapshot(
        settings: const {'themeColor': 'blue'},
        nextId: 43,
        collections: {
          LocalCollection.cards: [
            {'id': '7', 'front': 'uno'},
          ],
        },
        deviceId: 'dev-1',
      ),
    );
    await store.flushSaves();
    store.close();
    await store.flushSaves();

    final reopened = await RustLocalStore.tryOpen(
      path,
      libraryPath: libraryPath,
    );
    final snapshot = reopened!.loadSnapshot();
    expect(snapshot.rows(LocalCollection.cards).single['front'], 'uno');
    expect(snapshot.rows(LocalCollection.vocab), isEmpty);
    expect(snapshot.nextId, 43);
    expect(snapshot.settings?['themeColor'], 'blue');
    reopened.close();
    await reopened.flushSaves();
  });
}
