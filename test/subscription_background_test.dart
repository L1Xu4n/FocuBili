import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';
import 'package:focubili/models/subscription.dart';
import 'package:focubili/services/bilibili_public_content_service.dart';
import 'package:focubili/services/device_status_service.dart';
import 'package:focubili/services/subscription_background_service.dart';
import 'package:focubili/services/subscription_service.dart';
import 'package:focubili/services/subscription_snapshot_store.dart';

import 'subscription_service_test.dart' show Content, item, source;

class _NetworkStatus extends Fake implements DeviceStatusService {
  DeviceNetworkStatus status = const DeviceNetworkStatus(
    type: DeviceNetworkType.wifi,
  );

  /// Supplies the current synthetic network state to the worker.
  @override
  Future<DeviceNetworkStatus> loadNetworkStatus() async => status;
}

class _WorkmanagerPlatform extends WorkmanagerPlatform {
  final requests = <(NetworkType?, ExistingPeriodicWorkPolicy?, Object?)>[];

  /// Records constraints and generation at the Android scheduler boundary.
  @override
  Future<void> registerPeriodicTask(
    String uniqueName,
    String taskName, {
    Duration? frequency,
    Duration? flexInterval,
    Map<String, dynamic>? inputData,
    Duration? initialDelay,
    Constraints? constraints,
    ExistingPeriodicWorkPolicy? existingWorkPolicy,
    BackoffPolicy? backoffPolicy,
    Duration? backoffPolicyDelay,
    String? tag,
    ForegroundServiceConfig? foregroundServiceConfig,
  }) async {
    requests.add((
      constraints?.networkType,
      existingWorkPolicy,
      inputData?['generation'],
    ));
  }
}

/// Simulates the atomic-store mutation contract, including commit failure.
/// Android integration tests exercise the real sqflite backend separately.
class AtomicSnapshots implements SubscriptionSnapshotStore {
  String? value, backup, quarantine;
  bool failCommit = false;
  String? Function(String current, String proposed)? conflictOnce;
  int forcedConflicts = 0;
  Future<void> queue = Future.value();
  @override
  Future<String?> read() async {
    await queue;
    return value;
  }

  @override
  Future<String?> readForExport() => read();

  @override
  Future<String?> recover(bool Function(String) validate) async {
    await queue;
    if (value != null && validate(value!)) return value;
    if (backup == null || !validate(backup!)) return null;
    quarantine = value;
    value = backup;
    return value;
  }

