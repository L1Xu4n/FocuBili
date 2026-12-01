import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:crypto/crypto.dart';
// HTTP-backed content clients can surface this type from the existing dependency.
// ignore: depend_on_referenced_packages
import 'package:http/http.dart' show ClientException;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/public_profile.dart';
import '../models/subscription.dart';
import '../models/subscription_history.dart';
import 'subscription_history_store.dart';
import 'subscription_request_scope.dart';
import 'bilibili_public_content_service.dart';
import 'bilibili_lookup_exception.dart';
import 'device_status_service.dart';
import '../platform/app_platform.dart';
import 'subscription_snapshot_store.dart';
import 'subscription_background_service.dart';
import 'native_subscription_scheduler.dart';
import 'subscription_notification_delivery.dart';

/// Device-local polling with platform-owned scheduling. No cloud writes.
class SubscriptionService extends ChangeNotifier {
  /// Creates the subscription service with injectable scheduling and scan policy.
  SubscriptionService({
    BilibiliPublicContentService? contentService,
    Future<SharedPreferences> Function()? preferencesLoader,
    DateTime Function()? clock,
    Timer Function(Duration, void Function())? retentionTimerFactory,
    SubscriptionSnapshotStore? snapshotStore,
    SubscriptionHistoryStore? historyStore,
    Future<void> Function(bool enabled, int generation)? backgroundScheduler,
    DeviceStatusService? deviceStatusService,
    Duration Function(int consecutiveIdleScans)? idleRefreshInterval,
    this.pageBudget = 20,
    this.maxSources = 100,
    this.requestTimeout = const Duration(seconds: 30),
    AppPlatform? platform,
    NativeSubscriptionScheduler? nativeScheduler,
  }) : _platform = platform ?? AppPlatformDetector.current,
       _nativeScheduler =
           nativeScheduler ??
           (backgroundScheduler == null &&
                   !AppPlatformDetector.isFlutterTest &&
                   (platform ?? AppPlatformDetector.current) !=
                       AppPlatform.android
               ? NativeSubscriptionScheduler(
                   platform: platform ?? AppPlatformDetector.current,
                 )
               : null),
       content = contentService ?? BilibiliHttpPublicContentService(),
       _preferencesLoader = preferencesLoader ?? SharedPreferences.getInstance,
       _clock = clock ?? DateTime.now,
       _deviceStatusService =
           deviceStatusService ?? const NativeDeviceStatusService(),
       _idleRefreshInterval =
           idleRefreshInterval ?? _defaultIdleRefreshInterval,
       _retentionTimerFactory =
           retentionTimerFactory ??
           (AppPlatformDetector.isFlutterTest ? null : Timer.new),
       _snapshotStore =
           snapshotStore ??
           (preferencesLoader == null &&
                   (AppPlatformDetector.current == AppPlatform.android ||
                       AppPlatformDetector.current == AppPlatform.ios) &&
                   !AppPlatformDetector.isFlutterTest
               ? SqliteSubscriptionSnapshotStore()
               : null),
       _backgroundScheduler = backgroundScheduler,
       historyStorage =
           historyStore ??
           (AppPlatformDetector.isFlutterTest
               ? MemorySubscriptionHistoryStore()
               : FileSubscriptionHistoryStore());
  static final SubscriptionService instance = SubscriptionService();
  static const storageKey = 'focubili_subscriptions_v1';
  static const backupKey = '${storageKey}_backup';
  static const displayLimit = 500;
  static const feedRetention = Duration(days: 14);
  final AppPlatform _platform;
  final NativeSubscriptionScheduler? _nativeScheduler;
  final BilibiliPublicContentService content;
  final SubscriptionHistoryStore historyStorage;
  final String _instanceId =
      '${DateTime.now().microsecondsSinceEpoch}_${Random().nextInt(1 << 32)}';
  int _leaseSequence = 0, _unifiedRestoreSequence = 0;
  String? _leaseOwner;
  DateTime? _leaseUntil;
  String? _roundLease;
  Completer<void>? _localLeaseDone;
  Map<String, SubscriptionHistoryJob> _historyJobs = {};
  final Map<String, Future<void>> _historyRuns = {};
  final Map<String, SubscriptionRequestScope> _requests = {};
  SubscriptionHistoryJob? historyJob(String sourceKey) =>
      _historyJobs[sourceKey];
  bool historyRunning(String sourceKey) => _historyRuns.containsKey(sourceKey);
  void _cancelRequests() {
    for (final request in _requests.values.toList()) {
      request.cancel();
    }
  }

  final Future<SharedPreferences> Function() _preferencesLoader;
  final DateTime Function() _clock;
  final DeviceStatusService _deviceStatusService;
  final Duration Function(int) _idleRefreshInterval;
  DateTime? _riskControlUntil;
  bool _riskControlProbe = false;
  Timer? _scheduledBackground;
  final Timer Function(Duration, void Function())? _retentionTimerFactory;
  final SubscriptionSnapshotStore? _snapshotStore;
  final Future<void> Function(bool enabled, int generation)?
  _backgroundScheduler;
  bool backgroundRefreshEnabled = false;
  bool _wifiOnlyBackgroundRefresh = false;

  /// Whether background requests require a known unmetered network.
  bool get wifiOnlyBackgroundRefresh => _wifiOnlyBackgroundRefresh;
  DateTime? lastBackgroundCheckAt;
  String? backgroundStatus;
  int _generation = 0, _refreshGeneration = 0, _backgroundCursor = 0;
  int? _backgroundRunGeneration;
  bool _backgroundNetworkDeferred = false;
  int get notificationGeneration => _generation;
  DateTime? _runDeadline;
  bool get backgroundRefreshSupported =>
      _backgroundScheduler != null ||
      _nativeScheduler?.available == true ||
      (AppPlatformDetector.current == AppPlatform.android &&
          !AppPlatformDetector.isFlutterTest);
  bool get _desktopBackgroundAllowed =>
      _platform.isDesktop &&
      enabled &&
      backgroundRefreshEnabled &&
      _nativeScheduler?.available == true;
  bool get _canRun =>
      _foreground ||
      _desktopBackgroundAllowed ||
      (_backgroundRunGeneration != null &&
          backgroundRefreshEnabled &&
          _backgroundRunGeneration == _generation);

  final int pageBudget, maxSources;
  final Duration requestTimeout;
  bool enabled = false, notificationsEnabled = false, refreshing = false;
  String? storageError;
  bool _loaded = false, _foreground = false, _disposed = false;
  int _epoch = 0;
  Future<void>? _loading, _refresh;
  int _refreshEpoch = -1;
  Set<String> _refreshSources = {};
  bool _refreshAgain = false, _refreshAgainManual = false;
  bool _refreshManual = false;
  Future<void>? _writes;
  Timer? _timer;
  Timer? _retentionTimer;
  DateTime? _scheduledRetentionAt, _retentionRetryAt;
  bool _retentionSweepRunning = false;
  Map<String, SubscriptionSource> _sources = {};
  Map<String, SourceCheckpoint> _checkpoints = {};
  Map<String, SubscriptionFeedItem> _feed = {};
  Set<String> _announced = {};
  Set<String> _notificationClaims = {};
  String? _snapshotText, _checkedRetentionSnapshot;
  bool _retentionSnapshotSafe = true;
  List<SubscriptionFeedItem>? _feedView;
  int _visibleUnread = 0;
  DateTime? _firstExpiry, _firstStoredExpiry;
  bool _firstStoredExpiryKnown = false;
  void _invalidateFeed() {
    _feedView = null;
    _firstExpiry = null;
    _firstStoredExpiryKnown = false;
  }

  // A known publication date determines content age even when an old video
  // has just been added to a collection. Unknown/future dates cannot extend
  // retention beyond the first time this device actually discovered it.
  DateTime _contentTime(SubscriptionFeedItem item) {
    final published = item.publishedAt;
    return published != null && published.isBefore(item.discoveredAt)
        ? published
        : item.discoveredAt;
  }

  bool _expired(SubscriptionFeedItem item, DateTime now) =>
      _contentTime(item).isBefore(now.subtract(feedRetention));

  DateTime? get _nextStoredExpiry {
    if (_firstStoredExpiryKnown) return _firstStoredExpiry;
    DateTime? earliest;
    for (final item in _feed.values) {
      final expiry = _contentTime(item).add(feedRetention);
      if (earliest == null || expiry.isBefore(earliest)) earliest = expiry;
    }
    _firstStoredExpiryKnown = true;
    return _firstStoredExpiry = earliest;
  }

  bool _hasExpiredFeed(DateTime now) {
    final expiry = _nextStoredExpiry;
    return expiry != null && now.isAfter(expiry);
  }

  List<SubscriptionSource> get sources => List.unmodifiable(_sources.values);
  List<SubscriptionFeedItem> get feed {
    final now = _clock();
    final cached = _feedView;
    if (cached != null &&
        (_firstExpiry == null || !now.isAfter(_firstExpiry!))) {
      return cached;
    }
    final entries = <SubscriptionFeedItem>[];
    DateTime? first;
    _visibleUnread = 0;
    for (final item in _feed.values) {
      final expiry = _contentTime(item).add(feedRetention);
      if (now.isAfter(expiry)) continue;
      entries.add(item);
      if (item.readAt == null) _visibleUnread++;
      if (first == null || expiry.isBefore(first)) first = expiry;
    }
    _firstExpiry = first;
    entries.sort((a, b) {
      if ((a.readAt == null) != (b.readAt == null)) {
        return a.readAt == null ? -1 : 1;
      }
      final date = b.discoveredAt.compareTo(a.discoveredAt);
      return date != 0 ? date : a.bvid.compareTo(b.bvid);
    });
    return _feedView = List.unmodifiable(entries);
  }

  /// Reads only persisted opt-in flags, without initialization or content access.
  /// Missing flags default to false; malformed stored flags are never normalized.
  Future<Map<String, bool>> exportPreferenceFlags() async {
    final document = await _readExportSnapshot();
    return Map<String, bool>.unmodifiable({
      'enabled': document['enabled'] ?? false,
      'notificationsEnabled': document['notificationsEnabled'] ?? false,
      'backgroundRefreshEnabled': document['backgroundRefreshEnabled'] ?? false,
      'wifiOnlyBackgroundRefresh':
          document['wifiOnlyBackgroundRefresh'] ?? false,
    });
  }

