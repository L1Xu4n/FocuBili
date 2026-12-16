import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';

import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/playback_request_diagnostic.dart';
import '../models/video_metadata_request_diagnostic.dart';
import '../platform/app_platform.dart';
import '../platform/platform_services.dart';
import '../core/build_metadata.g.dart';
import 'app_layout_preferences_service.dart';
import 'focus_notification_service.dart';
import 'network_diagnostics.dart';
import 'subtitle_diagnostic_log.dart';
import 'webview_environment_service.dart';

/// 定义读取问题诊断本机存储的可替换入口，便于单元测试使用内存偏好设置。
typedef ProblemDiagnosticsPreferencesLoader =
    Future<SharedPreferences> Function();

/// 定义读取应用版本的可替换入口，便于测试固定版本文本。
typedef ProblemDiagnosticsAppVersionLoader = Future<String> Function();

/// 定义读取当前平台、系统版本和设备类型的可替换入口，便于测试不依赖原生通道。
typedef ProblemDiagnosticsDeviceInfoLoader =
    Future<DiagnosticDeviceInfo> Function();

/// 定义读取原生提醒诊断状态的可替换入口，测试可以固定闹钟事件。
typedef ReminderDiagnosticsLoader =
    Future<ReminderDiagnosticsSnapshot> Function();

/// 定义清除原生提醒诊断事件的可替换入口，测试不会触碰真实闹钟。
typedef ReminderDiagnosticsClearer = Future<void> Function();

/// 保存与问题定位相关但不含主机名、标识符、Cookie 或完整请求地址的系统环境信息。
class DiagnosticDeviceInfo {
  /// 创建一份已脱敏的平台、系统版本、可选 API 和设备类型信息。
  const DiagnosticDeviceInfo({
    required this.platformName,
    required this.systemVersion,
    required this.apiLevel,
    required this.model,
    this.publicInfo = const {},
  });

  /// 当前操作系统的公开名称，例如“Android”或“Windows”。
  final String platformName;

  /// 当前操作系统的公开版本；不会包含 Windows 电脑名称或账号名称。
  final String systemVersion;

  /// Android 的公开 API 级别；Windows 等平台为空。
  final int? apiLevel;

  /// Android 厂商型号或“Windows PC”；不读取主机名、序列号、Android ID、MAC 地址或广告标识符。
  final String model;
  final Map<String, String> publicInfo;

  /// 从 Android 方法通道返回的字典中读取并校验环境信息。
  factory DiagnosticDeviceInfo.fromPlatformMap(Map<Object?, Object?> values) {
    final String release = (values['androidRelease'] as String? ?? '').trim();
    final int? apiLevel = (values['apiLevel'] as num?)?.toInt();
    final String model = (values['model'] as String? ?? '').trim();

    String? eventTime(String key) {
      final value = values[key];
      if (value is! int || value <= 0 || value > 4102444800000) return null;
      return formatDiagnosticDateTime(
        DateTime.fromMillisecondsSinceEpoch(value),
      );
    }

    final activityStart = eventTime('activityStartedAtMs');
    final inputChange = eventTime('lastInputConfigurationChangeAtMs');
    final activityCount = values['activityCreatesInProcess'];
    final restoredState = values['restoredActivityState'];
    final previousConfigChange = values['previousActivityChangedConfiguration'];
    return DiagnosticDeviceInfo(
      platformName: 'Android',
      systemVersion: release.isEmpty ? '未知' : release,
      apiLevel: apiLevel != null && apiLevel > 0 ? apiLevel : null,
      model: model.isEmpty ? '未知设备' : model,
      publicInfo: {
        for (final key in [
          'securityPatch',
          'supportedAbis',
          'networkType',
          'batteryPercent',
          'totalMemoryMiB',
          'availableMemoryMiB',
        ])
          if (values[key] is String || values[key] is num)
            key: values[key]
                .toString()
                .replaceAll(RegExp(r'[\r\n]'), ' ')
                .substring(0, values[key].toString().length.clamp(0, 120)),
        '当前 Android 界面创建时间': ?activityStart,
        if (activityCount is int && activityCount > 0)
          '本进程 Android 界面创建次数': '$activityCount',
        if (restoredState is bool) '系统曾提供界面恢复状态': restoredState ? '是' : '否',
        if (previousConfigChange is bool)
          '上一界面因配置变更销毁': previousConfigChange ? '是' : '否',
        '最近输入配置变更': ?inputChange,
      },
    );
  }

  /// 判断当前诊断环境是否来自 Windows，供页面隐藏 Android 专属权限字段。
  bool get isWindows => platformName.toLowerCase() == 'windows';

  /// 返回适合页面和复制文本展示的跨平台系统版本字符串。
  String get systemLabel {
    if (platformName.toLowerCase() == 'android') {
      final String apiLabel = apiLevel == null ? 'API 未知' : 'API $apiLevel';
      return 'Android $systemVersion / $apiLabel';
    }
    return '$platformName $systemVersion'.trim();
  }
}

/// 保存一次不含任务正文和会话编号的闹钟安排、恢复或触发事件。
class ReminderDiagnosticEvent {
  /// 创建一条只包含时间、固定类型、结果和调度模式的提醒事件。
  const ReminderDiagnosticEvent({
    required this.occurredAt,
    required this.type,
    required this.result,
    required this.mode,
  });

  final DateTime occurredAt;
  final String type;
  final String result;
  final String mode;

  /// 从平台提醒字典读取一条事件；缺失时间或固定字段时返回空。
  static ReminderDiagnosticEvent? tryParse(Map<Object?, Object?> values) {
    final int timeMs = (values['timeMs'] as num?)?.toInt() ?? 0;
    final String type = (values['type'] as String? ?? '').trim();
    final String result = (values['result'] as String? ?? '').trim();
    final String mode = (values['mode'] as String? ?? '').trim();
    if (timeMs <= 0 || type.isEmpty || result.isEmpty) {
      return null;
    }
    return ReminderDiagnosticEvent(
      occurredAt: DateTime.fromMillisecondsSinceEpoch(timeMs),
      type: type,
      result: result,
      mode: mode,
    );
  }