  @override
  Future<T> transact<T>(
    FutureOr<T> Function(String?, void Function(String)) action,
  ) {
    final next = queue.then((_) async {
      String? pending;
      var result = await action(value, (v) => pending = v);
      if (value != null && pending != null && conflictOnce != null) {
        final concurrent = conflictOnce!(value!, pending!);
        if (concurrent != null) {
          // Simulate a different engine committing between read and CAS.
          // Discard this attempt's proposed snapshot and replay the SAME action.
          conflictOnce = null;
          forcedConflicts++;
          backup = value;
          value = concurrent;
          pending = null;
          result = await action(value, (v) => pending = v);
        }
      }
      if (pending != null) {
        if (failCommit) throw StateError('disk full');
        if (value != pending) backup = value;
        value = pending;
      }
      return result;
    });
    queue = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  int get generation => (jsonDecode(value!) as Map)['generation'] as int;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  late AtomicSnapshots store;
  late Content content;
  final scheduled = <(bool, int)>[];
  var now = DateTime(2026, 10, 5);

  /// Creates a service using the same snapshot across foreground and worker runs.
  Future<SubscriptionService> create({DeviceStatusService? network}) async {
    final service = SubscriptionService(
      snapshotStore: store,
      contentService: content,
      clock: () => now,
      deviceStatusService: network,
      backgroundScheduler: (enabled, generation) async {
        scheduled.add((enabled, generation));
      },
    );
    addTearDown(service.dispose);
    await service.initialize();
    return service;
  }

  setUp(() {
    store = AtomicSnapshots();
    content = Content()
      ..pages[1] = [
        [item('old')],
      ];
    scheduled.clear();
    now = DateTime(2026, 10, 5);
  });
  Future<SubscriptionService> baseline() async {
    final ui = await create();
    await ui.addSource(source(1));
    await ui.setEnabled(true);
    ui.setForeground(true);
    await ui.refresh(manual: true);
    ui.setForeground(false);
    await ui.setNotificationsEnabled(true);
    await ui.setBackgroundRefreshEnabled(true);
    now = now.add(const Duration(hours: 2));
    return ui;
  }

  test(
    'Android schedule uses unmetered with the update policy when opted in',
    () async {
      final original = WorkmanagerPlatform.instance;
      final platform = _WorkmanagerPlatform();
      WorkmanagerPlatform.instance = platform;
      addTearDown(() => WorkmanagerPlatform.instance = original);
      await SubscriptionBackgroundScheduler.configure(true, 1);
      await SubscriptionBackgroundScheduler.configure(
        true,
        2,
        wifiOnlyBackgroundRefresh: true,
      );
      expect(platform.requests, [
        (NetworkType.connected, ExistingPeriodicWorkPolicy.update, 1),
        (NetworkType.unmetered, ExistingPeriodicWorkPolicy.update, 2),
      ]);
    },
  );

  test(
    'worker rechecks persisted unmetered policy before requesting pages',
    () async {
      final ui = await baseline();
      final previousGeneration = store.generation;
      await ui.setWifiOnlyBackgroundRefresh(true);
      expect(store.generation, greaterThan(previousGeneration));
      expect(
        (await ui.exportPreferenceFlags())['wifiOnlyBackgroundRefresh'],
        isTrue,
      );
      final network = _NetworkStatus();
      final worker = await create(network: network);
      expect(worker.wifiOnlyBackgroundRefresh, isTrue);
      final calls = content.calls.length;
      await worker.runBackgroundCheck(store.generation);
      expect(content.calls.length, calls);
      network.status = DeviceNetworkStatus.fromLegacyType(
        DeviceNetworkType.mobile,
      );
      await worker.runBackgroundCheck(store.generation);
      expect(content.calls.length, calls);
      network.status = const DeviceNetworkStatus(
        type: DeviceNetworkType.ethernet,
        metered: DeviceNetworkMeteredStatus.unmetered,
      );
      await worker.runBackgroundCheck(previousGeneration);
      expect(content.calls.length, calls);
      await worker.runBackgroundCheck(store.generation);
      expect(content.calls.length, greaterThan(calls));
    },
  );

  test(
    'iOS worker preserves page progress when Wi-Fi becomes metered',
    () async {
      final ui = await baseline();
      await ui.setNotificationsEnabled(false);
      await ui.setWifiOnlyBackgroundRefresh(true);
      final generation = store.generation;
      final network = _NetworkStatus()
        ..status = const DeviceNetworkStatus(
          type: DeviceNetworkType.wifi,
          metered: DeviceNetworkMeteredStatus.unmetered,
        );
      content.pages[1] = [
        [item('first'), item('old')],
        [item('second')],
      ];
      content.calls.clear();
      content.onPageServed = (_, page) {
        if (page == 1) {
          network.status = DeviceNetworkStatus.fromLegacyType(
            DeviceNetworkType.mobile,
          );
        }
      };

      const channel = MethodChannel('focubili/test/subscription_worker');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final completions = <Object?>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'ready') {
          return {'runId': 'network-switch', 'generation': generation};
        }
        completions.add(call.arguments);
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      await runAppleSubscriptionWorker(
        channel: channel,
        createService: () => SubscriptionService(
          snapshotStore: store,
          contentService: content,
          clock: () => now,
          deviceStatusService: network,
          backgroundScheduler: (_, _) async {},
        ),
      );

      expect(content.calls, ['1:1']);
      expect(completions, [
        {'runId': 'network-switch', 'success': true},
      ]);
      await ui.reload();
      final checkpoint = ui.checkpoint(source(1).key)!;
      expect(checkpoint.nextPage, 2);
      expect(ui.feed.map((entry) => entry.bvid), contains('first'));
      expect(checkpoint.error, isNull);
      expect(checkpoint.retryAt, isNull);
      expect(checkpoint.failures, 0);
      expect(checkpoint.scanHadFailure, isFalse);
      expect((jsonDecode(store.value!) as Map)['riskControlUntil'], isNull);
    },
  );

