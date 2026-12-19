import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 允许测试用内存版 SharedPreferences 替代真实设备存储。
typedef WorkspaceLayoutPreferencesLoader = Future<SharedPreferences> Function();

/// 桌面工作台的尺寸偏好。
///
/// 这些值只影响「右栏多宽、封面多大、条目多松」这类纯观感参数，
/// 不参与任何业务计算，因此统一保存成一个不可变快照交给界面读取。
@immutable
class WorkspaceLayoutPreferences {
  /// 创建一份尺寸偏好；构造时会自动把越界值收回到可用区间。
  const WorkspaceLayoutPreferences({
    this.railWidth = defaultRailWidth,
    this.railCoverWidth = defaultRailCoverWidth,
    this.railRowGap = defaultRailRowGap,
    this.continueCoverWidth = defaultContinueCoverWidth,
  });

  /// 右栏默认宽度：比旧版 300 宽 80，标题能稳定排成两行。
  static const double defaultRailWidth = 380;

  /// 右栏条目封面默认宽度。
  static const double defaultRailCoverWidth = 112;

  /// 右栏条目之间的默认间距。
  static const double defaultRailRowGap = 4;

  /// 「继续学习」卡封面默认宽度。
  static const double defaultContinueCoverWidth = 176;

  /// 右栏宽度可选范围：再窄标题会挤成三行，再宽会压掉中栏正文。
  static const double minRailWidth = 320;
  static const double maxRailWidth = 520;

  /// 右栏封面宽度可选范围。
  static const double minRailCoverWidth = 72;
  static const double maxRailCoverWidth = 168;

  /// 条目间距可选范围。
  static const double minRailRowGap = 0;
  static const double maxRailRowGap = 14;

  /// 「继续学习」封面可选范围。
  static const double minContinueCoverWidth = 132;
  static const double maxContinueCoverWidth = 320;

  final double railWidth;
  final double railCoverWidth;
  final double railRowGap;
  final double continueCoverWidth;

  /// 三栏布局的启用阈值随右栏宽度一起移动。
  ///
  /// 固定 1040 在右栏调到 480 时会把中栏压到 500 以下，
  /// 所以阈值改成「中栏至少 620 + 导航 + 右栏」。
  double get threePaneThreshold =>
      76 + railWidth + 620 > 1040 ? 76 + railWidth + 620 : 1040;

  /// 返回一份替换了部分字段的新偏好，字段值会被收进合法区间。
  WorkspaceLayoutPreferences copyWith({
    double? railWidth,
    double? railCoverWidth,
    double? railRowGap,
    double? continueCoverWidth,
  }) {
    return WorkspaceLayoutPreferences(
      railWidth: (railWidth ?? this.railWidth).clamp(
        minRailWidth,
        maxRailWidth,
      ),
      railCoverWidth: (railCoverWidth ?? this.railCoverWidth).clamp(
        minRailCoverWidth,
        maxRailCoverWidth,
      ),
      railRowGap: (railRowGap ?? this.railRowGap).clamp(
        minRailRowGap,
        maxRailRowGap,
      ),
      continueCoverWidth: (continueCoverWidth ?? this.continueCoverWidth).clamp(
        minContinueCoverWidth,
        maxContinueCoverWidth,
      ),
    );
  }

  /// 判断两份偏好是否等价，避免无意义的界面重建。
  @override
  bool operator ==(Object other) {
    return other is WorkspaceLayoutPreferences &&
        other.railWidth == railWidth &&
        other.railCoverWidth == railCoverWidth &&
        other.railRowGap == railRowGap &&
        other.continueCoverWidth == continueCoverWidth;
  }

  /// 与 [==] 保持一致，让偏好可以安全地放进集合。
  @override
  int get hashCode =>
      Object.hash(railWidth, railCoverWidth, railRowGap, continueCoverWidth);
}

/// 保存桌面工作台的尺寸偏好，不上传、不联网。
class WorkspaceLayoutService {
  /// 创建布局偏好服务；生产环境默认使用 SharedPreferences。
  const WorkspaceLayoutService({
    WorkspaceLayoutPreferencesLoader? preferencesLoader,
  }) : _preferencesLoader = preferencesLoader;

  static const String _railWidthKey = 'layout.rail_width';
  static const String _railCoverWidthKey = 'layout.rail_cover_width';
  static const String _railRowGapKey = 'layout.rail_row_gap';
  static const String _continueCoverWidthKey = 'layout.continue_cover_width';
  final WorkspaceLayoutPreferencesLoader? _preferencesLoader;

  /// 读取本机尺寸偏好；缺失或损坏的项各自回到默认值。
  Future<WorkspaceLayoutPreferences> load() async {
    final SharedPreferences preferences = await _loadPreferences();
    return const WorkspaceLayoutPreferences().copyWith(
      railWidth: _readDouble(
        preferences,
        _railWidthKey,
        WorkspaceLayoutPreferences.defaultRailWidth,
      ),
      railCoverWidth: _readDouble(
        preferences,
        _railCoverWidthKey,
        WorkspaceLayoutPreferences.defaultRailCoverWidth,
      ),
      railRowGap: _readDouble(
        preferences,
        _railRowGapKey,
        WorkspaceLayoutPreferences.defaultRailRowGap,
      ),
      continueCoverWidth: _readDouble(
        preferences,
        _continueCoverWidthKey,
        WorkspaceLayoutPreferences.defaultContinueCoverWidth,
      ),
    );
  }

  /// 保存一份完整的尺寸偏好；任一写入失败都视为保存失败。
  Future<void> save(WorkspaceLayoutPreferences value) async {
    final SharedPreferences preferences = await _loadPreferences();
    final List<bool> results = <bool>[
      await preferences.setDouble(_railWidthKey, value.railWidth),
      await preferences.setDouble(_railCoverWidthKey, value.railCoverWidth),
      await preferences.setDouble(_railRowGapKey, value.railRowGap),
      await preferences.setDouble(
        _continueCoverWidthKey,
        value.continueCoverWidth,
      ),
    ];
    if (results.any((bool saved) => !saved)) {
      throw StateError('无法保存界面尺寸');
    }
  }

  /// 读取一个可选尺寸；类型异常或数值无效时使用默认值。
  double _readDouble(
    SharedPreferences preferences,
    String key,
    double fallback,
  ) {
    final Object? value = preferences.get(key);
    if (value is double && value.isFinite) {
      return value;
    }
    if (value is int) {
      return value.toDouble();
    }
    return fallback;
  }

  /// 获取可用的本地偏好实例，测试注入优先于真实设备插件。
  Future<SharedPreferences> _loadPreferences() {
    return _preferencesLoader?.call() ?? SharedPreferences.getInstance();
  }
}
