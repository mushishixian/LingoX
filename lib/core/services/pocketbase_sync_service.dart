import 'dart:math' as math;

import 'package:lingox/core/models/models.dart';
import 'package:lingox/core/models/sync_models.dart';
import 'package:lingox/core/repository/lingo_repository.dart';
import 'package:lingox/core/services/pocketbase_client.dart';

class PocketBaseSyncProgress {
  final String stage;
  final int done;
  final int total;

  const PocketBaseSyncProgress({
    required this.stage,
    this.done = 0,
    this.total = 0,
  });

  String get label => total > 0 ? '$stage $done/$total' : '$stage...';
}

class PocketBaseSyncReport {
  final bool ok;
  final int pushed;
  final int pulled;
  final int deleted;
  final bool settingsUpdated;
  final String syncedAt;
  final String message;
  final bool authExpired;

  const PocketBaseSyncReport({
    required this.ok,
    this.pushed = 0,
    this.pulled = 0,
    this.deleted = 0,
    this.settingsUpdated = false,
    this.syncedAt = '',
    required this.message,
    this.authExpired = false,
  });

  bool get hasLocalChanges => pulled > 0 || deleted > 0 || settingsUpdated;
}

class PocketBaseSyncService {
  final LingoRepository repository;
  final PocketBaseClient client;

  /// Last successful token refresh by this instance (throttles refreshes for
  /// servers configured with a very short token lifetime).
  DateTime? _lastTokenRefreshAt;

  PocketBaseSyncService({
    required this.repository,
    required this.client,
  });