  /// Reads the authoritative raw document before browsing can normalize it.
  /// This path cannot initialize, migrate, recover, clean up or schedule work.
  Future<Map<String, dynamic>> _readExportSnapshot() async {
    await _writes;
    if (storageError != null) throw const SubscriptionStorageException();
    var raw = await _snapshotStore?.readForExport();
    if (raw == null) {
      final prefs = await _preferencesLoader();
      await prefs.reload();
      raw = prefs.getString(storageKey);
    }
    final decoded = raw == null
        ? <String, dynamic>{
            'version': 2,
            'sources': <Object?>[],
            'feed': <Object?>[],
            'checkpoints': <String, Object?>{},
            'historyJobs': <String, Object?>{},
          }
        : jsonDecode(raw);
    if (decoded is! Map || decoded.keys.any((key) => key is! String)) {
      throw const SubscriptionStorageException();
    }
    final document = Map<String, dynamic>.from(decoded);
    if (document['version'] is! int ||
        (document['version'] != 1 && document['version'] != 2)) {
      throw const SubscriptionStorageException();
    }
    _validateExportFlags(document);
    return document;
  }

  static void _validateExportFlags(Map<String, dynamic> document) {
    for (final key in [
      'enabled',
      'notificationsEnabled',
      'backgroundRefreshEnabled',
      'wifiOnlyBackgroundRefresh',
    ]) {
      if (document.containsKey(key) && document[key] is! bool) {
        throw const SubscriptionStorageException();
      }
    }
  }

  /// A portable local snapshot, without notification leases or runtime owners.
  /// Reads already-downloaded history only; never starts a network request.
  Future<Map<String, Object?>> exportLocalData() async {
    // Browsing maps dedupe rows; strict export must retain and validate raw rows.
    final document = await _readExportSnapshot();
    final sourceSnapshot = _parseExportSources(document['sources']);
    final feedSnapshot = _parseExportFeedRows(document['feed']);
    final checkpoints = Map<String, dynamic>.from(
      document['checkpoints'] as Map,
    );
    if (sourceSnapshot.any((source) => !checkpoints.containsKey(source.key))) {
      throw const SubscriptionStorageException();
    }
    final legacy = <String, List<SubscriptionFeedItem>>{
      for (final entry in checkpoints.entries)
        entry.key: _parseExportFeedRows((entry.value as Map)['pending']),
    };
    final jobs = _parseExportHistoryJobs(document['historyJobs']);
    final history = <String, Object?>{};
    for (final key in {
      ...sourceSnapshot.map((source) => source.key),
      ...legacy.keys,
      ...jobs.keys,
    }) {
      final job = jobs[key];
      final items = <String, SubscriptionFeedItem>{};
      if (job != null) {
        for (var index = 0; index < job.batches; index++) {
          final batch = await _readExportHistory(job.id, index);
          if (batch == null) throw const SubscriptionStorageException();
          for (final item in batch.items) {
            if (job.ids.contains(item.bvid)) {
              items.putIfAbsent(item.bvid, () => item);
            }
          }
        }
        // Extending a previously limited import rewinds its last batch while
        // retaining the committed ID set. Its immutable page may be reused
        // before the cursor is committed again; only expected IDs are eligible.
        if (!items.keys.toSet().containsAll(job.ids)) {
          final reused = await _readExportHistory(job.id, job.batches);
          for (final item in reused?.items ?? <SubscriptionFeedItem>[]) {
            if (job.ids.contains(item.bvid)) {
              items.putIfAbsent(item.bvid, () => item);
            }
          }
        }
        if (!items.keys.toSet().containsAll(job.ids)) {
          throw const SubscriptionStorageException();
        }
      }
      for (final item in legacy[key] ?? <SubscriptionFeedItem>[]) {
        items.putIfAbsent(item.bvid, () => item);
      }
      history[key] = items.values.map((item) => item.toJson()).toList();
    }
    return {
      'format': 'focubili.subscriptions',
      'version': 1,
      'enabled': document['enabled'] == true,
      'notificationsEnabled': document['notificationsEnabled'] == true,
      'backgroundRefreshEnabled': document['backgroundRefreshEnabled'] == true,
      'sources': [
        for (final source in sourceSnapshot)
          {
            'kind': source.kind.name,
            'mid': source.mid,
            'seasonId': source.seasonId,
            'name': source.name,
            'paused': source.paused,
            'imageUrl': source.imageUrl,
          },
      ],
      'feed': feedSnapshot.map((item) => item.toJson()).toList(),
      'history': history,
    };
  }

  /// Validates the portable v1 representation, which intentionally lacks
  /// local scheduler state, checkpoints, and the source's local identity token.
  static SubscriptionUnifiedRestoreData parseUnifiedRestore(
    Map<String, dynamic> document,
  ) {
    const flags = [
      'enabled',
      'notificationsEnabled',
      'backgroundRefreshEnabled',
    ];
    const keys = {'format', 'version', 'sources', 'feed', 'history', ...flags};
    if (document['format'] != 'focubili.subscriptions' ||
        document['version'] != 1 ||
        document.keys.any((key) => !keys.contains(key)) ||
        flags.any((key) => document[key] is! bool) ||
        document['sources'] is! List ||
        document['history'] is! Map) {
      throw const FormatException('焦点订阅备份格式无效');
    }
    final rawSources = document['sources'] as List;
    if (rawSources.length > 1000 ||
        rawSources.any((row) => row is! Map || row.containsKey('token'))) {
      throw const FormatException('焦点订阅来源无效');
    }
    final sources = _parseExportSources([
      for (final row in rawSources)
        {...Map<String, dynamic>.from(row as Map), 'token': ''},
    ]);
    for (final source in sources) {
      if (source.name.length > 1024 ||
          (source.kind == SubscriptionKind.creator &&
              source.seasonId != null)) {
        throw const FormatException('焦点订阅来源无效');
      }
    }
    final feed = _parseExportFeedRows(document['feed']);
    final id = RegExp(r'^BV[0-9A-Za-z]{10}$');
    final sourceKey = RegExp(
      r'^creator:[1-9][0-9]*$|^collection:[1-9][0-9]*:[1-9][0-9]*$',
    );
    if (feed.length > 10000 ||
        feed.any(
          (item) =>
              !id.hasMatch(item.bvid) ||
              item.title.length > 4096 ||
              item.sources.length > 1000 ||
              item.sources.entries.any(
                (entry) =>
                    !sourceKey.hasMatch(entry.key) || entry.value.length > 1024,
              ),
        )) {
      throw const FormatException('焦点订阅动态无效');
    }
    final history = document['history'] as Map;
    if (history.length > 1000 ||
        history.entries.any(
          (entry) =>
              entry.key is! String ||
              !sourceKey.hasMatch(entry.key as String) ||
              entry.value is! List,
        )) {
      throw const FormatException('焦点订阅历史无效');
    }
    return SubscriptionUnifiedRestoreData._(
      List.unmodifiable(sources),
      List.unmodifiable(feed),
      history.values.fold<int>(
        0,
        (count, rows) => count + (rows as List).length,
      ),
    );
  }