  test(
    'worker defers an in-flight socket failure and resumes without backoff',
    () async {
      final ui = await baseline();
      await ui.setWifiOnlyBackgroundRefresh(true);
      final generation = store.generation;
      const wifi = DeviceNetworkStatus(
        type: DeviceNetworkType.wifi,
        metered: DeviceNetworkMeteredStatus.unmetered,
      );
      final network = _NetworkStatus()..status = wifi;
      final worker = await create(network: network);
      content.pages[1] = [
        [item('first'), item('old')],
        [item('second')],
        [item('third')],
      ];
      content.calls.clear();
      // Page 2 has passed the Wi-Fi gate by the time its request fails.
      content.failure = (_, page) {
        if (page != 2) return null;
        network.status = DeviceNetworkStatus.fromLegacyType(
          DeviceNetworkType.mobile,
        );
        return const SocketException('connection lost on network switch');
      };

      await worker.runBackgroundCheck(generation);

      expect(content.calls, ['1:1', '1:2']);
      final checkpoint = worker.checkpoint(source(1).key)!;
      expect(checkpoint.nextPage, 2);
      expect(worker.backgroundStatus, contains('已暂停后台检查'));
      expect(checkpoint.failures, 0);
      expect(checkpoint.retryAt, isNull);
      expect(checkpoint.error, isNull);
      expect(checkpoint.scanHadFailure, isFalse);
      expect((jsonDecode(store.value!) as Map)['riskControlUntil'], isNull);

      network.status = wifi;
      content.failure = null;
      content.calls.clear();
      await worker.runBackgroundCheck(generation);

      expect(content.calls, ['1:1', '1:2', '1:3']);
      expect(worker.backgroundStatus, '后台检查完成');
    },
  );

  test(
    'worker defers a nav socket failure but backs off on malformed or denied nav responses',
    () async {
      String? response;
      final ui = await baseline();
      await ui.setWifiOnlyBackgroundRefresh(true);
      final generation = store.generation;
      const wifi = DeviceNetworkStatus(
        type: DeviceNetworkType.wifi,
        metered: DeviceNetworkMeteredStatus.unmetered,
      );
      final network = _NetworkStatus()..status = wifi;
      final worker = SubscriptionService(
        snapshotStore: store,
        contentService: BilibiliHttpPublicContentService(
          // 切网时通过真实公开内容客户端触发 nav 的异常包装。
          requestJson: (endpoint) async {
            expect(endpoint.path, '/x/web-interface/nav');
            network.status = DeviceNetworkStatus.fromLegacyType(
              DeviceNetworkType.mobile,
            );
            return switch (response) {
              null => throw const SocketException('network changed during nav'),
              final payload => payload,
            };
          },
        ),
        clock: () => now,
        deviceStatusService: network,
        backgroundScheduler: (_, _) async {},
      );
      addTearDown(worker.dispose);
      await worker.initialize();

      for (final payload in [null, '{invalid', '{"code":-400}']) {
        response = payload;
        network.status = wifi;
        await worker.runBackgroundCheck(generation);
        final checkpoint = worker.checkpoint(source(1).key)!;
        expect(checkpoint.failures, payload == null ? 0 : greaterThan(0));
        if (payload == null) {
          expect(checkpoint.retryAt, isNull);
          expect(worker.backgroundStatus, contains('已暂停后台检查'));
        } else {
          expect(checkpoint.retryAt, isNotNull);
          now = checkpoint.retryAt!.add(const Duration(minutes: 1));
        }
      }
    },
  );