  Future<PocketBaseSyncReport> sync(
    AppSettings settings, {
    bool fullResync = false,
    void Function(PocketBaseSyncProgress progress)? onProgress,
    bool Function()? isCancelled,
  }) async {
    bool cancelled() => isCancelled?.call() ?? false;
    void reportProgress(String stage, {int done = 0, int total = 0}) {
      onProgress?.call(
        PocketBaseSyncProgress(stage: stage, done: done, total: total),
      );
    }

    final baseUrl = client.normalizeBaseUrl(settings.pbUrl);
    var effectiveSettings = settings;
    var token = settings.pbToken.trim();
    var userId = settings.pbUserId.trim();

    if (token.isEmpty || userId.isEmpty) {
      return const PocketBaseSyncReport(
        ok: false,
        message: '请先登录 PocketBase 同步账号',
      );
    }

    try {
      // PocketBase tokens expire. An expired/invalid token is silently
      // downgraded to guest on the records endpoints: listing then returns
      // an empty (owner-filtered) result and creating fails the create rule
      // with a generic 400 "Failed to create record." (no field detail), so
      // expiry must be detected from the JWT itself instead of relying on a
      // 401. Near expiry, extend the session via auth-refresh while the old
      // token is still valid (refreshing an expired token is rejected).
      final expiry = PocketBaseClient.tokenExpiry(token);
      if (expiry != null) {
        final now = DateTime.now().toUtc();
        if (!expiry.isAfter(now)) {
          return const PocketBaseSyncReport(
            ok: false,
            authExpired: true,
            message: '登录状态已过期，请重新登录',
          );
        }
        final lastRefresh = _lastTokenRefreshAt;
        final refreshThrottled =
            lastRefresh != null &&
            now.difference(lastRefresh) < const Duration(hours: 1);
        if (!refreshThrottled &&
            expiry.difference(now) <= const Duration(hours: 24)) {
          try {
            final auth = await client.authRefresh(baseUrl, token);
            token = auth.token;
            if (auth.userId.isNotEmpty) userId = auth.userId;
            _lastTokenRefreshAt = now;
            effectiveSettings = await repository.updateSettings(
              effectiveSettings.copyWith(pbToken: token, pbUserId: userId),
            );
          } on PocketBaseException catch (e) {
            if (e.isAuthError) {
              return const PocketBaseSyncReport(
                ok: false,
                authExpired: true,
                message: '登录状态已过期，请重新登录',
              );
            }
            // Transient refresh failure: continue with the still-valid token.
          }
        }
      }

      if (fullResync) {
        await repository.resetSyncState();
      }

      final local = await repository.exportSyncState();
      final isInitialOrFull = fullResync || local.lastRemoteCursor.isEmpty;

      reportProgress('拉取中');
      final remoteItems = await client.listSyncItems(
        baseUrl,
        token,
        updatedAfter: isInitialOrFull ? null : local.lastRemoteCursor,
        isCancelled: cancelled,
        onPage: (page, totalPages) {
          if (totalPages > 1) {
            reportProgress('拉取中', done: page, total: totalPages);
          }
        },
      );
      if (cancelled()) {
        return const PocketBaseSyncReport(ok: false, message: '同步已取消');
      }

      final remoteByKey = <String, SyncItemRecord>{};
      String? maxRemoteUpdated =
          local.lastRemoteCursor.isEmpty ? null : local.lastRemoteCursor;

      for (final r in remoteItems) {
        remoteByKey[r.compositeKey] = r;
        final ru = r.remoteUpdated;
        if (ru != null &&
            ru.isNotEmpty &&
            (maxRemoteUpdated == null || ru.compareTo(maxRemoteUpdated) > 0)) {
          maxRemoteUpdated = ru;
        }
      }

      final toApplyLocally = <SyncItemRecord>[];
      final toPushRemotely = <({SyncItemRecord item, String? existingId})>[];
      final localByKey = <String, SyncItemRecord>{
        for (final l in local.items) l.compositeKey: l,
      };

      // 1. Reconcile remote items against local items.
      for (final r in remoteItems) {
        final l = localByKey[r.compositeKey];
        if (l == null) {
          toApplyLocally.add(r);
          continue;
        }
        final cmp = _compareIso(r.clientUpdatedAt, l.clientUpdatedAt);
        if (cmp > 0) {
          toApplyLocally.add(r);
        } else if (cmp < 0) {
          if (l.entityType == SyncEntityType.settings && !r.deleted) {
            // Newer local settings must not erase keys this device never had:
            // upload them with the cloud's keys filled in, and fill them
            // locally too (the repository only fills, it won't overwrite).
            toPushRemotely.add((
              item: _withCloudSecrets(l, r),
              existingId: r.remoteId,
            ));
            if (effectiveSettings.pbSyncSettings) toApplyLocally.add(r);
          } else {
            toPushRemotely.add((item: l, existingId: r.remoteId));
          }
        }
      }

      // 2. Determine local items that need pushing.
      for (final l in local.items) {
        if (remoteByKey.containsKey(l.compositeKey)) {
          continue; // Already reconciled above.
        }
        // Skip pushing unreviewed seed vocab words when they were never mutated locally.
        if (l.entityType == SyncEntityType.vocab &&
            l.clientUpdatedAt == '1970-01-01T00:00:00.000Z') {
          continue;
        }
        final syncedVersion = local.syncedVersions[l.compositeKey];
        if (isInitialOrFull ||
            syncedVersion == null ||
            _compareIso(l.clientUpdatedAt, syncedVersion) > 0) {
          toPushRemotely.add((item: l, existingId: null));
        }
      }

      // 3. Push local changes first (in dependency order).
      final orderMap = {
        for (var i = 0; i < SyncEntityType.ordered.length; i++)
          SyncEntityType.ordered[i]: i,
      };
      toPushRemotely.sort(
        (a, b) => (orderMap[a.item.entityType] ?? 99).compareTo(
          orderMap[b.item.entityType] ?? 99,
        ),
      );

      var pushed = 0;
      // Checkpoint uploaded versions as we go, not only after the whole batch:
      // an interrupted/failed sync must not re-upload everything from scratch
      // (the AI data split made the first upload much larger).
      final pushedVersions = <String, String>{};
      Future<void> flushCheckpoint() async {
        if (pushedVersions.isEmpty) return;
        await repository.markSyncResult(
          pushedVersions: Map<String, String>.of(pushedVersions),
        );
        pushedVersions.clear();
      }

      if (toPushRemotely.isNotEmpty) {
        reportProgress('上传中', done: 0, total: toPushRemotely.length);
      }
      const pushConcurrency = 6;
      const checkpointEvery = 24;
      var sinceCheckpoint = 0;
      for (var start = 0; start < toPushRemotely.length; start += pushConcurrency) {
        if (cancelled()) {
          await flushCheckpoint();
          return const PocketBaseSyncReport(ok: false, message: '同步已取消');
        }
        final end = math.min(start + pushConcurrency, toPushRemotely.length);
        final chunk = toPushRemotely.sublist(start, end);
        final results = await Future.wait([
          for (final entry in chunk)
            () async {
              try {
                final saved = await client.upsertSyncItem(
                  baseUrl,
                  token,
                  ownerId: userId,
                  item: entry.item,
                  existingRecordId: entry.existingId,
                );
                return (entry: entry, saved: saved, error: null, stack: null);
              } catch (e, st) {
                return (entry: entry, saved: null, error: e, stack: st);
              }
            }(),
        ]);
        Object? firstError;
        StackTrace? firstStack;
        for (final r in results) {
          if (r.error != null) {
            firstError ??= r.error;
            firstStack ??= r.stack;
            continue;
          }
          final saved = r.saved!;
          pushed++;
          pushedVersions[r.entry.item.compositeKey] =
              r.entry.item.clientUpdatedAt;
          final ru = saved.remoteUpdated;
          if (ru != null &&
              ru.isNotEmpty &&
              (maxRemoteUpdated == null || ru.compareTo(maxRemoteUpdated) > 0)) {
            maxRemoteUpdated = ru;
          }
          sinceCheckpoint++;
        }
        reportProgress('上传中', done: pushed, total: toPushRemotely.length);
        if (sinceCheckpoint >= checkpointEvery) {
          await flushCheckpoint();
          sinceCheckpoint = 0;
        }
        if (firstError != null) {
          await flushCheckpoint();
          if (cancelled()) {
            return const PocketBaseSyncReport(ok: false, message: '同步已取消');
          }
          Error.throwWithStackTrace(
            firstError,
            firstStack ?? StackTrace.current,
          );
        }
      }
      await flushCheckpoint();
      if (cancelled()) {
        return const PocketBaseSyncReport(ok: false, message: '同步已取消');
      }

      // 4. Apply remote changes locally.
      if (toApplyLocally.isNotEmpty) {
        reportProgress('保存中');
      }
      final applyRes = await repository.applyRemoteSyncItems(
        toApplyLocally,
        newCursor: maxRemoteUpdated,
        syncSettings: effectiveSettings.pbSyncSettings,
      );

      await repository.markSyncResult(cursor: maxRemoteUpdated);

      final nowIso = DateTime.now().toUtc().toIso8601String();
      final parts = <String>[
        if (pushed > 0) '上传 $pushed',
        if (applyRes.pulled > 0) '拉取 ${applyRes.pulled}',
        if (applyRes.deleted > 0) '删除 ${applyRes.deleted}',
      ];
      final summary = parts.isEmpty ? '已是最新' : '同步完成（${parts.join(' / ')}）';

      return PocketBaseSyncReport(
        ok: true,
        pushed: pushed,
        pulled: applyRes.pulled,
        deleted: applyRes.deleted,
        settingsUpdated: applyRes.settingsUpdated,
        syncedAt: nowIso,
        message: summary,
      );
    } on PocketBaseException catch (e) {
      // A bare "Failed to create/update record." (no field detail appended)
      // is PocketBase rejecting the record API rule, which is what an
      // expired/invalid token downgraded to guest hits. Treat it like an
      // auth error so the user is prompted to log in again instead of
      // seeing the cryptic server message.
      final ruleFailure =
          e.message == 'Failed to create record.' ||
          e.message == 'Failed to update record.';
      final authExpired = e.isAuthError || ruleFailure;
      return PocketBaseSyncReport(
        ok: false,
        authExpired: authExpired,
        message: authExpired ? '登录状态已过期，请重新登录' : e.message,
      );
    } catch (e) {
      return PocketBaseSyncReport(ok: false, message: '同步异常：$e');
    }
  }

  static SyncItemRecord _withCloudSecrets(
    SyncItemRecord local,
    SyncItemRecord remote,
  ) => SyncItemRecord(
    entityType: local.entityType,
    syncKey: local.syncKey,
    clientUpdatedAt: local.clientUpdatedAt,
    deleted: local.deleted,
    payload: AppSettings.fromJson(
      local.payload,
    ).fillSecretsFrom(AppSettings.fromJson(remote.payload)).toSyncJson(),
    deviceId: local.deviceId,
    remoteId: local.remoteId,
    remoteUpdated: local.remoteUpdated,
  );

  static int _compareIso(String a, String b) {
    final dtA = DateTime.tryParse(a);
    final dtB = DateTime.tryParse(b);
    if (dtA != null && dtB != null) {
      return dtA.compareTo(dtB);
    }
    return a.compareTo(b);
  }
}