  /// 返回问题诊断页面使用的中文事件类型。
  String get typeLabel => switch (type) {
    'schedule' => '安排提醒',
    'trigger' => '触发提醒',
    'restore' => '恢复提醒',
    'cancel' => '取消提醒',
    _ => type,
  };

  /// 返回常见原生结果的中文说明，未知结果保留原文用于定位。
  String get resultLabel => switch (result) {
    'scheduled' => '已进入系统提醒队列',
    'notification_posted' => '通知已提交给系统',
    'notification_permission_denied' => '通知运行时权限被拒绝',
    'notifications_disabled' => '应用通知总开关已关闭',
    'cancelled' => '已取消',
    'nothing_pending' => '没有待恢复提醒',
    'invalid_request' => '提醒参数或时间无效',
    'system_rejected' => '系统拒绝安排提醒',
    'storage_failed' => '待提醒记录保存失败',
    _ when result.startsWith('restored_') =>
      '已恢复 ${result.substring('restored_'.length)} 条提醒',
    _ => result,
  };
}

/// 汇总 Android 闹钟或 Windows Toast 的待触发状态、权限限制和最近系统事件。
class ReminderDiagnosticsSnapshot {
  /// 创建一份可安全展示和复制的提醒诊断快照。
  const ReminderDiagnosticsSnapshot({
    required this.pendingCount,
    required this.lastScheduledAt,
    required this.lastTriggeredAt,
    required this.lastRestoredAt,
    required this.lastTriggerResult,
    required this.lastScheduleMode,
    required this.exactAlarmAllowed,
    required this.notificationsEnabled,
    required this.batteryOptimizationIgnored,
    required this.backgroundRestricted,
    required this.manufacturer,
    required this.events,
  });

  final int pendingCount;
  final DateTime? lastScheduledAt;
  final DateTime? lastTriggeredAt;
  final DateTime? lastRestoredAt;
  final String lastTriggerResult;
  final String lastScheduleMode;
  final bool exactAlarmAllowed;
  final bool notificationsEnabled;
  final bool batteryOptimizationIgnored;
  final bool backgroundRestricted;
  final String manufacturer;
  final List<ReminderDiagnosticEvent> events;

  /// 从平台提醒字典读取诊断状态，忽略损坏的单条事件。
  factory ReminderDiagnosticsSnapshot.fromPlatformMap(
    Map<Object?, Object?> values,
  ) {
    final List<ReminderDiagnosticEvent> events = <ReminderDiagnosticEvent>[];
    final Object? rawEvents = values['events'];
    if (rawEvents is List) {
      for (final Object? rawEvent in rawEvents) {
        if (rawEvent is! Map) continue;
        final ReminderDiagnosticEvent? event = ReminderDiagnosticEvent.tryParse(
          Map<Object?, Object?>.from(rawEvent),
        );
        if (event != null) {
          events.add(event);
        }
      }
    }
    return ReminderDiagnosticsSnapshot(
      pendingCount: ((values['pendingCount'] as num?)?.toInt() ?? 0)
          .clamp(0, 1000)
          .toInt(),
      lastScheduledAt: _dateTimeFromMilliseconds(values['lastScheduledAtMs']),
      lastTriggeredAt: _dateTimeFromMilliseconds(values['lastTriggeredAtMs']),
      lastRestoredAt: _dateTimeFromMilliseconds(values['lastRestoredAtMs']),
      lastTriggerResult: (values['lastTriggerResult'] as String? ?? 'never')
          .trim(),
      lastScheduleMode: (values['lastScheduleMode'] as String? ?? 'never')
          .trim(),
      exactAlarmAllowed: values['exactAlarmAllowed'] == true,
      notificationsEnabled: values['notificationsEnabled'] == true,
      batteryOptimizationIgnored: values['batteryOptimizationIgnored'] == true,
      backgroundRestricted: values['backgroundRestricted'] == true,
      manufacturer: (values['manufacturer'] as String? ?? '').trim(),
      events: List<ReminderDiagnosticEvent>.unmodifiable(events),
    );
  }

  /// 创建原生通道不可用时的空快照，诊断页仍可正常加载其他内容。
  factory ReminderDiagnosticsSnapshot.unavailable() {
    return const ReminderDiagnosticsSnapshot(
      pendingCount: 0,
      lastScheduledAt: null,
      lastTriggeredAt: null,
      lastRestoredAt: null,
      lastTriggerResult: 'unavailable',
      lastScheduleMode: 'unavailable',
      exactAlarmAllowed: false,
      notificationsEnabled: false,
      batteryOptimizationIgnored: false,
      backgroundRestricted: false,
      manufacturer: '',
      events: <ReminderDiagnosticEvent>[],
    );
  }

  /// 把平台毫秒时间戳转换为本地时间，零值和错误类型统一返回空。
  static DateTime? _dateTimeFromMilliseconds(Object? value) {
    final int milliseconds = (value as num?)?.toInt() ?? 0;
    return milliseconds <= 0
        ? null
        : DateTime.fromMillisecondsSinceEpoch(milliseconds);
  }
}

/// 保存一条可复制给开发者的脱敏错误记录。
class ProblemDiagnosticEntry {
  /// 创建一条最近错误记录；附加信息必须是不会识别用户身份的短文本。
  const ProblemDiagnosticEntry({
    required this.occurredAt,
    required this.category,
    required this.operation,
    required this.description,
    this.errorCode,
    this.additionalInfo = const <String, String>{},
  });

  /// 错误发生的本机时间。
  final DateTime occurredAt;

  /// 便于诊断文本稳定处理的英文分类，例如 riskControl、network、playback。
  final String category;

  /// 不含用户输入的固定操作名，例如 load_play_url 或 search_video。
  final String operation;

  /// 平台或业务错误码；没有可靠代码时为空。
  final int? errorCode;

  /// 面向用户和开发者的简短、脱敏错误说明。
  final String description;

  /// 只保存有限的播放器状态或布尔标记，不保存视频地址、Cookie、搜索词或笔记内容。
  final Map<String, String> additionalInfo;