  static String _restoredImageUrl(String value) {
    if (value.length > 2048) return '';
    final uri = Uri.tryParse(value.startsWith('//') ? 'https:$value' : value);
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        (!uri.host.endsWith('.hdslb.com') &&
            !uri.host.endsWith('.biliimg.com'))) {
      return '';
    }
    return Uri(scheme: 'https', host: uri.host, path: uri.path).toString();
  }

  /// Adds portable sources and recent feed only. Local collisions win and
  /// restored rows never notify. Historical cursor state cannot be recreated.
  Future<SubscriptionUnifiedRestoreResult> restoreUnifiedData(
    SubscriptionUnifiedRestoreData data,
  ) {
    final tokenPrefix = '${_instanceId}_restore_${_unifiedRestoreSequence++}';
    return _mutate(
      () {
        var added = 0;
        var kept = data.historyCount;
        final now = _clock();
        for (final row in data.sources) {
          if (_sources.containsKey(row.key) || _sources.length >= maxSources) {
            kept++;
            continue;
          }
          _sources[row.key] = SubscriptionSource(
            kind: row.kind,
            mid: row.mid,
            seasonId: row.seasonId,
            name: row.name,
            token: '${tokenPrefix}_${row.key}',
            paused: row.paused,
            imageUrl: _restoredImageUrl(row.imageUrl),
          );
          _checkpoints[row.key] = SourceCheckpoint(baselineAt: now);
          added++;
        }
        final newestFirst = data.feed.toList()
          ..sort((a, b) => b.discoveredAt.compareTo(a.discoveredAt));
        for (final row in newestFirst) {
          final knownSources = {
            for (final key in row.sources.keys)
              if (_sources.containsKey(key)) key: _sources[key]!.name,
          };
          if (_feed.containsKey(row.bvid) ||
              _announced.contains(row.bvid) ||
              _feed.length >= displayLimit ||
              knownSources.isEmpty ||
              row.discoveredAt.isAfter(now) ||
              _expired(row, now)) {
            kept++;
            continue;
          }
          _feed[row.bvid] = SubscriptionFeedItem(
            bvid: row.bvid,
            title: row.title,
            coverUrl: _restoredImageUrl(row.coverUrl),
            sources: Map.unmodifiable(knownSources),
            discoveredAt: row.discoveredAt,
            publishedAt: row.publishedAt,
            readAt: row.readAt,
            collectionAdded: row.collectionAdded,
          );
          _announced.add(row.bvid);
          _notificationClaims.add(row.bvid);
          added++;
        }
        _invalidateFeed();
        return SubscriptionUnifiedRestoreResult(added: added, kept: kept);
      },
      validateBefore: (raw) {
        // Never replace local subscription data with a lossy browsing projection.
        _validateExportSnapshot(jsonDecode(raw) as Map<String, dynamic>);
      },
    );
  }

  Future<SubscriptionHistoryBatch?> _readExportHistory(String job, int batch) =>
      switch (historyStorage) {
        final FileSubscriptionHistoryStore store => store.readForExport(
          job,
          batch,
        ),
        _ => historyStorage.read(job, batch),
      };

  static List<SubscriptionSource> _parseExportSources(Object? rows) =>
      _exportRows(
        rows,
        SubscriptionSource.fromJson,
        (source) => source.key,
        booleanFields: const ['paused'],
        allowedFields: _exportSourceFields,
      );

  static List<SubscriptionFeedItem> _parseExportFeedRows(Object? rows) =>
      _exportRows(
        rows,
        SubscriptionFeedItem.fromJson,
        (item) => item.bvid,
        booleanFields: const ['collectionAdded'],
        allowedFields: _exportFeedFields,
      );

  static Map<String, SubscriptionHistoryJob> _parseExportHistoryJobs(
    Object? raw,
  ) {
    final jobs = <String, SubscriptionHistoryJob>{};
    for (final entry in (raw as Map? ?? {}).entries) {
      final values = Map<String, dynamic>.from(entry.value as Map);
      final rawIds = values['ids'] as List;
      final job = SubscriptionHistoryJob.fromJson(values);
      if (entry.key is! String ||
          job.sourceKey != entry.key ||
          job.batches < 0 ||
          rawIds.any((id) => id is! String || id.trim().isEmpty) ||
          rawIds.length != job.ids.length) {
        throw const SubscriptionStorageException();
      }
      jobs[entry.key as String] = job;
    }
    return jobs;
  }

  static List<T> _exportRows<T>(
    Object? raw,
    T Function(Map<String, dynamic>) parse,
    String Function(T) identity, {
    List<String> booleanFields = const [],
    Set<String> allowedFields = const {},
  }) {
    if (raw is! List) throw const SubscriptionStorageException();
    final result = <T>[];
    final identities = <String>{};
    for (final row in raw) {
      if (row is! Map) throw const SubscriptionStorageException();
      final values = Map<String, dynamic>.from(row);
      if (values.keys.any((key) => !allowedFields.contains(key)) ||
          booleanFields.any(
            (key) => values[key] != null && values[key] is! bool,
          )) {
        throw const SubscriptionStorageException();
      }
      final value = parse(values);
      final id = identity(value);
      if (id.trim().isEmpty || !identities.add(id)) {
        throw const SubscriptionStorageException();
      }
      result.add(value);
    }
    return result;
  }

  static const _exportSourceFields = {
    'kind',
    'mid',
    'seasonId',
    'name',
    'token',
    'paused',
    'imageUrl',
  };

  static const _exportFeedFields = {
    'bvid',
    'title',
    'coverUrl',
    'sources',
    'discoveredAt',
    'publishedAt',
    'readAt',
    'collectionAdded',
  };

  static void _validateExportSnapshot(Map<String, dynamic> document) {
    _validateExportFlags(document);
    _parseExportSources(document['sources']);
    _parseExportFeedRows(document['feed']);
    for (final checkpoint in (document['checkpoints'] as Map).values) {
      _parseExportFeedRows((checkpoint as Map)['pending']);
    }
    _parseExportHistoryJobs(document['historyJobs']);
  }

  // Browsing tolerates some malformed legacy metadata. Expiration is not
  // permission to serialize that projection over ambiguous authoritative
  // bytes. Only inspect changed snapshots once and only when expiry is due.
  bool get _canPruneSnapshot {
    final raw = _snapshotText;
    if (raw == null) return true;
    if (raw == _checkedRetentionSnapshot) return _retentionSnapshotSafe;
    _checkedRetentionSnapshot = raw;
    try {
      final document = jsonDecode(raw) as Map<String, dynamic>;
      _validateExportSnapshot(document);
      return _retentionSnapshotSafe = true;
    } catch (_) {
      return _retentionSnapshotSafe = false;
    }
  }

  int get unreadCount {
    feed; // Refresh the cached view if its earliest entry has just expired.
    return _visibleUnread;
  }

  SourceCheckpoint? checkpoint(String key) => _checkpoints[key];
  bool Function()? suppressNotifications;
  Future<bool> Function(int count)? notifySummary;
  Future<bool> Function(List<SubscriptionFeedItem> items)? notifyItems;

  Future<void> initialize() {
    if (_loaded) return Future.value();
    return _loading ??= _initialize().whenComplete(() => _loading = null);
  }

  Future<void> _initialize() async {
    try {
      final prefs = await _preferencesLoader();
      await prefs.reload();
      final databaseRaw = await _snapshotStore?.read();
      final raw = databaseRaw ?? prefs.getString(storageKey);
      if (raw != null) {
        Object? decoded;
        try {
          decoded = jsonDecode(raw);
        } catch (_) {
          /* backup recovery below */
        }
        if (decoded is Map &&
            decoded['version'] is int &&
            decoded['version'] != 1 &&
            decoded['version'] != 2) {
          throw const FormatException('Unsupported subscription version');
        }
        try {
          _restoreRaw(raw);
        } catch (_) {
          if (databaseRaw != null) {
            // Recover only the transactional SQLite backup, never stale legacy data.
            final recovered = await _snapshotStore!.recover((value) {
              try {
                _restoreRaw(value);
                return true;
              } catch (_) {
                return false;
              }
            });
            if (recovered == null) rethrow;
            _restoreRaw(recovered);
            storageError = '订阅数据损坏，已恢复上份有效快照。';
          } else {
            final backup = prefs.getString(backupKey);
            if (backup == null) rethrow;
            _restoreRaw(backup);
            // Keep corrupt bytes separately before future writes; never erase evidence.
            if (!await prefs.setString('${storageKey}_quarantine', raw)) {
              throw const SubscriptionStorageException();
            }
            storageError = '订阅数据损坏，已恢复上份有效快照。';
          }
        }
        // A backup write failure is a storage failure, not corruption. Never
        // restore an older snapshot over valid current data in that case.
        if (decoded is Map &&
            decoded['version'] == 1 &&
            prefs.getString('${storageKey}_pre_beta4') == null &&
            !await prefs.setString('${storageKey}_pre_beta4', raw)) {
          throw const SubscriptionStorageException();
        }
      }
      if (_snapshotStore != null && databaseRaw == null) {
        // One-time non-destructive migration. Keep the legacy snapshot/backup;
        // SQLite becomes authoritative, including on every future process start.
        await _snapshotStore.transact((current, save) {
          if (current != null) {
            _restoreRaw(current);
          } else {
            save(jsonEncode(_json()));
          }
        });
      }
      _loaded = true;
      await _nativeScheduler?.initialize(runBackgroundCheck);
      try {
        await _clearIfExpired();
      } on SubscriptionStorageException {
        // The valid snapshot is still usable; ageing-out rows stay hidden
        // even if cleanup could not yet be committed.
      }
      _scheduleFeedExpiry();
      _schedule();
      if (!_disposed) notifyListeners();
    } catch (_) {
      storageError = '无法读取订阅数据，原数据已保留；请重启后重试。';
      _loaded = false;
      if (!_disposed) notifyListeners();
    }
  }

  Map<String, Object?> _json() => {
    'version': 2,
    'leaseOwner': _leaseOwner,
    'leaseUntil': _leaseUntil?.toIso8601String(),
    'historyJobs': _historyJobs.map((k, v) => MapEntry(k, v.toJson())),
    'enabled': enabled,
    'notificationsEnabled': notificationsEnabled,
    'backgroundRefreshEnabled': backgroundRefreshEnabled,
    'wifiOnlyBackgroundRefresh': wifiOnlyBackgroundRefresh,
    'riskControlUntil': _riskControlUntil?.toIso8601String(),
    'generation': _generation,
    'backgroundCursor': _backgroundCursor,
    'lastBackgroundCheckAt': lastBackgroundCheckAt?.toIso8601String(),
    'backgroundStatus': backgroundStatus,
    'sources': _sources.values.map((e) => e.toJson()).toList(),
    'checkpoints': _checkpoints.map((k, v) => MapEntry(k, v.toJson())),
    'feed': _feed.values.map((e) => e.toJson()).toList(),
    'announced': _announced.toList(),
    'notificationClaims': _notificationClaims.toList(),
  };
  // Still read the store on every cross-engine boundary. Only decoding an
  // identical authoritative snapshot can be skipped; CAS always reads afresh.
  void _restoreRaw(String raw) {
    if (_snapshotText == raw) return;
    _snapshotText = null;
    _restore(jsonDecode(raw));
    _snapshotText = raw;
  }

  void _restore(Object? object) {
    final j = Map<String, dynamic>.from(object as Map);
    if (j['version'] != 1 && j['version'] != 2) {
      throw const FormatException('Unsupported subscription version');
    }
    final sources = <String, SubscriptionSource>{};
    for (final x in j['sources'] as List) {
      final source = SubscriptionSource.fromJson(
        Map<String, dynamic>.from(x as Map),
      );
      sources[source.key] = source;
    }
    final checkpoints = (j['checkpoints'] as Map).map(
      (k, v) => MapEntry(
        k as String,
        SourceCheckpoint.fromJson(Map<String, dynamic>.from(v as Map)),
      ),
    );
    if (sources.keys.any((key) => !checkpoints.containsKey(key))) {
      throw const FormatException('Missing source checkpoint');
    }
    final feed = <String, SubscriptionFeedItem>{};
    for (final x in j['feed'] as List) {
      final item = SubscriptionFeedItem.fromJson(
        Map<String, dynamic>.from(x as Map),
      );
      feed[item.bvid] = item;
    }
    final history = (j['historyJobs'] as Map? ?? {}).map(
      (k, v) => MapEntry(
        k as String,
        SubscriptionHistoryJob.fromJson(Map<String, dynamic>.from(v as Map)),
      ),
    );
    _leaseOwner = j['leaseOwner'] as String?;
    _leaseUntil = DateTime.tryParse(j['leaseUntil'] as String? ?? '');
    _historyJobs = history;
    _sources = sources;
    _checkpoints = checkpoints;
    _feed = feed;
    _invalidateFeed();
    _announced = Set<String>.from(j['announced'] as List);
    _notificationClaims = Set<String>.from(j['notificationClaims'] as List);
    enabled = j['enabled'] == true;
    notificationsEnabled = j['notificationsEnabled'] == true;
    backgroundRefreshEnabled = j['backgroundRefreshEnabled'] == true;
    _wifiOnlyBackgroundRefresh = j['wifiOnlyBackgroundRefresh'] == true;
    _riskControlUntil = DateTime.tryParse(
      j['riskControlUntil'] as String? ?? '',
    );
    _generation = j['generation'] as int? ?? 0;
    _backgroundCursor = j['backgroundCursor'] as int? ?? 0;
    lastBackgroundCheckAt = DateTime.tryParse(
      j['lastBackgroundCheckAt'] as String? ?? '',
    );
    backgroundStatus = j['backgroundStatus'] as String?;
  }

  Future<T> _mutate<T>(
    FutureOr<T> Function() action, {
    bool readOnly = false,
    bool retentionOnly = false,
    void Function(String previous)? validateBefore,
  }) async {
    await initialize();
    final prior = _writes ?? Future<void>.value();
    final next = prior.then((_) async {
      if (!_loaded || _disposed) throw const SubscriptionStorageException();
      final before = _snapshotText ?? jsonEncode(_json());
      final hadError = storageError != null;
      var previous = before;
      Object? actionFailure;
      var preserveRawSnapshot = false;
      Future<T> apply() async {
        try {
          validateBefore?.call(previous);
          final canPrune = _hasExpiredFeed(_clock()) && _canPruneSnapshot;
          preserveRawSnapshot = retentionOnly && !canPrune;
          if (preserveRawSnapshot) return await action();
          // An action may partially change memory before failing. Force rollback
          // and every CAS replay to restore a fresh authoritative snapshot.
          _snapshotText = null;
          if (canPrune) _pruneExpiredFeed();
          return await action();
        } catch (error) {
          actionFailure = error;
          rethrow;
        }
      }

      String encodeMutation() {
        if (!retentionOnly) return jsonEncode(_json());
        if (preserveRawSnapshot) return previous;
        // This sweep is not an edit to sources, history, flags or other
        // stored metadata. Keep the untouched fields and surviving rows raw.
        final document = jsonDecode(previous) as Map<String, dynamic>;
        document['feed'] = (document['feed'] as List)
            .where((row) => _feed.containsKey((row as Map)['bvid']))
            .toList();
        document['announced'] = _announced.toList();
        document['notificationClaims'] = _notificationClaims.toList();
        return jsonEncode(document);
      }

      try {
        late final T result;
        if (readOnly && _snapshotStore != null) {
          final current = await _snapshotStore.read();
          if (current != null) _restoreRaw(current);
          result = await action();
        } else if (_snapshotStore != null) {
          String? committed;
          result = await _snapshotStore.transact((current, save) async {
            if (current != null) _restoreRaw(current);
            previous = _snapshotText ?? jsonEncode(_json());
            final value = await apply();
            if (preserveRawSnapshot) {
              committed = current;
            } else {
              committed = encodeMutation();
              if (committed != current) save(committed!);
            }
            return value;
          });
          _snapshotText = committed;
        } else {
          result = await apply();
          final encoded = encodeMutation();
          if (encoded != previous) {
            final prefs = await _preferencesLoader();
            if (!await prefs.setString(backupKey, previous) ||
                !await prefs.setString(storageKey, encoded)) {
              throw const SubscriptionStorageException();
            }
            await prefs.reload();
            if (prefs.getString(storageKey) != encoded) {
              throw const SubscriptionStorageException();
            }
          }
          _snapshotText = encoded;
        }
        storageError = null;
        _retentionRetryAt = null;
        if (!_disposed && (before != _snapshotText || hadError)) {
          notifyListeners();
        }
        return result;
      } catch (_) {
        try {
          await (await _preferencesLoader()).reload();
        } catch (_) {
          /* retain last valid in-memory snapshot */
        }
        _restoreRaw(previous);
        if (actionFailure != null) rethrow;
        storageError = '订阅变更未保存，请检查设备存储后重试。';
        if (_hasExpiredFeed(_clock())) {
          _retentionRetryAt = _clock().add(const Duration(minutes: 5));
        }
        if (!_disposed) notifyListeners();
        throw const SubscriptionStorageException();
      } finally {
        _scheduleFeedExpiry();
      }
    });
    late final Future<void> barrier;
    barrier = next
        .then<void>((_) {}, onError: (Object _, StackTrace _) {})
        .whenComplete(() {
          if (identical(_writes, barrier)) _writes = null;
        });
    _writes = barrier;
    return next;
  }

  /// Saves subscription opt-in and invalidates outdated requests and schedules.
  Future<void> setEnabled(bool value) async {
    cancelScheduledBackground();
    // Invalidate pending responses immediately, before waiting on disk.
    _epoch++;
    _cancelRequests();
    _timer?.cancel();
    try {
      await _suspendNativeBackground();
      await _mutate(() {
        enabled = value;
        _generation++;
      });
    } finally {
      // Persistence rollback may restore enabled=true; restore its polling too.
      _schedule();
      await reconcileBackgroundSchedule();
      if (enabled && _foreground) unawaited(refresh());
    }
  }

  Future<void> setBackgroundRefreshEnabled(bool value) async {
    if (value && !backgroundRefreshSupported) {
      throw UnsupportedError('当前系统未提供可用的原生后台调度，前台检查仍可使用');
    }
    _epoch++;
    _cancelRequests();
    try {
      await _suspendNativeBackground();
      await _mutate(() {
        backgroundRefreshEnabled = value;
        _generation++;
        backgroundStatus = value ? '等待系统安排检查' : '后台检查已关闭';
      });
    } finally {
      await reconcileBackgroundSchedule();
    }
  }

  /// Saves the worker network policy and invalidates the previous generation.
  Future<void> setWifiOnlyBackgroundRefresh(bool value) async {
    await initialize();
    if (wifiOnlyBackgroundRefresh == value) return;
    _epoch++;
    _cancelRequests();
    try {
      await _suspendNativeBackground();
      await _mutate(() {
        _wifiOnlyBackgroundRefresh = value;
        _generation++;
      });
    } finally {
      await reconcileBackgroundSchedule();
      if (enabled && _foreground) unawaited(refresh());
    }
  }

  Future<void> _suspendNativeBackground() async {
    try {
      // Invalidate the native iOS run before committing a changed policy. All
      // native delivery checks run on its same main queue. A crash in between
      // leaves stored opt-in intact; next launch reconciles the schedule.
      await _nativeScheduler?.configure(false, _generation);
    } catch (_) {
      // A missing native bridge cannot prevent local/foreground settings.
    }
  }

  /// Reconciles native work with the persisted generation and network policy.
  Future<void> reconcileBackgroundSchedule() async {
    await _nativeScheduler?.refreshStatus();
    if (!backgroundRefreshSupported) {
      // Cancel stale native requests without discarding the user's opt-in.
      await _nativeScheduler?.configure(false, _generation);
      return;
    }
    final generation = _generation;
    final requested = enabled && backgroundRefreshEnabled;
    try {
      final schedule = _backgroundScheduler ?? _nativeScheduler?.configure;
      if (schedule != null) {
        await schedule(requested, generation);
      } else {
        await SubscriptionBackgroundScheduler.configure(
          requested,
          generation,
          wifiOnlyBackgroundRefresh: wifiOnlyBackgroundRefresh,
        );
      }
      if (backgroundStatus == '后台任务安排失败，请重新开关后重试' ||
          backgroundStatus == '等待系统安排检查') {
        await _mutate(() {
          if (_generation == generation) {
            backgroundStatus = requested
                ? (_platform == AppPlatform.ios
                      ? '等待 iOS 机会式刷新；不保证每小时执行'
                      : _platform.isDesktop
                      ? '应用运行时后台检查已安排；退出后停止'
                      : '等待系统安排检查')
                : '后台检查已关闭';
          }
        });
      }
    } catch (_) {
      // Stored opt-in remains truthful; startup/toggle retries reconciliation.
      await _mutate(() {
        if (_generation == generation) {
          backgroundStatus = '后台任务安排失败，请重新开关后重试';
        }
      });
    }
  }

  /// Reload after headless work. No stale whole-snapshot writes on foreground resume.
  Future<void> reload() async {
    await initialize();
    if (!_loaded) return;
    if (_snapshotStore != null) await _mutate(() {}, readOnly: true);
    await _clearIfExpired();
  }

  /// Runs an eligible worker and reports when a network change defers pages.
  Future<void> runBackgroundCheck(
    int generation, {
    Duration budget = const Duration(minutes: 8),
  }) async {
    final epoch = _epoch;
    await reload();
    if (!_loaded ||
        !enabled ||
        !backgroundRefreshEnabled ||
        generation != _generation ||
        epoch != _epoch ||
        _disposed ||
        _backgroundRunGeneration != null) {
      return;
    }
    _backgroundRunGeneration = generation;
    _backgroundNetworkDeferred = false;
    _runDeadline = _clock().add(budget);
    try {
      if (!await _allowsBackgroundNetwork() || epoch != _epoch || _disposed) {
        return;
      }
      await refresh();
      await _mutate(() {
        if (generation != _generation ||
            !backgroundRefreshEnabled ||
            !enabled) {
          return;
        }
        lastBackgroundCheckAt = _clock();
        backgroundStatus = storageError != null
            ? '检查未保存，请检查设备存储'
            : (_runDeadline != null && !_clock().isBefore(_runDeadline!))
            ? '本轮检查已到时限，剩余订阅下次继续'
            : _backgroundNetworkDeferred
            ? '已暂停后台检查，剩余订阅将在未计量网络下继续'
            : _checkpoints.values.any((e) => e.error != null)
            ? '检查结束，部分订阅未完成；保留缓存并稍后重试'
            : '后台检查完成';
      });
    } finally {
      _backgroundRunGeneration = null;
      _runDeadline = null;
    }
  }

  /// Fails closed when the platform cannot confirm an unmetered connection.
  Future<bool> _allowsBackgroundNetwork() async {
    if (!wifiOnlyBackgroundRefresh) return true;
    try {
      return (await _deviceStatusService.loadNetworkStatus())
          .allowsUnmeteredOnlyAction;
    } catch (_) {
      return false;
    }
  }

  /// Recognizes transport errors, including the public content client's wrappers.
  bool _isTransportFailure(Object error) => switch (error) {
    SocketException() ||
    TimeoutException() ||
    HttpException() ||
    TlsException() ||
    ClientException() ||
    BilibiliLookupException(isTransportFailure: true) => true,
    BilibiliLookupException(
      httpStatus: null,
      apiCode: null,
      message: '无法连接到公开内容接口，请检查网络后重试。' ||
          '公开内容接口响应异常，请稍后重试。' ||
          '公开内容请求超时，请稍后重试。',
    ) =>
      true,
    _ => false,
  };

  Future<void> setNotificationsEnabled(bool value) async {
    _epoch++;
    _cancelRequests();
    try {
      await _suspendNativeBackground();
      await _mutate(() {
        notificationsEnabled = value;
        _generation++;
      });
    } finally {
      await reconcileBackgroundSchedule();
    }
  }

  void cancelBackgroundCheck() {
    _epoch++;
    _cancelRequests();
    _runDeadline = _clock();
  }

  Future<void> recordBackgroundInterruption(String status) => _mutate(() {
    backgroundStatus = status;
  });

  bool get showAndroidBatteryGuidance => _platform == AppPlatform.android;
  String? get backgroundStatusText {
    if (!backgroundRefreshEnabled || _nativeScheduler == null) {
      return backgroundStatus;
    }
    if (!_nativeScheduler.available) return '系统暂未允许后台检查，前台检查仍可使用';
    if (_nativeScheduler.status == 'running') return 'iOS 正在进行本轮后台检查';
    if (_nativeScheduler.status == 'schedule_failed') {
      return '后台任务安排失败，前台检查仍可使用';
    }
    return switch (_nativeScheduler.lastRunStatus ?? _nativeScheduler.status) {
      'expired' => 'iOS 上次后台时间已到，剩余内容前台或下次继续',
      'failed' || 'engine_failed' => 'iOS 上次后台检查未完成，前台或下次继续',
      'schedule_failed' => '后台任务安排失败，前台检查仍可使用',
      'running' => 'iOS 正在进行本轮后台检查',
      _ => backgroundStatus,
    };
  }

  String get backgroundCheckLabel => _platform == AppPlatform.ios
      ? 'iOS 后台自动检查（系统安排）'
      : _platform.isDesktop
      ? '应用运行时每小时检查（默认关闭）'
      : _platform == AppPlatform.android
      ? '后台每小时检查（默认关闭）'
      : '原生后台检查（当前不可用）';
  String get backgroundCheckDescription => _platform == AppPlatform.ios
      ? 'iOS 决定刷新时机，不保证每小时；系统禁止或未调度时仍在前台检查。强行退出后需重新打开。'
      : _platform.isDesktop
      ? '失焦、最小化后仍可检查；仅在应用进程运行时有效，退出、休眠或系统挂起后不保证检查。不添加开机启动。'
      : _platform == AppPlatform.android
      ? '使用 Android 系统任务。建议省电设为无限制、多任务加锁并开启自启动。系统可能延后执行。'
      : '当前平台仅在启动、回到前台及前台运行时检查。';

  /// Optionally enable focus in the same transaction that saves the source.
  /// System notification settings are not changed.
  Future<void> addSource(
    SubscriptionSource source, {
    bool enableFocus = false,
  }) async {
    try {
      await _suspendNativeBackground();
      await _mutate(() {
        final isNew = !_sources.containsKey(source.key);
        if (isNew && _sources.length >= maxSources) {
          throw StateError('最多 $maxSources 个订阅源，这是本测试版的请求保护值。');
        }
        if (isNew) {
          _sources[source.key] = source;
          _checkpoints[source.key] = SourceCheckpoint(baselineAt: _clock());
        }
        final enabling = enableFocus && !enabled;
        if (enabling) enabled = true;
        if (isNew || enabling) _generation++;
      });
    } finally {
      if (enableFocus) _schedule();
      await reconcileBackgroundSchedule();
      if (enabled && _foreground) unawaited(refresh());
    }
  }

  Future<void> pauseSource(String key, bool value) =>
      pauseSources({key}, value);

  Future<void> pauseSources(Set<String> keys, bool value) async {
    _epoch++;
    _cancelRequests();
    try {
      await _suspendNativeBackground();
      await _mutate(() {
        _generation++;
        for (final key in keys) {
          final source = _sources[key];
          if (source != null) _sources[key] = source.withPaused(value);
        }
      });
    } finally {
      await reconcileBackgroundSchedule();
      // The epoch also cancels an in-flight scan when persistence rolls back.
      if (enabled && _foreground) unawaited(refresh());
    }
  }

  Future<void> deleteSource(String key) => deleteSources({key});

  /// Removes source references first, then reclaims unreferenced history pages.
  Future<void> deleteSources(Set<String> keys) async {
    _epoch++;
    _cancelRequests();
    try {
      await _suspendNativeBackground();
      final removedJobs = await _mutate(() {
        _generation++;
        final jobs = <String>{};
        for (final key in keys) {
          _sources.remove(key);
          _checkpoints.remove(key);
          final job = _historyJobs.remove(key);
          if (job != null) jobs.add(job.id);
        }
        return jobs;
      });
      await _reclaimHistoryJobs(removedJobs);
    } finally {
      await reconcileBackgroundSchedule();
      if (enabled && _foreground) unawaited(refresh());
    }
  }

  /// Uses authoritative references and ignores directory cleanup failures.
  Future<void> _reclaimHistoryJobs(Set<String> jobs) async {
    final reclaimer = historyStorage;
    if (jobs.isEmpty || reclaimer is! SubscriptionHistoryReclaimer) return;
    try {
      await _mutate(() async {
        final referenced = _historyJobs.values.map((job) => job.id).toSet();
        for (final job in jobs.difference(referenced)) {
          try {
            await (reclaimer as SubscriptionHistoryReclaimer).deleteJob(job);
          } catch (_) {
            // Other orphan directories can still be removed.
          }
        }
      }, readOnly: true);
    } catch (_) {
      // The deletion remains committed if the reference check fails.
    }
  }

  Future<void> markRead(String bvid) => markReadBatch({bvid});
  Future<void> markReadBatch(Set<String> bvids) =>
      _mutate(() => _applyRead(bvids));
  Future<void> markAllRead() => _mutate(() => _applyRead(_feed.keys));

  void _applyRead(Iterable<String> bvids) {
    final now = _clock();
    var changed = false;
    for (final bvid in bvids) {
      final item = _feed[bvid];
      if (item != null && item.readAt == null) {
        // A later page can evict this read card before the check claims its
        // notification batch. Keep the intentional suppression durably.
        _notificationClaims.add(bvid);
        _feed[bvid] = item.copyWith(readAt: now);
        changed = true;
      }
    }
    if (changed) _invalidateFeed();
  }

  Future<void> clearDisplayCache() => _mutate(() {
    _feed.clear();
    _invalidateFeed();
  });

  void _pruneExpiredFeed() {
    final now = _clock();
    if (!_hasExpiredFeed(now)) return;
    final expired = _feed.values
        .where((item) => _expired(item, now))
        .map((item) => item.bvid)
        .toList();
    if (expired.isEmpty) return;
    // Some legacy/imported snapshots have feed rows without dedupe IDs.
    // Keep only the identifier, not the expired payload or source metadata.
    _announced.addAll(expired);
    // An in-flight notification might still hold an earlier copy of this row.
    _notificationClaims.addAll(expired);
    for (final bvid in expired) {
      _feed.remove(bvid);
    }
    _invalidateFeed();
  }

  Future<void> _clearIfExpired() async {
    if (_hasExpiredFeed(_clock()) && _canPruneSnapshot) {
      await clearExpiredFeed();
    }
  }

  Future<void> clearExpiredFeed() => _mutate(() {}, retentionOnly: true);

  void _scheduleFeedExpiry() {
    final schedule = _retentionTimerFactory;
    DateTime? at;
    if (_foreground && _loaded && !_disposed && schedule != null) {
      final now = _clock();
      final storedExpiry = _nextStoredExpiry;
      if (storedExpiry != null) {
        const timerGranularity = Duration(milliseconds: 1);
        if (now.isAfter(storedExpiry)) {
          // Even if a previous cleanup is waiting on disk, newly expired rows
          // must leave the display at their own deadlines.
          feed;
          at = _firstExpiry?.add(timerGranularity);
        } else {
          at = storedExpiry.add(timerGranularity);
        }
        if (!_retentionSweepRunning &&
            (!now.isAfter(storedExpiry) || _canPruneSnapshot)) {
          // Exactly fourteen days still counts. A millisecond beyond the
          // cutoff also avoids zero-delay loops from Timer rounding.
          var cleanup = storedExpiry.add(timerGranularity);
          final retryAt = _retentionRetryAt;
          if (retryAt != null && cleanup.isBefore(retryAt)) cleanup = retryAt;
          if (at == null || cleanup.isBefore(at)) at = cleanup;
        }
      }
    }
    if (at == null || schedule == null) {
      _retentionTimer?.cancel();
      _retentionTimer = null;
      _scheduledRetentionAt = null;
      return;
    }
    if (_scheduledRetentionAt == at && _retentionTimer?.isActive == true) {
      return;
    }
    _retentionTimer?.cancel();
    _scheduledRetentionAt = at;
    final delay = at.difference(_clock());
    _retentionTimer = schedule(delay.isNegative ? Duration.zero : delay, () {
      _retentionTimer = null;
      _scheduledRetentionAt = null;
      unawaited(_expireVisibleFeed());
    });
  }

  Future<void> _expireVisibleFeed() async {
    if (!_foreground || !_loaded || _disposed) return;
    final now = _clock();
    final hasExpired = _hasExpiredFeed(now);
    final retryAt = _retentionRetryAt;
    final sweep =
        hasExpired &&
        !_retentionSweepRunning &&
        (retryAt == null || !now.isBefore(retryAt)) &&
        _canPruneSnapshot;
    if (sweep) _retentionSweepRunning = true;
    // Readers derive content age immediately, independently of the write.
    if (hasExpired) notifyListeners();
    _scheduleFeedExpiry();
    if (!sweep) return;
    try {
      await clearExpiredFeed();
    } on SubscriptionStorageException {
      // Keep browsing non-expired rows; _mutate records a bounded retry delay.
    } finally {
      _retentionSweepRunning = false;
      _scheduleFeedExpiry();
    }
  }

  /// Updates foreground state immediately and supersedes any delayed transition.
  void setForeground(bool value) {
    cancelScheduledBackground();
    _foreground = value;
    _scheduleFeedExpiry();
    if (!value && !_desktopBackgroundAllowed) {
      _epoch++;
      _cancelRequests();
    }
    _schedule();
    if (value) {
      unawaited(() async {
        try {
          final wasAvailable = _nativeScheduler?.available;
          await _nativeScheduler?.refreshStatus();
          if (wasAvailable != _nativeScheduler?.available) {
            await reconcileBackgroundSchedule();
          }
          if (!_disposed) notifyListeners();
          await refresh();
        } catch (_) {
          /* Storage error is displayed; lifecycle must not crash. */
        }
      }());
    }
  }

  /// Defers an inactive transition while a temporary system overlay is visible.
  void scheduleBackground({Duration delay = const Duration(seconds: 3)}) {
    cancelScheduledBackground();
    if (!_disposed && _foreground) {
      _scheduledBackground = Timer(delay, () => setForeground(false));
    }
  }

  /// Cancels a queued inactive transition, including when the user signs out.
  void cancelScheduledBackground() {
    _scheduledBackground?.cancel();
    _scheduledBackground = null;
  }

  /// Keeps the hourly cadence while reducing checks for repeatedly idle sources.
  static Duration _defaultIdleRefreshInterval(int idleScans) => Duration(
    hours: idleScans >= 4
        ? 4
        : idleScans >= 2
        ? 2
        : 1,
  );

  /// Checks freshness independently of the source's failure backoff.
  bool _isDue(SourceCheckpoint cp, DateTime now, bool manual) =>
      manual ||
      cp.partial ||
      cp.lastSuccess == null ||
      now.difference(cp.lastSuccess!) >=
          _idleRefreshInterval(cp.consecutiveIdleScans);

  void _schedule() {
    _timer?.cancel();
    if (enabled && _foreground) {
      _timer = Timer.periodic(
        const Duration(hours: 1),
        (_) => unawaited(refresh()),
      );
    }
  }

  bool _active(SubscriptionSource source, int epoch) =>
      enabled &&
      _canRun &&
      epoch == _epoch &&
      _generation == _refreshGeneration &&
      (_runDeadline == null || _clock().isBefore(_runDeadline!)) &&
      _sources[source.key]?.token == source.token &&
      _sources[source.key]?.paused == false;

  Future<void> refresh({bool manual = false}) {
    if (_disposed) return Future.value();
    final activeSources = {
      for (final source in sources.where((e) => !e.paused))
        '${source.key}:${source.token}',
    };
    if (_refresh != null) {
      // Ordinary repeated refreshes share a round. A resumed epoch or newly
      // added source needs one follow-up after the stale request releases.
      if ((manual && !_refreshManual) ||
          _refreshEpoch != _epoch ||
          !setEquals(_refreshSources, activeSources)) {
        _refreshAgain = true;
        _refreshAgainManual =
            _refreshAgainManual ||
            manual ||
            (_refreshEpoch != _epoch && _refreshManual);
      }
      return _refresh!;
    }
    _refreshEpoch = _epoch;
    _refreshManual = manual;
    _refreshSources = activeSources;
    late final Future<void> completed;
    completed = _refreshRound(manual).whenComplete(() async {
      if (identical(_refresh, completed)) _refresh = null;
      final again = _refreshAgain, againManual = _refreshAgainManual;
      _refreshAgain = false;
      _refreshAgainManual = false;
      if (again && enabled && _foreground) {
        await refresh(manual: againManual);
      }
    });
    _refresh = completed;
    return completed;
  }

  /// Runs a bounded live refresh for sources eligible under the current policy.
  Future<void> _refreshRound(bool manual) async {
    await initialize();
    try {
      await reload();
    } catch (_) {
      return;
    }
    if (!enabled || !_canRun || !_loaded || _disposed) return;
    if (!_foreground &&
        _backgroundRunGeneration == null &&
        !await _allowsBackgroundNetwork()) {
      return;
    }
    _refreshGeneration = _generation;
    final epoch = _epoch;
    final allSources = sources;
    final offset = allSources.isEmpty
        ? 0
        : _backgroundCursor % allSources.length;
    final ordered = _backgroundRunGeneration == null
        ? allSources
        : [...allSources.skip(offset), ...allSources.take(offset)];
    final now = _clock();
    final pending = ordered.where((source) {
      final cp = _checkpoints[source.key];
      return !source.paused &&
          cp != null &&
          !cp.blocked &&
          (cp.retryAt == null || !now.isBefore(cp.retryAt!)) &&
          _isDue(cp, now, manual);
    }).toList();
    if (pending.isEmpty) return;
    if (_localLeaseDone != null) await _localLeaseDone!.future;
    final lease = await _acquireLease();
    if (lease == null) return;
    _roundLease = lease;
    refreshing = true;
    if (!_disposed) notifyListeners();
    var index = 0;
    var networkDeferred = false;
    final candidates = <String, SubscriptionFeedItem>{};
    final publicationDates = <String, DateTime>{};
    bool retainCandidate(SubscriptionFeedItem item, DateTime now) {
      final observed = publicationDates[item.bvid];
      return !_expired(item, now) &&
          (observed == null || !observed.isBefore(now.subtract(feedRetention)));
    }

    /// Rechecks background policy before each page and stops both scan workers on denial.
    Future<bool> canRequestPage() async {
      if (networkDeferred) return false;
      if ((_foreground && (manual || _backgroundRunGeneration == null)) ||
          !wifiOnlyBackgroundRefresh) {
        return true;
      }
      if (!await _allowsBackgroundNetwork()) {
        networkDeferred = true;
        if (_backgroundRunGeneration != null) _backgroundNetworkDeferred = true;
      }
      return !networkDeferred;
    }

    /// Shares the page gate when a request fails in flight during a network change.
    Future<bool> deferAfterTransportFailure(Object error) async =>
        _isTransportFailure(error) && !await canRequestPage();

    /// Scans one source at a time, with at most two workers per round.
    Future<void> worker() async {
      while (index < pending.length &&
          !networkDeferred &&
          enabled &&
          _canRun &&
          epoch == _epoch) {
        final source = pending[index++];
        final cp = _checkpoints[source.key];
        if (cp == null || !_active(source, epoch)) continue;
        final now = _clock();
        if (cp.retryAt != null && now.isBefore(cp.retryAt!)) continue;
        if (!_isDue(cp, now, manual)) continue;
        try {
          if (_backgroundRunGeneration != null) {
            await _mutate(() {
              if (!_active(source, epoch)) return;
              final keys = _sources.keys.toList();
              _backgroundCursor = (keys.indexOf(source.key) + 1) % keys.length;
            });
          }
          if (!_active(source, epoch)) continue;
          candidates.addAll(
            await _scan(
              source,
              epoch,
              publicationDates,
              canRequestPage,
              deferAfterTransportFailure,
            ),
          );
        } catch (error) {
          if (await deferAfterTransportFailure(error)) break;
          // Storage failure is visible; independent sources may still be read.
        }
      }
    }

    try {
      await Future.wait([worker(), worker()]);
      if (candidates.isNotEmpty &&
          enabled &&
          _canRun &&
          epoch == _epoch &&
          notificationsEnabled &&
          suppressNotifications?.call() != true) {
        // Claim durably before sending. A crash may miss a system hint, never lose unread.
        final claimed = await _mutate(() {
          if (!enabled ||
              !_canRun ||
              epoch != _epoch ||
              _generation != _refreshGeneration ||
              !notificationsEnabled) {
            return <String>{};
          }
          final now = _clock();
          final ids = candidates.keys
              .toSet()
              .difference(_notificationClaims)
              // A large burst can evict newly found unread cards at the display
              // cap. Still claim/count those events; never renotify the burst.
              .where(
                (id) =>
                    _feed[id]?.readAt == null &&
                    retainCandidate(_feed[id] ?? candidates[id]!, now),
              )
              .toSet();
          _notificationClaims.addAll(ids);
          return ids;
        });
        if (claimed.isNotEmpty &&
            enabled &&
            _canRun &&
            epoch == _epoch &&
            notificationsEnabled &&
            suppressNotifications?.call() != true) {
          try {
            // Recheck persisted state. Android validates SQLite generation;
            // iOS validates generation plus native run identity on its main queue.
            await reload();
            if (enabled &&
                _canRun &&
                epoch == _epoch &&
                _generation == _refreshGeneration &&
                notificationsEnabled &&
                suppressNotifications?.call() != true) {
              // Metadata lives for this committed check, independently of the
              // 500-card display cache. Refresh read/source state when retained.
              final now = _clock();
              final items =
                  [
                    for (final id in claimed)
                      if (_feed[id]?.readAt == null &&
                          retainCandidate(_feed[id] ?? candidates[id]!, now))
                        _feed[id] ?? candidates[id]!,
                  ]..sort((a, b) {
                    final date = b.discoveredAt.compareTo(a.discoveredAt);
                    return date != 0 ? date : a.bvid.compareTo(b.bvid);
                  });
              if (items.isEmpty) {
                return;
              } else {
                final generation = _generation;
                final deliveryEpoch = epoch;
                await SubscriptionNotificationDelivery.run(
                  () =>
                      !_disposed &&
                      storageError == null &&
                      enabled &&
                      notificationsEnabled &&
                      _canRun &&
                      _epoch == deliveryEpoch &&
                      _generation == generation &&
                      suppressNotifications?.call() != true &&
                      items.every(
                        (item) =>
                            retainCandidate(_feed[item.bvid] ?? item, _clock()),
                      ),
                  () async {
                    if (notifyItems != null) {
                      await notifyItems!(items);
                    } else {
                      await notifySummary?.call(items.length);
                    }
                  },
                );
              }
            }
          } catch (_) {
            /* unread remains */
          }
        }
      }
    } catch (_) {
      // Durable save failure is already exposed via storageError; never crash automatic polling.
    } finally {
      await _releaseLease(lease);
      _roundLease = null;
      refreshing = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<String?> _acquireLease() async {
    final owner = '${_instanceId}_${++_leaseSequence}';
    final acquired = await _mutate(() {
      final now = _clock();
      if (_leaseOwner != null &&
          _leaseUntil != null &&
          now.isBefore(_leaseUntil!)) {
        return false;
      }
      _leaseOwner = owner;
      _leaseUntil = now.add(requestTimeout * 3);
      return true;
    });
    if (!acquired) return null;
    _localLeaseDone = Completer<void>();
    return owner;
  }

  bool _ownsLease(String? owner) =>
      owner != null &&
      _leaseOwner == owner &&
      _leaseUntil != null &&
      _clock().isBefore(_leaseUntil!);

  Future<void> _releaseLease(String owner) async {
    try {
      await _mutate(() {
        if (_leaseOwner == owner) {
          _leaseOwner = null;
          _leaseUntil = null;
        }
      });
    } catch (_) {
      /* expiry allows recovery after an interrupted release */
    } finally {
      _localLeaseDone?.complete();
      _localLeaseDone = null;
    }
  }

  /// Requests one page, sharing the Bilibili circuit across live and history scans.
  Future<CreatorContentPage<CreatorVideo>> _requestPage(
    SubscriptionSource source,
    int page,
    String task,
  ) async {
    final pausedUntil = _riskControlUntil;
    if (pausedUntil != null &&
        (_clock().isBefore(pausedUntil) || _riskControlProbe)) {
      throw const _SubscriptionSitePaused();
    }
    final probing = pausedUntil != null;
    if (probing) _riskControlProbe = true;
    final scope = SubscriptionRequestScope();
    _requests[task] = scope;
    try {
      final result = await scope
          .run(
            () => source.kind == SubscriptionKind.creator
                ? content.loadVideos(
                    source.mid,
                    page: page,
                    order: CreatorVideoOrder.latest,
                  )
                : task.startsWith('live:') &&
                      content is RecentCollectionContentService
                ? (content as RecentCollectionContentService)
                      .loadRecentCollectionVideos(
                        source.mid,
                        source.seasonId!,
                        page: page,
                      )
                : content.loadCollectionVideos(
                    source.mid,
                    source.seasonId!,
                    page: page,
                  ),
          )
          .timeout(
            requestTimeout,
            onTimeout: () {
              scope.cancel();
              throw TimeoutException('Subscription request timed out');
            },
          );
      if (scope.cancelled) throw StateError('Request cancelled');
      if (result.page != page) {
        throw const SubscriptionPaginationException('接口返回了不同页码');
      }
      if (result.items.isEmpty && result.hasMore) {
        throw const SubscriptionPaginationException('接口没有继续返回内容');
      }
      if (probing && _riskControlUntil == pausedUntil) {
        await _mutate(() {
          if (_riskControlUntil == pausedUntil) _riskControlUntil = null;
        });
      }
      return result;
    } catch (error) {
      if (!scope.cancelled &&
          error is BilibiliLookupException &&
          error.isRiskControl) {
        final until = _clock().add(const Duration(minutes: 5));
        _riskControlUntil = until;
        await _mutate(() {
          final previous = _riskControlUntil;
          if (previous == null || previous.isBefore(until)) {
            _riskControlUntil = until;
          }
        });
      }
      rethrow;
    } finally {
      if (probing) _riskControlProbe = false;
      if (identical(_requests[task], scope)) _requests.remove(task);
    }
  }

  String _pageSignature(Iterable<String> ids) =>
      sha256.convert(utf8.encode((ids.toList()..sort()).join('|'))).toString();

  void _checkProgress(
    Map<String, int> signatures,
    String signature,
    int page,
    bool empty,
  ) {
    final previous = signatures[signature];
    if (!empty && previous != null && previous != page) {
      throw const SubscriptionPaginationException('接口重复返回同一页，已停止获取');
    }
    signatures[signature] = page;
  }

  SubscriptionFeedItem _feedItem(
    SubscriptionSource source,
    CreatorVideo video,
  ) => SubscriptionFeedItem(
    bvid: video.bvid,
    title: video.title,
    coverUrl: video.coverUrl,
    sources: {source.key: source.name},
    discoveredAt: _clock(),
    publishedAt: video.publishedAt,
    collectionAdded: source.kind == SubscriptionKind.collection,
  );

  // Live event dedupe never consults historical import IDs.
  bool _mergeLive(SubscriptionFeedItem item, {required bool newEvent}) {
    final previous = _feed[item.bvid];
    final published = item.publishedAt;
    final firstDiscovery = previous?.discoveredAt ?? item.discoveredAt;
    final previousPublication = previous?.publishedAt;
    final correctedPublication =
        published != null &&
            !published.isAfter(firstDiscovery) &&
            (previousPublication == null ||
                published.isBefore(previousPublication))
        ? published
        : null;
    final age = correctedPublication ?? _contentTime(previous ?? item);
    if (age.isBefore(_clock().subtract(feedRetention))) {
      // Scan later items even if the upstream page is not chronologically
      // sorted. An undated repeat must not bring this old video back.
      _announced.add(item.bvid);
      if (_feed.remove(item.bvid) != null) {
        _notificationClaims.add(item.bvid);
        _invalidateFeed();
      }
      return false;
    }
    if (previous != null) {
      final merged = {...previous.sources, ...item.sources};
      if (!mapEquals(merged, previous.sources) ||
          (!previous.collectionAdded && item.collectionAdded) ||
          correctedPublication != null) {
        _feed[item.bvid] = previous.copyWith(
          sources: merged,
          publishedAt: correctedPublication,
          collectionAdded: previous.collectionAdded || item.collectionAdded,
        );
        _invalidateFeed();
      }
      return false;
    }
    if (!newEvent || _announced.contains(item.bvid)) return false;
    _announced.add(item.bvid);
    _feed[item.bvid] = item;
    _invalidateFeed();
    return true;
  }

  void _trimFeed() {
    if (_feed.length > displayLimit) _pruneExpiredFeed();
    if (_feed.length > displayLimit) {
      _feed = {for (final item in feed.take(displayLimit)) item.bvid: item};
      _invalidateFeed();
    }
  }

  /// Clears one source's backoff while respecting the site circuit.
  Future<void> retrySource(String key) async {
    final retry = await _mutate(() {
      final cp = _checkpoints[key];
      if (!enabled ||
          _sources[key]?.paused != false ||
          cp == null ||
          cp.error == null) {
        return false;
      }
      // Only explicit source retry bypasses backoff. Keep the cursor after
      // transient errors; restart coverage only for an invalid page sequence.
      cp.retryAt = null;
      if (cp.blocked) {
        cp.blocked = false;
        cp.signatures.clear();
        cp.nextPage = 1;
        cp.knownPages = 0;
        cp.needsHeadRecheck = false;
        cp.scanCoveredIds.clear();
      }
      // Make this incomplete source eligible without forcing all other recent
      // sources past the normal one-hour freshness window.
      cp.catchingUp = true;
      cp.error = null;
      return true;
    });
    if (!retry) return;
    if (_refresh != null) {
      // An in-flight check might already have skipped this backed-off source.
      _refreshAgain = true;
    }
    await refresh();
  }

  /// Persists live coverage page by page and yields when network policy defers a request.
  Future<Map<String, SubscriptionFeedItem>> _scan(
    SubscriptionSource source,
    int epoch,
    Map<String, DateTime> publicationDates,
    Future<bool> Function() canRequestPage,
    Future<bool> Function(Object) deferAfterTransportFailure,
  ) async {
    final lease = _roundLease;
    final discovered = <String, SubscriptionFeedItem>{};
    bool active() => _active(source, epoch) && _ownsLease(lease);
    await _mutate(() {
      if (!active()) return;
      final cp = _checkpoints[source.key]!;
      if (cp.algorithm == 1) {
        cp.algorithm = 2;
        cp.fullBaseline = cp.initialized;
        cp.baselineAt ??= _clock();
        if (!cp.initialized) cp.seen.addAll(cp.pending.keys);
        // Keep legacy pending metadata for inspection/recovery; never notify it.
        cp.nextPage = 1;
        cp.error = null;
      }
      cp.baselineAt ??= _clock();
      if (source.kind == SubscriptionKind.collection && cp.algorithm < 3) {
        // Abandon only the automatic full scan. Keep dedupe, feed, read state,
        // legacy pending metadata and the independent history import cursor.
        cp.algorithm = 3;
        cp.initialized = false;
        cp.nextPage = 1;
        cp.catchingUp = false;
        cp.needsHeadRecheck = false;
        cp.signatures.clear();
        cp.knownPages = 0;
        cp.error = null;
        cp.blocked = false;
      }
    });
    if (!active()) return discovered;
    var cp = SourceCheckpoint.fromJson(_checkpoints[source.key]!.toJson());
    var pageNumber = cp.nextPage;

    final budget = _backgroundRunGeneration != null
        ? min(pageBudget, 3)
        : pageBudget;
    try {
      final pages = <int>[
        if (pageNumber > 1) 1,
        if (pageNumber > 2) pageNumber - 1,
      ];
      final advancing = max(1, budget - pages.length);
      for (var i = 0; i < advancing; i++) {
        pages.add(pageNumber + i);
      }
      for (final requestedPage in pages) {
        if (!active() || !await canRequestPage() || !active()) break;
        final page = await _requestPage(
          source,
          requestedPage,
          'live:${source.key}',
        );
        if (!active()) break;
        final snapshot = jsonEncode(cp.toJson());
        final result = await _mutate(() {
          if (!active() ||
              jsonEncode(_checkpoints[source.key]!.toJson()) != snapshot) {
            return (false, true, <String, SubscriptionFeedItem>{});
          }
          final next = SourceCheckpoint.fromJson(cp.toJson());
          final ids = page.items.map((e) => e.bvid).toList();
          final headProbe = requestedPage == 1 && next.nextPage > 1;
          final overlap = requestedPage < next.nextPage;
          if (!headProbe && source.kind != SubscriptionKind.collection) {
            _checkProgress(
              next.signatures,
              _pageSignature(ids),
              requestedPage,
              ids.isEmpty,
            );
          }
          if (headProbe && !listEquals(ids, next.firstPage)) {
            next.needsHeadRecheck = true;
            // Insertion shifts legitimate pages to other page numbers. The
            // pending head coverage pass will close the gap; stale signatures
            // must not misclassify this movement as an API pagination loop.
            next.signatures.clear();
          }
          if (requestedPage == 1) next.firstPage = ids;
          if (requestedPage == 2) next.secondPage = ids;
          next.total = page.totalCount;
          final wasInitialized = next.initialized;
          final known =
              page.items.isNotEmpty &&
              page.items.every(
                (video) =>
                    next.anchors.contains(video.bvid) ||
                    next.liveCoveredIds.contains(video.bvid) ||
                    (next.fullBaseline && next.seen.contains(video.bvid)) ||
                    (video.publishedAt != null &&
                        next.baselineAt != null &&
                        video.publishedAt!.isBefore(next.baselineAt!)),
              );
          final newerThanBoundary = page.items.any(
            (v) =>
                v.publishedAt != null &&
                next.watermark != null &&
                v.publishedAt!.isAfter(next.watermark!),
          );
          if (!overlap) {
            next.knownPages = known && !newerThanBoundary
                ? next.knownPages + 1
                : 0;
          }
          final additions = <String, SubscriptionFeedItem>{};
          next.scanCoveredIds = {
            ...next.scanCoveredIds,
            ...ids,
          }.take(SourceCheckpoint.liveCoverageLimit).toSet();
          for (final video in page.items) {
            final published = video.publishedAt;
            final validDate =
                published != null &&
                !published.isAfter(_clock().add(const Duration(minutes: 5)));
            if (validDate &&
                (next.scanNewest == null ||
                    published.isAfter(next.scanNewest!))) {
              next.scanNewest = published;
            }
            final unseen = !next.seen.contains(video.bvid);
            final isCollection = source.kind == SubscriptionKind.collection;
            final afterStart =
                validDate && !published.isBefore(next.baselineAt!);
            final event =
                unseen &&
                (isCollection
                    ? wasInitialized
                    : wasInitialized
                    ? (next.fullBaseline || afterStart)
                    : afterStart);
            if (event) {
              next.scanFoundNew = true;
              next.consecutiveIdleScans = 0;
            }
            if (_mergeLive(_feedItem(source, video), newEvent: event)) {
              additions[video.bvid] = _feed[video.bvid]!;
            }
            next.seen.add(video.bvid);
          }
          var complete = false;
          if (!headProbe) {
            next.nextPage = max(next.nextPage, requestedPage + 1);
            complete =
                !page.hasMore ||
                (source.kind == SubscriptionKind.collection
                    ? requestedPage >= 2
                    : (!wasInitialized
                          ? requestedPage >= 2
                          : next.knownPages >= 2));
          }
          next.failures = 0;
          next.retryAt = null;
          next.error = null;
          if (complete && next.needsHeadRecheck) {
            next.nextPage = 1;
            next.catchingUp = true;
            next.needsHeadRecheck = false;
            next.knownPages = 0;
            next.signatures.clear();
          } else if (complete) {
            next.catchingUp = false;
            next.initialized = true;
            next.fullBaseline = next.fullBaseline || !page.hasMore;
            next.anchors = {...next.firstPage, ...next.secondPage};
            next.liveCoveredIds = {
              ...next.anchors,
              ...next.scanCoveredIds,
              ...next.liveCoveredIds,
            }.take(SourceCheckpoint.liveCoverageLimit).toSet();
            next.scanCoveredIds.clear();
            if (wasInitialized && !next.scanFoundNew && !next.scanHadFailure) {
              next.consecutiveIdleScans++;
            }
            next.scanFoundNew = false;
            next.scanHadFailure = false;
            next.watermark = next.scanNewest ?? next.watermark;
            next.scanNewest = null;
            next.nextPage = 1;
            next.knownPages = 0;
            next.signatures.clear();
            next.lastSuccess = _clock();
          }
          _checkpoints[source.key] = next;
          _leaseUntil = _clock().add(requestTimeout * 3);
          _trimFeed();
          return (true, complete, additions);
        });
        if (result.$1) {
          // Observe only committed pages. A too-old date can invalidate a
          // candidate already evicted by the display cap or found elsewhere.
          for (final video in page.items) {
            final date = video.publishedAt;
            final previous = publicationDates[video.bvid];
            if (date != null && (previous == null || date.isBefore(previous))) {
              publicationDates[video.bvid] = date;
            }
          }
          discovered.addAll(result.$3);
        }
        if (!result.$1 || result.$2) break;
        cp = SourceCheckpoint.fromJson(_checkpoints[source.key]!.toJson());
      }
    } catch (error) {
      if (error is! _SubscriptionSitePaused &&
          active() &&
          !await deferAfterTransportFailure(error)) {
        await _mutate(() {
          if (!active()) return;
          final current = _checkpoints[source.key]!;
          current.scanHadFailure = true;
          if (error is SubscriptionPaginationException) {
            current.blocked = true;
            current.error = '${error.message}；已保存内容保留，可稍后手动重试。';
          } else {
            current.failures++;
            current.retryAt = _clock().add(
              Duration(minutes: min(60, 1 << min(current.failures, 6))),
            );
            current.error = '获取中断，已保存进度；网络或接口恢复后继续。';
          }
        });
      }
    }
    return discovered;
  }

  Future<void> startHistory(String sourceKey, {int? limit = 100}) async {
    if (limit != null && limit < 1) throw ArgumentError.value(limit);
    await _mutate(() {
      final source = _sources[sourceKey];
      if (source == null || source.paused) throw StateError('请先恢复订阅源');
      final existing = _historyJobs[sourceKey];
      if (existing != null) {
        existing.sourceToken = source.token;
        if (limit == null && existing.limit != null) {
          existing.limit = null;
          if (existing.status == HistoryImportStatus.limited) {
            existing.batches = max(0, existing.batches - 1);
            existing.nextPage = max(1, existing.nextPage - 1);
            existing.status = HistoryImportStatus.paused;
          }
        }
        return;
      }
      _historyJobs[sourceKey] = SubscriptionHistoryJob(
        id: '${_instanceId}_${++_leaseSequence}',
        sourceKey: sourceKey,
        sourceToken: source.token,
        limit: limit,
      );
    });
    await resumeHistory(sourceKey);
  }

  Future<void> pauseHistory(String sourceKey) async {
    _requests['history:$sourceKey']?.cancel();
    await _mutate(() {
      final job = _historyJobs[sourceKey];
      if (job != null && job.status == HistoryImportStatus.running) {
        job.status = HistoryImportStatus.paused;
      }
    });
  }

  Future<void> resumeHistory(String sourceKey) {
    if (_historyRuns.containsKey(sourceKey)) return _historyRuns[sourceKey]!;
    late final Future<void> run;
    run = _runHistory(sourceKey).whenComplete(() {
      if (identical(_historyRuns[sourceKey], run)) {
        _historyRuns.remove(sourceKey);
      }
      if (!_disposed) notifyListeners();
    });
    _historyRuns[sourceKey] = run;
    return run;
  }

  Future<List<SubscriptionFeedItem>> historyItems(
    String sourceKey, {
    int offset = 0,
    int count = 100,
  }) async {
    final job = _historyJobs[sourceKey];
    final seen = <String>{};
    final result = <SubscriptionFeedItem>[];
    if (job != null) {
      for (var index = 0; index < job.batches; index++) {
        final batch = await historyStorage.read(job.id, index);
        if (batch == null) throw const SubscriptionStorageException();
        for (final item in batch.items) {
          if (!job.ids.contains(item.bvid) || !seen.add(item.bvid)) continue;
          if (seen.length > offset) result.add(item);
          if (result.length >= count) return result;
        }
      }
    }
    // Legacy partial baselines are retained without changing their read state.
    for (final item
        in _checkpoints[sourceKey]?.pending.values ??
            <SubscriptionFeedItem>[]) {
      if (seen.add(item.bvid) && seen.length > offset) result.add(item);
      if (result.length >= count) break;
    }
    return result;
  }

  /// Imports immutable pages while holding the job's current write authorization.
  Future<void> _runHistory(String key) async {
    await initialize();
    final runOwner = '${_instanceId}_${++_leaseSequence}';
    final claimed = await _mutate(() {
      final job = _historyJobs[key];
      if (job == null ||
          job.status == HistoryImportStatus.complete ||
          job.status == HistoryImportStatus.limited ||
          (job.retryAt != null && _clock().isBefore(job.retryAt!)) ||
          (job.status == HistoryImportStatus.running &&
              job.runUntil != null &&
              _clock().isBefore(job.runUntil!))) {
        return false;
      }
      job.revisit = job.nextPage > 1;
      job.runOwner = runOwner;
      job.runUntil = _clock().add(requestTimeout * 3);
      job.status = HistoryImportStatus.running;
      job.error = null;
      return true;
    });
    if (!claimed) return;
    while (!_disposed && _foreground && enabled) {
      // A manual live refresh takes precedence at the next page boundary.
      if (_refresh != null) await _refresh;
      await reload();
      final job = _historyJobs[key];
      final source = _sources[key];
      if (job == null ||
          source == null ||
          source.paused ||
          source.token != job.sourceToken ||
          job.runOwner != runOwner ||
          job.status != HistoryImportStatus.running) {
        break;
      }
      final lease = await _acquireLease();
      if (lease == null) {
        await _mutate(() {
          final current = _historyJobs[key];
          if (current?.id == job.id) {
            current!.status = HistoryImportStatus.paused;
          }
        });
        break;
      }
      final epoch = _epoch;
      bool active() =>
          !_disposed &&
          _foreground &&
          enabled &&
          epoch == _epoch &&
          _ownsLease(lease) &&
          _sources[key]?.token == job.sourceToken &&
          _sources[key]?.paused == false &&
          _historyJobs[key]?.id == job.id &&
          _historyJobs[key]?.runOwner == runOwner &&
          _historyJobs[key]?.status == HistoryImportStatus.running;
      var attemptedWrite = false;
      try {
        var batch = await historyStorage.read(job.id, job.batches);
        if (!active()) break;
        final needsWrite = batch == null;
        if (batch == null) {
          final requestedPage = job.revisit
              ? max(1, job.nextPage - 1)
              : job.nextPage;
          final page = await _requestPage(
            source,
            requestedPage,
            'history:$key',
          );
          if (!active()) break;
          final signature = _pageSignature(page.items.map((e) => e.bvid));
          final signatures = Map<String, int>.from(job.signatures);
          _checkProgress(
            signatures,
            signature,
            requestedPage,
            page.items.isEmpty,
          );
          batch = SubscriptionHistoryBatch(
            page: requestedPage,
            items: [for (final video in page.items) _feedItem(source, video)],
            hasMore: page.hasMore,
            signature: signature,
            total: page.totalCount,
          );
        }
        if (batch.page != job.nextPage &&
            !(job.revisit && batch.page == job.nextPage - 1)) {
          throw const SubscriptionPaginationException('历史页与保存位置不一致');
        }
        final staged = batch;
        await _mutate(() async {
          if (!active()) return;
          final current = _historyJobs[key]!;
          if (current.batches != job.batches || current.runOwner != runOwner) {
            return;
          }
          // Start I/O only after checking the latest stored references.
          if (needsWrite) {
            attemptedWrite = true;
            await historyStorage.write(job.id, job.batches, staged);
          }
          final saved = needsWrite
              ? await historyStorage.read(job.id, job.batches)
              : staged;
          if (!active()) return;
          if (saved == null || saved.page != staged.page) {
            throw const SubscriptionPaginationException('历史页与保存位置不一致');
          }
          _checkProgress(
            current.signatures,
            saved.signature,
            saved.page,
            saved.items.isEmpty,
          );
          for (final item in saved.items) {
            if (current.limit != null && current.ids.length >= current.limit!) {
              break;
            }
            current.ids.add(item.bvid);
          }
          current.listChanged =
              current.listChanged ||
              (current.total != null &&
                  saved.total != null &&
                  current.total != saved.total);
          current.total = saved.total;
          current.batches++;
          current.nextPage = max(current.nextPage, saved.page + 1);
          current.revisit = false;
          current.runUntil = _clock().add(requestTimeout * 3);
          current.failures = 0;
          current.retryAt = null;
          current.error = null;
          if (!saved.hasMore) {
            current.status = HistoryImportStatus.complete;
          } else if (current.limit != null &&
              current.ids.length >= current.limit!) {
            current.status = HistoryImportStatus.limited;
          }
        });
      } catch (error) {
        if (error is! _SubscriptionSitePaused && !_disposed) {
          await _mutate(() {
            if (!active()) return;
            final current = _historyJobs[key]!;
            if (error is SubscriptionPaginationException) {
              current.status = HistoryImportStatus.blocked;
              current.error = '${error.message}；当前只能确认已导入的范围。';
            } else {
              current.status = HistoryImportStatus.failed;
              current.failures++;
              current.retryAt = _clock().add(
                Duration(minutes: min(60, 1 << min(current.failures, 6))),
              );
              current.error = '导入中断，已保存内容保留，稍后可继续。';
            }
          });
        }
        break;
      } finally {
        await _releaseLease(lease);
        // Deletion can win a cross-engine CAS after page I/O has started.
        if (attemptedWrite && _historyJobs[key]?.id != job.id && !_disposed) {
          await _reclaimHistoryJobs({job.id});
        }
      }
    }
    if (!_disposed) {
      await _mutate(() {
        final job = _historyJobs[key];
        if (job?.status == HistoryImportStatus.running &&
            job?.runOwner == runOwner) {
          job!.status = HistoryImportStatus.paused;
          job.runUntil = null;
        }
      });
    }
  }

  @override
  /// Cancels requests, delayed lifecycle transitions and scheduled work.
  void dispose() {
    _disposed = true;
    _foreground = false;
    _refreshAgain = false;
    _epoch++;
    _cancelRequests();
    cancelScheduledBackground();
    _timer?.cancel();
    final store = _snapshotStore;
    _scheduleFeedExpiry();
    unawaited(_nativeScheduler?.dispose());
    if (store is SqliteSubscriptionSnapshotStore) unawaited(store.close());
    super.dispose();
  }
}

/// An intentional request skip while Bilibili is rejecting traffic.
class _SubscriptionSitePaused implements Exception {
  const _SubscriptionSitePaused();
}

class SubscriptionUnifiedRestoreData {
  const SubscriptionUnifiedRestoreData._(
    this.sources,
    this.feed,
    this.historyCount,
  );
  final List<SubscriptionSource> sources;
  final List<SubscriptionFeedItem> feed;
  final int historyCount;

  int get itemCount => sources.length + feed.length + historyCount;
}

class SubscriptionUnifiedRestoreResult {
  const SubscriptionUnifiedRestoreResult({
    required this.added,
    required this.kept,
  });
  final int added;
  final int kept;
}

class SubscriptionStorageException implements Exception {
  const SubscriptionStorageException();
  @override
  String toString() => '订阅数据未保存，请重试';
}

class SubscriptionPaginationException implements Exception {
  const SubscriptionPaginationException(this.message);
  final String message;
}