  test(
    'default off, migration preserves old JSON and missing image fields',
    () async {
      final ui = await create();
      expect(ui.backgroundRefreshEnabled, false);
      expect(ui.maxSources, 100);
      expect(content.calls, isEmpty);
      final old = source(1).toJson()..remove('imageUrl');
      expect(SubscriptionSource.fromJson(old).imageUrl, '');
      final withImage = SubscriptionSource(
        kind: SubscriptionKind.creator,
        mid: 1,
        name: 'UP',
        token: 'x',
        imageUrl: 'https://example.com/avatar.png',
      );
      expect(
        SubscriptionSource.fromJson(
          withImage.withPaused(true).toJson(),
        ).imageUrl,
        withImage.imageUrl,
      );
      final prefs = await SharedPreferences.getInstance();
      final legacy = store.value!;
      await prefs.setString(SubscriptionService.storageKey, legacy);
      store = AtomicSnapshots();
      final migrated = await create();
      expect(migrated.backgroundRefreshEnabled, false);
      expect(prefs.getString(SubscriptionService.storageKey), legacy);
      expect(store.value, legacy);
    },
  );

  test(
    'fresh headless instance checks and durable claims survive restart',
    () async {
      final ui = await baseline();
      content.pages[1] = [
        [item('new'), item('old')],
      ];
      var notifications = 0;
      final worker = await create();
      worker.notifySummary = (count) async {
        notifications += count;
        return true;
      };
      await worker.runBackgroundCheck(store.generation);
      expect(worker.unreadCount, 1);
      expect(worker.lastBackgroundCheckAt, now);
      expect(notifications, 1);
      await ui.reload();
      expect(ui.feed.single.bvid, 'new');
      final restarted = await create();
      restarted.notifySummary = worker.notifySummary;
      now = now.add(const Duration(hours: 2));
      await restarted.runBackgroundCheck(store.generation);
      expect(notifications, 1);
      expect(restarted.unreadCount, 1);
    },
  );

  test(
    'first background baseline never imports or notifies historical videos',
    () async {
      final ui = await create();
      await ui.addSource(source(1));
      await ui.setEnabled(true);
      await ui.setNotificationsEnabled(true);
      await ui.setBackgroundRefreshEnabled(true);
      final worker = await create();
      var notifications = 0;
      worker.notifySummary = (count) async {
        notifications += count;
        return true;
      };
      await worker.runBackgroundCheck(store.generation);
      expect(worker.feed, isEmpty);
      expect(worker.checkpoint(source(1).key)!.initialized, true);
      expect(notifications, 0);
    },
  );

  test(
    'foreground read state survives concurrent background discovery',
    () async {
      final ui = await baseline();
      content.pages[1] = [
        [item('one'), item('old')],
      ];
      final worker = await create();
      await worker.runBackgroundCheck(store.generation);
      await ui.reload();
      now = now.add(const Duration(hours: 2));
      content.pages[1] = [
        [item('two'), item('one'), item('old')],
      ];
      final hold = Completer<void>();
      content.hold = hold;
      final pending = worker.runBackgroundCheck(store.generation);
      await Future<void>.delayed(Duration.zero);
      await ui.markRead('one');
      hold.complete();
      await pending;
      await ui.reload();
      expect(ui.feed.firstWhere((e) => e.bvid == 'one').readAt, isNotNull);
      expect(ui.feed.map((e) => e.bvid), contains('two'));
    },
  );