  /// 返回页面中的中文分类标签，保留英文分类给复制诊断文本使用。
  String get categoryLabel => switch (category) {
    'riskControl' => '播放错误 / 请求限制',
    'network' => '网络错误',
    'selfCheck' => '网络自检',
    'playback' => '播放错误',
    'playbackRequest' => '播放请求',
    'videoMetadataRequest' => '视频资料请求',
    'app' => '应用错误',
    _ => '其他错误',
  };

  /// 返回页面中的中文操作标签，固定操作名仍会写入复制文本方便程序化定位。
  String get operationLabel => switch (operation) {
    'load_play_url' => '获取视频播放地址',
    'search_video' => '搜索视频',
    'qr_generate' => '生成二维码',
    'qr_poll' => '查询扫码结果',
    'check_api' => '视频接口自检',
    'check_passport' => '扫码接口自检',
    'open_video_detail' => '获取视频详情',
    'flutter_framework' => 'Flutter 界面运行',
    'dart_runtime' => 'Dart 运行时',
    _ => operation,
  };

  /// 将诊断记录转换为可安全写入 SharedPreferences 的 JSON 字典。
  Map<String, Object> toJson() {
    return <String, Object>{
      'occurredAt': occurredAt.toUtc().toIso8601String(),
      'category': category,
      'operation': operation,
      'errorCode': errorCode ?? 0,
      'hasErrorCode': errorCode != null,
      'description': description,
      'additionalInfo': additionalInfo,
    };
  }

  /// 从本机 JSON 安全读取一条诊断记录；损坏、过长或缺失关键字段时返回 null。
  static ProblemDiagnosticEntry? tryParse(Map<String, dynamic> json) {
    final Object? occurredAt = json['occurredAt'];
    final Object? category = json['category'];
    final Object? operation = json['operation'];
    final Object? description = json['description'];
    if (occurredAt is! String ||
        category is! String ||
        operation is! String ||
        description is! String) {
      return null;
    }
    final DateTime? parsedTime = DateTime.tryParse(occurredAt);
    final String safeCategory = category.trim();
    final String safeOperation = operation.trim();
    final String safeDescription = description.trim();
    if (parsedTime == null ||
        safeCategory.isEmpty ||
        safeOperation.isEmpty ||
        safeDescription.isEmpty ||
        safeDescription.length > 240) {
      return null;
    }
    final bool hasErrorCode = json['hasErrorCode'] == true;
    final Object? rawCode = json['errorCode'];
    final int? errorCode = hasErrorCode && rawCode is num
        ? rawCode.toInt().clamp(-999999, 999999).toInt()
        : null;
    final Map<String, String> additionalInfo = <String, String>{};
    final Object? rawAdditionalInfo = json['additionalInfo'];
    if (rawAdditionalInfo is Map) {
      for (final MapEntry<Object?, Object?> item in rawAdditionalInfo.entries) {
        final String key = item.key?.toString().trim() ?? '';
        final String value = item.value?.toString().trim() ?? '';
        if (key.isEmpty ||
            value.isEmpty ||
            key.length > 40 ||
            value.length > 120 ||
            additionalInfo.length >= PlaybackRequestDiagnostic.maximumFields) {
          continue;
        }
        additionalInfo[key] = value;
      }
    }
    return ProblemDiagnosticEntry(
      occurredAt: parsedTime.toLocal(),
      category: safeCategory,
      operation: safeOperation,
      errorCode: errorCode,
      description: safeDescription,
      additionalInfo: Map<String, String>.unmodifiable(additionalInfo),
    );
  }
}

/// 汇总一次诊断页面或复制动作所需的环境信息、生成时间和最近错误。
class ProblemDiagnosticsSnapshot {
  /// 创建一份完整诊断快照；错误记录以最新优先的顺序保存。
  const ProblemDiagnosticsSnapshot({
    required this.appVersion,
    required this.deviceInfo,
    required this.generatedAt,
    required this.recentErrors,
    required this.reminderDiagnostics,
    this.webViewInfo,
    this.buildTime = appBuildTime,
    this.environment = const {},
  });

  /// 当前已安装应用的语义版本与构建号。
  final String appVersion;
  final String buildTime;
  final Map<String, String> environment;

  /// 当前设备的公开、脱敏跨平台环境信息。
  final DiagnosticDeviceInfo deviceInfo;

  /// 本次页面加载或复制文本生成的时间。
  final DateTime generatedAt;

  /// 最多保留固定数量的近期脱敏错误。
  final List<ProblemDiagnosticEntry> recentErrors;
  final ReminderDiagnosticsSnapshot reminderDiagnostics;
  final WebViewEnvironment? webViewInfo;
}

/// 提供问题诊断 MVP 的本机记录、环境读取、复制文本和清空能力。
class ProblemDiagnosticsService {
  /// 创建诊断服务；可注入时钟、偏好设置和环境读取函数以支持稳定测试。
  ProblemDiagnosticsService({
    ProblemDiagnosticsPreferencesLoader? preferencesLoader,
    ProblemDiagnosticsAppVersionLoader? appVersionLoader,
    ProblemDiagnosticsDeviceInfoLoader? deviceInfoLoader,
    ReminderDiagnosticsLoader? reminderDiagnosticsLoader,
    ReminderDiagnosticsClearer? reminderDiagnosticsClearer,
    Future<WebViewEnvironment> Function()? webViewInfoLoader,
    DateTime Function()? clock,
  }) : _preferencesLoader = preferencesLoader ?? SharedPreferences.getInstance,
       _appVersionLoader = appVersionLoader ?? _loadInstalledAppVersion,
       _deviceInfoLoader = deviceInfoLoader ?? _loadNativeDeviceInfo,
       _reminderDiagnosticsLoader =
           reminderDiagnosticsLoader ?? _loadNativeReminderDiagnostics,
       _reminderDiagnosticsClearer =
           reminderDiagnosticsClearer ?? _clearNativeReminderDiagnostics,
       _webViewInfoLoader =
           webViewInfoLoader ?? const WebViewEnvironmentService().load,
       _clock = clock ?? DateTime.now;

  static const String _storageKey = 'focubili_problem_diagnostics_v1';

