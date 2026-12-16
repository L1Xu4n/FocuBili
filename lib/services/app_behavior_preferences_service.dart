import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 定义应用行为偏好使用的可替换存储读取器，便于单元测试使用内存配置。
typedef AppBehaviorPreferencesLoader = Future<SharedPreferences> Function();

/// 统一管理账号写入、搜索记录和观看记录等全局行为开关。
class AppBehaviorPreferencesService {
  /// Notifies open pages after preferences have been successfully persisted.
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  static int _learningRetentionPolicyRevision = 0;
  static int _activeRetentionPolicyWrites = 0;
  static Future<void>? _retentionPolicyLock;
  static bool _retentionCacheDirty = false;

  /// 表示有设置事务正在排队、写入或回滚。
  static bool get hasActiveRetentionPolicyWrite =>
      _activeRetentionPolicyWrites > 0;

  /// 等到策略事务和偏好重读全部结束，操作错误由各自的调用方接收。
  static Future<void> waitForPendingRetentionPolicyWrites() async {
    while (_activeRetentionPolicyWrites > 0 || _retentionPolicyLock != null) {
      final pending = _retentionPolicyLock;
      if (pending == null) break;
      await pending;
    }
  }

  /// 同步登记事务，串行完成写入或回滚，并使先前读取的策略失效。
  static Future<T> runRetentionPolicyTransaction<T>(
    Future<T> Function() action,
  ) {
    _activeRetentionPolicyWrites += 1;
    bumpLearningRetentionPolicyRevision();
    return _enqueueRetentionPolicyOperation(() async {
      try {
        return await action();
      } finally {
        bumpLearningRetentionPolicyRevision();
        _activeRetentionPolicyWrites -= 1;
      }
    });
  }

  /// 将全量偏好重读与保留策略写入和回滚串行执行。
  static Future<T> runSerializedPreferencesReload<T>(
    Future<T> Function() action,
  ) => _enqueueRetentionPolicyOperation(action);

  /// 串行执行偏好操作，队列排空时清除锁，避免后续操作依赖旧 Zone。
  static Future<T> _enqueueRetentionPolicyOperation<T>(
    Future<T> Function() action,
  ) async {
    final previous = _retentionPolicyLock;
    final current = Completer<void>();
    _retentionPolicyLock = current.future;
    try {
      if (previous != null) {
        await previous;
      }
      return await action();
    } finally {
      if (identical(_retentionPolicyLock, current.future)) {
        _retentionPolicyLock = null;
      }
      current.complete();
    }
  }

  /// 缓存可能包含未落盘的策略时，清理必须先重新读取存储。
  static bool get isRetentionCacheDirty => _retentionCacheDirty;

  /// 标记缓存不可信，并使使用旧策略的清理失效。
  static void markRetentionCacheDirty() {
    _retentionCacheDirty = true;
    bumpLearningRetentionPolicyRevision();
  }

  /// 确认缓存可信，保持当前读取捕获的策略修订号有效。
  static void clearRetentionCacheDirty() {
    _retentionCacheDirty = false;
  }

  /// 读取保留策略修订号，用于识别清理期间发生的设置变更。
  static int get learningRetentionPolicyRevision =>
      _learningRetentionPolicyRevision;

  /// 使已读取旧策略的清理失效，在设置写入开始和结束时调用。
  static void bumpLearningRetentionPolicyRevision() {
    _learningRetentionPolicyRevision += 1;
  }

  static const String noteMarkdownEnabledKey =
      'app_behavior.note_markdown_enabled';
  static const String learningCompletedRetentionDaysKey =
      'app_behavior.learning_completed_retention_days';
  static const int defaultLearningCompletedRetentionDays = 14;
  static const List<int> learningCompletedRetentionDayOptions = <int>[
    0,
    3,
    7,
    14,
    30,
  ];

  /// 检查保留天数是否属于设置页支持的选项。
  static bool isValidLearningCompletedRetentionDays(int days) =>
      learningCompletedRetentionDayOptions.contains(days);

  /// 将保留天数显示为设置页使用的文字。
  static String learningCompletedRetentionLabel(int days) =>
      days == 0 ? '不清理' : '$days 天后清理';

  /// 创建行为偏好服务；未传入读取器时使用设备上的 SharedPreferences。
  AppBehaviorPreferencesService({
    AppBehaviorPreferencesLoader? preferencesLoader,
  }) : _preferencesLoader = preferencesLoader ?? SharedPreferences.getInstance;

  static const String _accountReadOnlyKey = 'app_behavior.account_read_only';
  static const String _searchHistoryEnabledKey =
      'app_behavior.search_history_enabled';
  static const String _watchHistoryEnabledKey =
      'app_behavior.watch_history_enabled';
  static const String _wbiSigningEnabledKey =
      'app_behavior.wbi_signing_enabled';
  final AppBehaviorPreferencesLoader _preferencesLoader;