  test(
    'disable invalidates in-flight worker and old scheduled generations',
    () async {
      final ui = await baseline();
      content.pages[1] = [
        [item('new'), item('old')],
      ];
      final hold = Completer<void>();
      content.hold = hold;
      final worker = await create();
      var notifications = 0;
      worker.notifySummary = (count) async {
        notifications += count;
        return true;
      };
      final generation = store.generation;
      final pending = worker.runBackgroundCheck(generation);
      await Future<void>.delayed(Duration.zero);
      await ui.setBackgroundRefreshEnabled(false);
      hold.complete();
      await pending;
      await ui.reload();
      expect(ui.feed, isEmpty);
      expect(notifications, 0);
      expect(scheduled.last.$1, false);
      final calls = content.calls.length;
      await (await create()).runBackgroundCheck(generation);
      expect(content.calls.length, calls);
    },
  );

  test(
    'pause delete and new source cannot be overwritten by stale scan',
    () async {
      final ui = await baseline();
      final worker = await create();
      content.pages[1] = [
        [item('new'), item('old')],
      ];
      final hold = Completer<void>();
      content.hold = hold;
      final pending = worker.runBackgroundCheck(store.generation);
      await Future<void>.delayed(Duration.zero);
      await ui.pauseSource(source(1).key, true);
      await ui.deleteSource(source(1).key);
      await ui.addSource(source(2));
      hold.complete();
      await pending;
      await ui.reload();
      expect(ui.sources.single.mid, 2);
      expect(ui.feed, isEmpty);
    },
  );

  test(
    'denied notifications keep unread; persisted claim prevents duplicate hints',
    () async {
      await baseline();
      content.pages[1] = [
        [item('new'), item('old')],
      ];
      var attempts = 0;
      final worker = await create();
      worker.notifySummary = (_) async {
        attempts++;
        return false;
      };
      await worker.runBackgroundCheck(store.generation);
      expect(worker.unreadCount, 1);
      now = now.add(const Duration(hours: 2));
      final restarted = await create();
      restarted.notifySummary = worker.notifySummary;
      await restarted.runBackgroundCheck(store.generation);
      expect(attempts, 1);
      expect(restarted.unreadCount, 1);
    },
  );

  test(
    'failed transaction rolls back configuration without losing sources',
    () async {
      final ui = await baseline();
      final before = store.value;
      store.failCommit = true;
      await expectLater(
        ui.setBackgroundRefreshEnabled(false),
        throwsA(isA<SubscriptionStorageException>()),
      );
      expect(store.value, before);
      expect(ui.backgroundRefreshEnabled, true);
      expect(ui.sources.length, 1);
      store.failCommit = false;
      await ui.setBackgroundRefreshEnabled(false);
      expect(ui.backgroundRefreshEnabled, false);
    },
  );
  test(
    'corrupt primary recovers transactional backup and preserves corrupt evidence',
    () async {
      await baseline();
      final expected = store.backup;
      store.value = '{broken';
      final recovered = await create();
      expect(recovered.storageError, contains('恢复'));
      expect(store.value, expected);
      expect(store.quarantine, '{broken');
      expect(recovered.sources.single.mid, 1);
    },
  );
  test(
    'corrupt primary and backup fail closed without importing stale preferences',
    () async {
      await baseline();
      store.value = '{broken';
      store.backup = '{also broken';
      final recovered = await create();
      expect(recovered.storageError, contains('无法读取'));
      expect(store.value, '{broken');
      await expectLater(
        recovered.addSource(source(2)),
        throwsA(isA<SubscriptionStorageException>()),
      );
    },
  );
  test(
    '100 mixed sources persist; 101st is rejected without a write',
    () async {
      final ui = await create();
      for (var mid = 1; mid <= 50; mid++) {
        await ui.addSource(source(mid));
        await ui.addSource(source(mid, collection: true));
      }
      final paused = source(1).key;
      await ui.pauseSource(paused, true);
      final before = store.value;
      final restored = await create();
      expect(restored.sources, hasLength(100));
      expect(
        restored.sources.where((entry) => entry.paused).single.key,
        paused,
      );
      expect((await restored.exportLocalData())['sources'], hasLength(100));

      // A duplicate does not use another slot or modify the existing source.
      await restored.addSource(source(1));
      await expectLater(
        restored.addSource(source(51)),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('最多 100 个订阅源'),
          ),
        ),
      );
      expect(store.value, before);
      expect(restored.sources, hasLength(100));
      expect(content.calls, isEmpty);