  /// 页面展示 20 条，完整 ZIP 最多保留 200 条，避免偏好文件无限增长。
  static const int maximumRecentErrors = 20;
  static const int maximumStoredEvents = 200;

  // 请求结果与紧随其后的播放器错误可能同时到达，所有实例共用写入队列。
  static Future<void>? _pendingWrites;

  static Future<void> _enqueue(Future<void> Function() write) {
    final previous = _pendingWrites ?? Future<void>.value();
    final operation = previous.then((_) => write());
    _pendingWrites = operation;
    return operation.whenComplete(() {
      if (identical(_pendingWrites, operation)) _pendingWrites = null;
    });
  }

  static const MethodChannel _deviceChannel = MethodChannel(
    'com.focubili.app/device_status',
  );

  final ProblemDiagnosticsPreferencesLoader _preferencesLoader;
  final ProblemDiagnosticsAppVersionLoader _appVersionLoader;
  final ProblemDiagnosticsDeviceInfoLoader _deviceInfoLoader;
  final ReminderDiagnosticsLoader _reminderDiagnosticsLoader;
  final ReminderDiagnosticsClearer _reminderDiagnosticsClearer;
  final DateTime Function() _clock;
  final Future<WebViewEnvironment> Function() _webViewInfoLoader;
  WebViewEnvironment? _webViewInfo;

  /// 读取公开内核信息，并供诊断页面和后续复制报告复用。
  Future<WebViewEnvironment> loadWebViewInfo() async {
    try {
      _webViewInfo = await _webViewInfoLoader().timeout(
        const Duration(seconds: 6),
      );
    } catch (_) {
      _webViewInfo = const WebViewEnvironment(
        message: '无法读取系统 WebView 信息，请稍后重试。',
      );
    }
    return _webViewInfo!;
  }

  /// 读取当前设备已保存的最近错误，损坏记录会被自动忽略。
  Future<List<ProblemDiagnosticEntry>> loadRecentErrors({
    bool strict = false,
    bool all = false,
  }) async {
    final limit = all ? maximumStoredEvents : maximumRecentErrors;
    try {
      final SharedPreferences preferences = await _preferencesLoader();
      final String? rawJson = preferences.getString(_storageKey);
      if (rawJson == null) {
        return const <ProblemDiagnosticEntry>[];
      }
      if (rawJson.trim().isEmpty && !strict) return const [];
      final Object? decoded = jsonDecode(rawJson);
      if (decoded is! List<Object?>) {
        if (strict) throw const FormatException('Invalid diagnostics document');
        return const <ProblemDiagnosticEntry>[];
      }
      final List<ProblemDiagnosticEntry> records = <ProblemDiagnosticEntry>[];
      for (final Object? item in decoded) {
        if (item is! Map) {
          if (strict) throw const FormatException('Invalid diagnostic record');
          continue;
        }
        if (strict) _validateExportEntry(item);
        final ProblemDiagnosticEntry? record = ProblemDiagnosticEntry.tryParse(
          Map<String, dynamic>.from(item),
        );
        if (record == null && strict) {
          throw const FormatException('Unsupported diagnostic record');
        }
        if (record != null && records.length < limit) {
          records.add(strict ? _sanitizeEntry(record) : record);
        }
        if (!strict && records.length >= limit) {
          break;
        }
      }
      records.sort(
        (ProblemDiagnosticEntry left, ProblemDiagnosticEntry right) =>
            right.occurredAt.compareTo(left.occurredAt),
      );
      return List<ProblemDiagnosticEntry>.unmodifiable(records);
    } catch (_) {
      if (strict) throw const FormatException('Unreadable diagnostics storage');
      // 诊断存储本身不可用时保持空列表，绝不影响正常播放、搜索和笔记功能。
      return const <ProblemDiagnosticEntry>[];
    }
  }

  static void _validateExportEntry(Map values) {
    const fields = {
      'occurredAt',
      'category',
      'operation',
      'description',
      'hasErrorCode',
      'errorCode',
      'additionalInfo',
    };
    final hasCode = values['hasErrorCode'];
    final code = values['errorCode'];
    if (values.keys.any((key) => !fields.contains(key)) ||
        (hasCode != null && hasCode is! bool) ||
        (hasCode == true && code == null) ||
        (code != null &&
            (code is! num ||
                !code.isFinite ||
                code != code.toInt() ||
                code < -999999 ||
                code > 999999)) ||
        (hasCode != true && code != null && code != 0)) {
      throw const FormatException('Invalid diagnostic fields');
    }
    final info = values['additionalInfo'];
    if (info == null) return;
    if (info is! Map || info.length > PlaybackRequestDiagnostic.maximumFields) {
      throw const FormatException('Invalid diagnostic details');
    }
    final keys = <String>{};
    for (final entry in info.entries) {
      if (entry.key is! String || entry.value is! String) {
        throw const FormatException('Invalid diagnostic details');
      }
      final key = (entry.key as String).trim();
      final value = (entry.value as String).trim();
      if (key.isEmpty ||
          key.length > 40 ||
          value.isEmpty ||
          value.length > 120 ||
          !keys.add(key)) {
        throw const FormatException('Invalid diagnostic details');
      }
    }
  }

  Future<void> recordVideoMetadataRequest(
    VideoMetadataRequestDiagnostic diagnostic, {
    required bool details,
  }) {
    return record(
      ProblemDiagnosticEntry(
        occurredAt: _clock(),
        category: 'videoMetadataRequest',
        operation: details ? 'open_video_detail' : 'resolve_video_parts',
        errorCode: int.tryParse(diagnostic.fields['api_code'] ?? '') == 0
            ? null
            : int.tryParse(diagnostic.fields['api_code'] ?? ''),
        description: diagnostic.fields['outcome'] == 'success'
            ? '视频资料请求成功。'
            : '视频资料请求未完成，请结合阶段和状态码检查。',
        additionalInfo: diagnostic.fields,
      ),
    );
  }