  /// 读取账号只读开关；没有旧配置或读取失败时默认开启以保护账号。
  Future<bool> loadAccountReadOnly() async {
    return _loadBool(_accountReadOnlyKey, defaultValue: true);
  }

  /// 保存账号只读开关，并返回底层存储是否写入成功。
  Future<bool> saveAccountReadOnly(bool enabled) async {
    return _saveBool(_accountReadOnlyKey, enabled);
  }

  /// 读取搜索记录开关；旧版本没有配置时默认继续记录。
  Future<bool> loadSearchHistoryEnabled() async {
    return _loadBool(_searchHistoryEnabledKey, defaultValue: true);
  }

  /// 保存是否允许新增本机搜索记录。
  Future<bool> saveSearchHistoryEnabled(bool enabled) async {
    return _saveBool(_searchHistoryEnabledKey, enabled);
  }

  /// 读取观看记录开关；旧版本没有配置时默认继续记录。
  Future<bool> loadWatchHistoryEnabled() async {
    return _loadBool(_watchHistoryEnabledKey, defaultValue: true);
  }

  /// 保存是否允许新增本机观看记录。
  Future<bool> saveWatchHistoryEnabled(bool enabled) async {
    return _saveBool(_watchHistoryEnabledKey, enabled);
  }

  /// 读取播放请求签名开关；新安装、旧配置及读取失败时都默认关闭。
  Future<bool> loadWbiSigningEnabled() =>
      _loadBool(_wbiSigningEnabledKey, defaultValue: false);

  /// 保存播放请求签名开关，写入失败时让设置页恢复原值。
  Future<bool> saveWbiSigningEnabled(bool enabled) =>
      _saveBool(_wbiSigningEnabledKey, enabled);

  /// 已有笔记也默认按纯文本显示，直到用户主动启用 Markdown。
  Future<bool> loadNoteMarkdownEnabled() =>
      _loadBool(noteMarkdownEnabledKey, defaultValue: false);

  /// 只保存正文显示偏好，不改动任何笔记。
  Future<bool> saveNoteMarkdownEnabled(bool enabled) =>
      _saveBool(noteMarkdownEnabledKey, enabled);

  /// 为设置页读取保留天数，存储不可用时也使用默认值。
  Future<int> loadLearningCompletedRetentionDays() async =>
      await tryLoadLearningCompletedRetentionDays() ??
      defaultLearningCompletedRetentionDays;

  /// 从可信缓存读取保留天数，存储不可用或无法恢复缓存时返回 null。
  Future<int?> tryLoadLearningCompletedRetentionDays() async {
    try {
      final preferences = await _preferencesLoader();
      if (_retentionCacheDirty) {
        if (hasActiveRetentionPolicyWrite) return null;
        // 恢复也会改写缓存，排队避免覆盖期间开始的新保存。
        await _enqueueRetentionPolicyOperation(() async {
          if (_retentionCacheDirty) {
            await preferences.reload();
            clearRetentionCacheDirty();
          }
        });
      }
      final days = preferences.get(learningCompletedRetentionDaysKey);
      return days is int && isValidLearningCompletedRetentionDays(days)
          ? days
          : defaultLearningCompletedRetentionDays;
    } catch (_) {
      return null;
    }
  }

  /// 串行保存保留天数，落盘或回滚期间阻止清理，成功后通知设置页。
  Future<void> saveLearningCompletedRetentionDays(int days) {
    if (!isValidLearningCompletedRetentionDays(days)) {
      return Future<void>.error(ArgumentError.value(days, 'days'));
    }
    return runRetentionPolicyTransaction(() async {
      final preferences = await _preferencesLoader();
      try {
        if (!await preferences.setInt(
          learningCompletedRetentionDaysKey,
          days,
        )) {
          throw StateError('无法保存学习清单自动清理设置');
        }
      } catch (error, stackTrace) {
        try {
          await preferences.reload();
        } catch (_) {
          markRetentionCacheDirty();
        }
        Error.throwWithStackTrace(error, stackTrace);
      }
      clearRetentionCacheDirty();
      changes.value++;
    });
  }

  /// 从本机读取布尔偏好；存储不可用时使用调用方指定的安全默认值。
  Future<bool> _loadBool(String key, {required bool defaultValue}) async {
    try {
      final SharedPreferences preferences = await _preferencesLoader();
      return preferences.getBool(key) ?? defaultValue;
    } catch (_) {
      return defaultValue;
    }
  }

  /// 向本机写入布尔偏好；存储异常时返回失败而不让设置页崩溃。
  Future<bool> _saveBool(String key, bool value) async {
    try {
      final SharedPreferences preferences = await _preferencesLoader();
      final saved = await preferences.setBool(key, value);
      if (saved) changes.value++;
      return saved;
    } catch (_) {
      return false;
    }
  }
}