      await restored.deleteSource(paused);
      await restored.addSource(source(51));
      expect(restored.sources, hasLength(100));
      expect(restored.sources.last.key, source(51).key);
    },
  );

  test(
    'two concurrent engines discover and claim each item only once',
    () async {
      await baseline();
      content.pages[1] = [
        [item('new'), item('old')],
      ];
      final hold = Completer<void>();
      content.hold = hold;
      final a = await create(), b = await create();
      var notified = 0;
      a.notifySummary = b.notifySummary = (count) async {
        notified += count;
        return true;
      };
      final generation = store.generation;
      final both = Future.wait([
        a.runBackgroundCheck(generation),
        b.runBackgroundCheck(generation),
      ]);
      await Future<void>.delayed(Duration.zero);
      hold.complete();
      await both;
      await a.reload();
      expect(a.feed.length, 1);
      expect(notified, 1);
    },
  );

  test(
    'scheduling failure is visible and restart reconciliation can retry',
    () async {
      final ui = SubscriptionService(
        snapshotStore: store,
        contentService: content,
        backgroundScheduler: (_, _) async {
          throw StateError('scheduler unavailable');
        },
      );
      addTearDown(ui.dispose);
      await ui.initialize();
      await ui.setEnabled(true);
      await ui.setBackgroundRefreshEnabled(true);
      expect(ui.backgroundStatus, contains('安排失败'));
      expect(ui.backgroundRefreshEnabled, true);
      final restarted = await create();
      await restarted.reconcileBackgroundSchedule();
      expect(scheduled.last.$1, true);
    },
  );
  test(
    'CAS replay preserves scanned discoveries and concurrent read state',
    () async {
      await baseline();
      content.pages[1] = [
        [item('prior'), item('old')],
      ];
      final worker = await create();
      await worker.runBackgroundCheck(store.generation);
      now = now.add(const Duration(hours: 2));
      content.pages[1] = [
        [item('new'), item('prior'), item('old')],
      ];
      final readAt = now.toIso8601String();
      store.conflictOnce = (current, proposed) {
        final next = jsonDecode(proposed) as Map<String, dynamic>;
        if (!(next['feed'] as List).any((e) => (e as Map)['bvid'] == 'new')) {
          return null;
        }
        final latest = jsonDecode(current) as Map<String, dynamic>;
        for (final item in latest['feed'] as List) {
          if ((item as Map)['bvid'] == 'prior') item['readAt'] = readAt;
        }
        return jsonEncode(latest);
      };
      var notifications = 0;
      worker.notifySummary = (count) async {
        notifications += count;
        return true;
      };
      await worker.runBackgroundCheck(store.generation);
      expect(store.forcedConflicts, 1);
      expect(worker.feed.map((e) => e.bvid), containsAll(['new', 'prior']));
      expect(
        worker.feed
            .firstWhere((e) => e.bvid == 'prior')
            .readAt!
            .toIso8601String(),
        readAt,
      );
      expect(worker.checkpoint(source(1).key)!.seen, contains('new'));
      expect(notifications, 1);
      final restarted = await create();
      expect(restarted.feed.map((e) => e.bvid), contains('new'));
      expect(
        restarted.feed.firstWhere((e) => e.bvid == 'prior').readAt,
        isNotNull,
      );
      now = now.add(const Duration(hours: 2));
      restarted.notifySummary = worker.notifySummary;
      await restarted.runBackgroundCheck(store.generation);
      expect(notifications, 1);
    },
  );
}