  /// 保存本次请求的安全执行事实，成功返回低画质也会留下诊断证据。
  Future<void> recordPlaybackRequest(PlaybackRequestDiagnostic diagnostic) {
    final fields = diagnostic.fields;
    final apiCode = int.tryParse(fields['api_code'] ?? '');
    final description = switch (fields['outcome']) {
      'success' => '播放数据请求成功。',
      'quality_downgrade' => '实际视频轨低于请求清晰度，请结合会话状态检查。',
      _ => '播放数据请求未完成，请结合请求阶段检查。',
    };
    return record(
      ProblemDiagnosticEntry(
        occurredAt: _clock(),
        category: 'playbackRequest',
        operation: 'load_play_url',
        errorCode: apiCode == 0 ? null : apiCode,
        description: description,
        additionalInfo: fields,
      ),
    );
  }

  /// 记录播放器失败；只提取状态码、固定操作名和脱敏状态，不记录地址或会话数据。
  Future<void> recordPlaybackFailure({
    required String message,
    required String playerState,
    required bool multiPart,
  }) {
    final int? code = _extractErrorCode(message);
    final String category = _categoryFor(message, code, fallback: 'playback');
    return record(
      ProblemDiagnosticEntry(
        occurredAt: _clock(),
        category: category,
        operation: 'load_play_url',
        errorCode: code,
        description: _descriptionForPlayback(message, code, category),
        additionalInfo: <String, String>{
          'player_state': _sanitizeText(playerState, fallback: 'unknown'),
          'multi_part': multiPart.toString(),
        },
      ),
    );
  }

  /// 记录网络或业务请求失败；调用方只传固定操作名和错误说明，不传用户搜索词或 URL。
  Future<void> recordNetworkFailure({
    required String operation,
    required String message,
  }) {
    final int? code = _extractErrorCode(message);
    final String category = _categoryFor(message, code, fallback: 'network');
    final String safeOperation = _sanitizeOperation(operation);
    // 搜索服务的动态错误文本有机会回显用户关键词，因此诊断只保留固定说明和已提取的安全错误码。
    final String safeMessage =
        safeOperation == 'search_video' || safeOperation == 'search_user'
        ? '网络连接失败。'
        : message;
    return record(
      ProblemDiagnosticEntry(
        occurredAt: _clock(),
        category: category,
        operation: safeOperation,
        errorCode: code,
        description: _descriptionForNetwork(safeMessage, code, category),
      ),
    );
  }

  Future<void> recordTransportFailure(String operation, Object error) {
    final issue = NetworkIssue.classify(error);
    return record(
      ProblemDiagnosticEntry(
        occurredAt: _clock(),
        category: 'network',
        operation: operation,
        description: issue.label,
        errorCode: error is SocketException ? error.osError?.errorCode : null,
        additionalInfo: {'issue': issue.name},
      ),
    );
  }

  Future<void> recordCheck(NetworkCheckResult result) => record(
    ProblemDiagnosticEntry(
      occurredAt: _clock(),
      category: 'selfCheck',
      operation: 'check_${result.endpoint.name}',
      description: result.message,
      additionalInfo: result.stages,
    ),
  );

  /// 记录未预期框架或运行时错误；只保留安全异常类名，不保存异常原文和堆栈。
  Future<void> recordUnexpectedError({
    required String operation,
    String? errorType,
  }) {
    final String safeErrorType = _sanitizeErrorType(errorType ?? '');
    return record(
      ProblemDiagnosticEntry(
        occurredAt: _clock(),
        category: 'app',
        operation: _sanitizeOperation(operation),
        description: '应用遇到未预期错误，请复制诊断信息后反馈给开发者。',
        additionalInfo: safeErrorType.isEmpty
            ? const <String, String>{}
            : <String, String>{'error_type': safeErrorType},
      ),
    );
  }

  /// 将一条已脱敏记录写入设备，并只保留最新的固定数量。
  Future<void> record(ProblemDiagnosticEntry entry) {
    return _enqueue(() => _recordEntry(entry));
  }

  Future<void> _recordEntry(ProblemDiagnosticEntry entry) async {
    try {
      final List<ProblemDiagnosticEntry> existing = await loadRecentErrors(
        all: true,
      );
      final ProblemDiagnosticEntry safeEntry = _sanitizeEntry(entry);
      final List<ProblemDiagnosticEntry> records =
          <ProblemDiagnosticEntry>[safeEntry, ...existing]..sort(
            (ProblemDiagnosticEntry left, ProblemDiagnosticEntry right) =>
                right.occurredAt.compareTo(left.occurredAt),
          );
      final List<ProblemDiagnosticEntry> limited = records
          .take(maximumStoredEvents)
          .toList(growable: false);
      final SharedPreferences preferences = await _preferencesLoader();
      await preferences.setString(
        _storageKey,
        jsonEncode(
          limited
              .map((ProblemDiagnosticEntry entry) => entry.toJson())
              .toList(growable: false),
        ),
      );
    } catch (_) {
      // 写诊断失败不能反过来制造新的错误，也不能打断原始业务流程。
    }
  }

  /// 清空本机诊断记录；登录状态、观看记录、笔记和学习清单不会受到影响。
  Future<void> clearRecentErrors() {
    return _enqueue(_clearRecentErrors);
  }

  Future<void> _clearRecentErrors() async {
    NetworkTrace.clear();
    SubtitleDiagnosticLog.instance.clear();
    try {
      final SharedPreferences preferences = await _preferencesLoader();
      await preferences.remove(_storageKey);
      await _reminderDiagnosticsClearer();
    } catch (_) {
      // 存储暂不可用时页面仍会在重新加载后显示实际可读取的数据。
    }
  }

  /// 读取诊断快照；页面进入和刷新时可同时更新 Android WebView 信息。
  Future<ProblemDiagnosticsSnapshot> loadSnapshot({
    bool refreshWebViewInfo = false,
    bool strictStorage = false,
    bool all = false,
  }) async {
    await _pendingWrites;
    final List<Object> values = await Future.wait<Object>(<Future<Object>>[
      _loadVersionSafely(),
      _loadDeviceInfoSafely(),
      loadRecentErrors(strict: strictStorage, all: all),
      _loadReminderDiagnosticsSafely(),
    ]);
    final DiagnosticDeviceInfo deviceInfo = values[1] as DiagnosticDeviceInfo;
    if (refreshWebViewInfo &&
        deviceInfo.platformName.toLowerCase() == 'android') {
      await loadWebViewInfo();
    }
    return ProblemDiagnosticsSnapshot(
      appVersion: values[0] as String,
      deviceInfo: deviceInfo,
      generatedAt: _clock(),
      recentErrors: values[2] as List<ProblemDiagnosticEntry>,
      reminderDiagnostics: values[3] as ReminderDiagnosticsSnapshot,
      webViewInfo: _webViewInfo,
      environment: await _loadEnvironmentInfo(),
    );
  }

  /// 按用户要求的固定格式生成可复制诊断文本，并在末尾明确写出隐私范围。
  Future<String> buildCopyText({bool strictStorage = false}) async {
    final ProblemDiagnosticsSnapshot snapshot = await loadSnapshot(
      strictStorage: strictStorage,
    );
    return formatReport(snapshot);
  }

  String formatSummary(ProblemDiagnosticsSnapshot snapshot) {
    final text = StringBuffer()
      ..writeln(
        'FocuBili ${snapshot.appVersion} · ${snapshot.deviceInfo.systemLabel}',
      )
      ..writeln(
        '${snapshot.deviceInfo.model} · ${formatDiagnosticDateTime(snapshot.generatedAt)}',
      );
    if (snapshot.recentErrors.isEmpty) text.writeln('暂无诊断记录');
    for (final entry in snapshot.recentErrors.take(5)) {
      final time = formatDiagnosticDateTime(entry.occurredAt).split(' ').last;
      final code = entry.errorCode == null ? '' : ' (${entry.errorCode})';
      final description = entry.description;
      text.writeln(
        '$time ${entry.operationLabel}$code · ${description.length > 70 ? '${description.substring(0, 70)}…' : description}',
      );
    }
    return text.toString().trimRight();
  }

  String formatReport(ProblemDiagnosticsSnapshot snapshot) {
    final StringBuffer text = StringBuffer()
      ..writeln('FocuBili 问题诊断')
      ..writeln()
      ..writeln('应用版本：${snapshot.appVersion}')
      ..writeln('BuildTime：${snapshot.buildTime}')
      ..writeln('源码提交：$appSourceRevision')
      ..writeln('系统：${snapshot.deviceInfo.systemLabel}')
      ..writeln('设备类型：${snapshot.deviceInfo.model}')
      ..writeln('生成时间：${formatDiagnosticDateTime(snapshot.generatedAt)}')
      ..writeln()
      ..writeln('提醒诊断：')
      ..writeln('待触发提醒：${snapshot.reminderDiagnostics.pendingCount}');
    for (final entry in {
      ...snapshot.environment,
      ...snapshot.deviceInfo.publicInfo,
    }.entries) {
      text.writeln('${entry.key}：${entry.value}');
    }
    if (snapshot.deviceInfo.isWindows) {
      text
        ..writeln('提醒方式：Windows Toast')
        ..writeln(
          'Toast 状态：${snapshot.reminderDiagnostics.notificationsEnabled ? '可用' : '不可用'}',
        );
    } else {
      text
        ..writeln(
          '精确闹钟权限：${snapshot.reminderDiagnostics.exactAlarmAllowed ? '已允许' : '未允许'}',
        )
        ..writeln(
          '通知状态：${snapshot.reminderDiagnostics.notificationsEnabled ? '已开启' : '未开启'}',
        )
        ..writeln(
          '后台限制：${snapshot.reminderDiagnostics.backgroundRestricted ? '受限制' : '未检测到限制'}',
        );
    }
    text
      ..writeln(
        '最近安排：${_formatOptionalDiagnosticTime(snapshot.reminderDiagnostics.lastScheduledAt)}',
      )
      ..writeln(
        '最近触发：${_formatOptionalDiagnosticTime(snapshot.reminderDiagnostics.lastTriggeredAt)}',
      );
    if (snapshot.reminderDiagnostics.events.isEmpty) {
      text.writeln('最近提醒事件：（暂无记录）');
    } else {
      text.writeln('最近提醒事件：');
      for (final ReminderDiagnosticEvent event
          in snapshot.reminderDiagnostics.events) {
        text.writeln(
          '- [${formatDiagnosticDateTime(event.occurredAt)}] ${event.type} / ${event.result}'
          '${event.mode.isEmpty ? '' : ' / ${event.mode}'}',
        );
      }
    }
    if (snapshot.webViewInfo != null) {
      text
        ..writeln()
        ..writeln(snapshot.webViewInfo!.toDiagnosticText())
        ..writeln();
    }
    text
      ..writeln()
      ..writeln('最近诊断记录：');
    if (snapshot.recentErrors.isEmpty) {
      text.writeln('（暂无记录）');
    } else {
      for (final ProblemDiagnosticEntry entry in snapshot.recentErrors) {
        text
          ..writeln()
          ..writeln('[${formatDiagnosticDateTime(entry.occurredAt)}]')
          ..writeln('分类：${entry.category}')
          ..writeln('操作：${entry.operation}');
        if (entry.errorCode != null) {
          text.writeln('错误代码：${entry.errorCode}');
        }
        text.writeln('说明：${entry.description}');
        if (entry.additionalInfo.isNotEmpty) {
          text.writeln('附加信息：');
          for (final MapEntry<String, String> item
              in entry.additionalInfo.entries) {
            text.writeln('- ${item.key}: ${item.value}');
          }
        }
      }
    }
    text
      ..writeln()
      ..writeln('隐私说明：')
      ..writeln('本诊断信息不包含登录凭据、Cookie、搜索内容、笔记正文、专注目标或完整请求地址。');
    return text.toString().trimRight();
  }

  /// 安全读取安装版本；插件不可用时使用构建版本标识。
  Future<String> _loadVersionSafely() async {
    try {
      final String version = (await _appVersionLoader()).trim();
      return version.isEmpty ? appFallbackVersion : version;
    } catch (_) {
      return appFallbackVersion;
    }
  }

  /// 安全读取跨平台系统环境；原生通道不可用时保留不含标识符的最小回退信息。
  Future<DiagnosticDeviceInfo> _loadDeviceInfoSafely() async {
    try {
      return await _deviceInfoLoader();
    } catch (_) {
      return _fallbackDeviceInfo();
    }
  }

  /// 读取有限运行环境与功能开关，不访问账号、请求地址、文件路径或用户内容。
  Future<Map<String, String>> _loadEnvironmentInfo() async {
    final capabilities = PlatformServices.current.capabilities;
    final views = PlatformDispatcher.instance.views;
    final result = <String, String>{
      '运行模式': kReleaseMode
          ? 'release'
          : kProfileMode
          ? 'profile'
          : 'debug',
      'Dart': Platform.version.split(' (').first,
      '播放后端': capabilities.playbackBackend.name,
      '字幕后端': capabilities.playerOverlayBackend.name,
      '媒体缓存后端': capabilities.mediaCacheBackend.name,
      '会话存储': capabilities.cookieStoreBackend.name,
      '本次启动布局': AppLayoutPreferencesService.activeMode.name,
      'CPU逻辑核心': '${Platform.numberOfProcessors}',
      '进程内存MiB': '${ProcessInfo.currentRss ~/ (1024 * 1024)}',
    };
    if (views.isNotEmpty) {
      final view = views.first;
      result['屏幕物理像素'] =
          '${view.physicalSize.width.round()}×${view.physicalSize.height.round()}';
      result['屏幕像素密度'] = view.devicePixelRatio.toStringAsFixed(2);
    }
    try {
      final preferences = await _preferencesLoader();
      result['WBI签名'] =
          preferences.getBool('app_behavior.wbi_signing_enabled') == true
          ? '开启'
          : '关闭';
      result['账号只读'] =
          preferences.getBool('app_behavior.account_read_only') != false
          ? '开启'
          : '关闭';
    } catch (_) {
      result['偏好读取'] = '不可用';
    }
    return Map.unmodifiable(result);
  }

  /// 安全读取原生闹钟诊断；通道不可用时返回空快照而不影响错误记录。
  Future<ReminderDiagnosticsSnapshot> _loadReminderDiagnosticsSafely() async {
    try {
      return await _reminderDiagnosticsLoader();
    } catch (_) {
      return ReminderDiagnosticsSnapshot.unavailable();
    }
  }

  /// 把可空提醒时间格式化为诊断文本；没有原生记录时显示“从未”。
  String _formatOptionalDiagnosticTime(DateTime? value) {
    return value == null ? '从未' : formatDiagnosticDateTime(value);
  }

  /// 通过专注通知通道读取原生闹钟的安排、恢复和触发状态。
  static Future<ReminderDiagnosticsSnapshot>
  _loadNativeReminderDiagnostics() async {
    final Map<Object?, Object?> values = await const FocusNotificationService()
        .getReminderDiagnostics();
    return values.isEmpty
        ? ReminderDiagnosticsSnapshot.unavailable()
        : ReminderDiagnosticsSnapshot.fromPlatformMap(values);
  }

  /// 请求原生层只清除闹钟诊断事件，仍待触发的提醒保持不变。
  static Future<void> _clearNativeReminderDiagnostics() {
    return const FocusNotificationService().clearReminderDiagnostics();
  }

  /// 将调用方传入的记录再次收敛为有限、脱敏且可安全复制的字段。
  ProblemDiagnosticEntry _sanitizeEntry(ProblemDiagnosticEntry entry) {
    final Map<String, String> additionalInfo = <String, String>{};
    for (final MapEntry<String, String> item in entry.additionalInfo.entries) {
      final String key = _sanitizeInfoKey(item.key);
      final String value = _sanitizeText(item.value, fallback: 'unknown');
      if (key.isEmpty ||
          additionalInfo.length >= PlaybackRequestDiagnostic.maximumFields) {
        continue;
      }
      additionalInfo[key] = value;
    }
    return ProblemDiagnosticEntry(
      occurredAt: entry.occurredAt,
      category: _sanitizeCategory(entry.category),
      operation: _sanitizeOperation(entry.operation),
      errorCode: entry.errorCode?.clamp(-999999, 999999).toInt(),
      description: _sanitizeText(entry.description, fallback: '未提供说明'),
      additionalInfo: Map<String, String>.unmodifiable(additionalInfo),
    );
  }

  /// 按消息与状态码识别风控、网络或播放错误，未知情况使用调用方提供的安全分类。
  String _categoryFor(String message, int? code, {required String fallback}) {
    final String normalized = message.toLowerCase();
    if (code?.abs() == 412 ||
        normalized.contains('风控') ||
        normalized.contains('risk') ||
        normalized.contains('拒绝')) {
      return 'riskControl';
    }
    if (normalized.contains('网络') ||
        normalized.contains('连接') ||
        normalized.contains('timeout') ||
        normalized.contains('socket')) {
      return 'network';
    }
    return fallback;
  }

  /// 为播放失败生成优先可读的脱敏说明，412 类风控错误使用固定说明避免带出服务端原文。
  String _descriptionForPlayback(String message, int? code, String category) {
    if (category == 'riskControl' && code?.abs() == 412) {
      return '平台暂时拒绝了本次请求。';
    }
    return _sanitizeText(message, fallback: '无法获取视频播放地址，请稍后重试。');
  }

  /// 为网络失败生成优先可读的脱敏说明，风控请求同样使用固定说明保护服务端原文。
  String _descriptionForNetwork(String message, int? code, String category) {
    if (category == 'riskControl' && code?.abs() == 412) {
      return '平台暂时拒绝了本次请求。';
    }
    return _sanitizeText(message, fallback: '网络连接失败。');
  }

  /// 从有限的 HTTP、错误码或 code 文本中提取整数状态码，不能识别时返回 null。
  int? _extractErrorCode(String message) {
    final List<RegExp> patterns = <RegExp>[
      RegExp(
        r'(?:HTTP|错误码|error\s*code|code)\s*[：:=]?\s*(-?\d{1,6})',
        caseSensitive: false,
      ),
      RegExp(r'\b(4(?:0[0-9]|1[0-9]|2[0-9]|3[0-9]|4[0-9]|5[0-9]|9[0-9]))\b'),
    ];
    for (final RegExp pattern in patterns) {
      final RegExpMatch? match = pattern.firstMatch(message);
      final int? value = int.tryParse(match?.group(1) ?? '');
      if (value != null) {
        return value.clamp(-999999, 999999).toInt();
      }
    }
    return null;
  }

  /// 把固定操作名限制为英文小写、数字和下划线，避免把动态用户输入写进诊断文本。
  String _sanitizeOperation(String value) {
    final String normalized = value
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9_]'), '_')
        .replaceAll(RegExp(r'_+'), '_');
    return normalized.isEmpty
        ? 'unknown_operation'
        : normalized.substring(0, normalized.length.clamp(0, 48).toInt());
  }

  /// 将错误分类限制在 MVP 支持的固定枚举，未知文本统一作为 other 输出。
  String _sanitizeCategory(String value) {
    return switch (value.trim()) {
      'riskControl' => 'riskControl',
      'network' => 'network',
      'selfCheck' => 'selfCheck',
      'playback' => 'playback',
      'playbackRequest' => 'playbackRequest',
      'videoMetadataRequest' => 'videoMetadataRequest',
      'app' => 'app',
      _ => 'other',
    };
  }

  /// 将附加信息键限制为简短英文标识，避免动态文本或隐私字段进入复制内容。
  String _sanitizeInfoKey(String value) {
    final String normalized = value
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9_]'), '_')
        .replaceAll(RegExp(r'_+'), '_');
    return normalized.isEmpty
        ? ''
        : normalized.substring(0, normalized.length.clamp(0, 40).toInt());
  }

  /// 将异常类型限制为 Dart 类名可用字符，防止调用方误把异常正文或用户内容写进诊断记录。
  String _sanitizeErrorType(String value) {
    final String normalized = value.trim().replaceAll(
      RegExp(r'[^A-Za-z0-9_.$]'),
      '',
    );
    return normalized.substring(0, normalized.length.clamp(0, 80).toInt());
  }

  /// 清除 URL、常见凭据片段、连续空白和过长文本，保证诊断说明不会携带敏感资料。
  String _sanitizeText(String value, {required String fallback}) {
    String normalized = value
        .replaceAll(RegExp(r'https?://\S+', caseSensitive: false), '[已隐藏地址]')
        .replaceAll(
          RegExp(
            r'(cookie|sessdata|bili_jct|access[_-]?token)\s*[:=]\s*[^\s;,]+',
            caseSensitive: false,
          ),
          r'$1=[已隐藏]',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (normalized.isEmpty) {
      return fallback;
    }
    if (normalized.length > 220) {
      normalized = '${normalized.substring(0, 219)}…';
    }
    return normalized;
  }

  /// 通过 package_info_plus 读取真实安装版本；构建号存在时组合为“版本+构建号”。
  static Future<String> _loadInstalledAppVersion() async {
    final PackageInfo packageInfo = await PackageInfo.fromPlatform();
    final String version = packageInfo.version.trim();
    final String buildNumber = packageInfo.buildNumber.trim();
    if (version.isEmpty) {
      return '';
    }
    return buildNumber.isEmpty ? version : '$version+$buildNumber';
  }

  /// Android 读取现有设备状态通道，Windows 直接读取不含主机名的公开系统版本。
  static Future<DiagnosticDeviceInfo> _loadNativeDeviceInfo() async {
    if (AppPlatformDetector.current != AppPlatform.android) {
      return _fallbackDeviceInfo();
    }
    try {
      final Object? result = await _deviceChannel.invokeMethod<Object?>(
        'getDiagnosticDeviceInfo',
      );
      if (result is Map) {
        return DiagnosticDeviceInfo.fromPlatformMap(
          Map<Object?, Object?>.from(result),
        );
      }
    } on MissingPluginException {
      // 组件测试没有 Android 原生实现时使用公开的最小回退信息。
    } on PlatformException {
      // 原生调用失败时不影响设置页，改为显示未知环境字段。
    }
    return _fallbackDeviceInfo();
  }

  /// 创建没有设备唯一标识符和主机名的环境回退值，供 Windows 或原生通道失败时展示。
  static DiagnosticDeviceInfo _fallbackDeviceInfo() {
    final AppPlatform platform = AppPlatformDetector.current;
    final String rawSystemVersion = AppPlatformDetector.operatingSystemVersion
        .replaceAll(RegExp(r'[\r\n]+'), ' ')
        .trim();
    if (platform == AppPlatform.windows) {
      return DiagnosticDeviceInfo(
        platformName: 'Windows',
        systemVersion: rawSystemVersion.isEmpty
            ? '版本未知'
            : _limitPublicSystemVersion(rawSystemVersion),
        apiLevel: null,
        model: 'Windows PC',
      );
    }
    final RegExpMatch? releaseMatch = RegExp(
      r'(\d+(?:\.\d+)*)',
    ).firstMatch(rawSystemVersion);
    return DiagnosticDeviceInfo(
      platformName: platform.displayName,
      systemVersion: platform == AppPlatform.android
          ? releaseMatch?.group(1) ?? '版本未知'
          : rawSystemVersion.isEmpty
          ? '版本未知'
          : _limitPublicSystemVersion(rawSystemVersion),
      apiLevel: null,
      model: switch (platform) {
        AppPlatform.android => '未知设备',
        AppPlatform.ios => 'iOS 设备',
        AppPlatform.macos => 'Mac',
        AppPlatform.linux => 'Linux 设备',
        AppPlatform.windows => 'Windows PC',
        AppPlatform.unsupported => '未知设备类型',
      },
    );
  }

  /// 限制公开系统版本长度，避免异常平台字符串污染诊断文本或意外带入换行。
  static String _limitPublicSystemVersion(String value) {
    return value.length <= 120 ? value : '${value.substring(0, 119)}…';
  }
}

/// 将本机时间格式化为诊断页面和复制文本统一使用的“年月日 时:分:秒”格式。
String formatDiagnosticDateTime(DateTime value) {
  final DateTime local = value.toLocal();
  return '${local.year.toString().padLeft(4, '0')}-'
      '${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')} '
      '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}:'
      '${local.second.toString().padLeft(2, '0')}';
}
