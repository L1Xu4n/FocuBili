import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/layout/adaptive_page_frame.dart';
import '../../core/router/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/v7_palette.dart';
import '../../core/widgets/settings_icon_slot.dart';
import '../../core/widgets/v7_surface.dart';
import '../../models/playback_preferences.dart';
import '../../services/app_behavior_preferences_service.dart';
import '../../services/app_icon_service.dart';
import '../../services/playback_preferences_service.dart';
import '../../services/app_layout_preferences_service.dart';
import '../../services/app_update_service.dart';
import '../../services/focus_notification_service.dart';
import '../../services/focus_preferences_service.dart';
import '../../services/learning_list_service.dart';
import '../../services/visual_preferences_service.dart';
import '../../services/windows_clipboard_link_service.dart';
import '../../platform/app_platform.dart';
import '../../platform/platform_capabilities.dart';
import 'app_theme_mode_controller.dart';
import 'app_text_size_page.dart';
import 'http_user_agent_settings_page.dart';
import 'playback_speeds_dialog.dart';
import 'double_tap_regions_page.dart';
import 'fullscreen_settings_preview.dart';
import 'content_blocklist_page.dart';
import 'player_control_size_page.dart';
import 'settings_search_section.dart';
import 'unified_export_page.dart';
import 'data_transfer_page.dart';
import 'desktop_layout_page.dart';
import 'video_tag_setting.dart';

/// 可选择的主题强调色预设，供设置页以色块形式展示。
const List<(String, int)> _themeColorOptions = <(String, int)>[
  ('焦点蓝', 0xFF1677FF),
  ('国庆红', AppTheme.nationalDayRedValue),
  ('B站粉', 0xFFFB7299),
  ('玫红', 0xFFC2188B),
  ('珊瑚橙', 0xFFFF7043),
  ('翠绿', 0xFF00A870),
  ('湖蓝', 0xFF00B8D4),
  ('薰衣草紫', 0xFF7C4DFF),
];

/// 标识个性化设置当前显示首页还是某个二级分类页面。
enum _SettingsLevel {
  overview,
  accountAndPrivacy,
  playbackAndFocus,
  appearanceAndApplication,
}

/// 展示焦点哔哩的个性化选项，并把播放器手势偏好保存在当前设备。
class PersonalizationSettingsPage extends StatefulWidget {
  /// 创建个性化设置页；测试可注入内存服务替代真实设备存储。
  const PersonalizationSettingsPage({
    super.key,
    this.preferencesService = const PlaybackPreferencesService(),
    this.focusPreferencesService,
    this.focusNotificationService = const FocusNotificationService(),
    this.windowsClipboardPreferencesService,
    this.behaviorPreferencesService,
    this.visualPreferencesService,
    this.learningListService,
    this.appPlatform,
    this.showLayoutSettings = false,
  });

  final PlaybackPreferencesService preferencesService;
  final FocusPreferencesService? focusPreferencesService;
  final FocusNotificationService focusNotificationService;
  final WindowsClipboardLinkPreferencesService?
  windowsClipboardPreferencesService;
  final AppBehaviorPreferencesService? behaviorPreferencesService;
  final VisualPreferencesService? visualPreferencesService;
  final LearningListService? learningListService;
  final AppPlatform? appPlatform;
  final bool showLayoutSettings;

  /// 创建负责加载和保存设置的页面状态。
  @override
  State<PersonalizationSettingsPage> createState() =>
      _PersonalizationSettingsPageState();
}

/// 管理播放器偏好加载状态，并在用户切换开关时立即持久化。
class _PersonalizationSettingsPageState
    extends State<PersonalizationSettingsPage>
    with WidgetsBindingObserver {
  PlaybackPreferences _preferences = const PlaybackPreferences();
  FocusPreferences _focusPreferences = const FocusPreferences();
  bool _loading = true;
  AppLayoutMode _layoutMode = AppLayoutMode.adaptive;
  final _layoutService = const AppLayoutPreferencesService();
  bool _saving = false;
  bool _savingDoNotDisturb = false;
  bool _savingPauseGrace = false;
  bool _hasDoNotDisturbAccess = false;
  bool _savingUpdatePreference = false;
  bool _windowsClipboardDetectionEnabled = false;
  bool _savingWindowsClipboardPreference = false;
  bool _accountReadOnly = true;
  final _lineMenuKey =
      GlobalKey<PopupMenuButtonState<PlaybackLinePreference>>();
  final _playbackSourceMenuKey = GlobalKey<PopupMenuButtonState<bool>>();
  final _codecMenuKey =
      GlobalKey<PopupMenuButtonState<PlaybackCodecPreference>>();
  bool _searchHistoryEnabled = true;
  bool _watchHistoryEnabled = true;
  bool _wbiSigningEnabled = false;
  bool _noteMarkdownEnabled = false;
  int _learningCompletedRetentionDays =
      AppBehaviorPreferencesService.defaultLearningCompletedRetentionDays;
  final TextEditingController _settingsSearch = TextEditingController();
  bool _savingBehaviorPreference = false;
  _SettingsLevel _settingsLevel = _SettingsLevel.overview;
  late final AppUpdateController _fallbackUpdateController;
  late final AppThemeModeController _fallbackThemeModeController;
  VisualPreferencesController? _fallbackVisualController;
  late VisualPreferencesController _visualController;
  late final FocusPreferencesService _focusPreferencesService;
  late final WindowsClipboardLinkPreferencesService
  _windowsClipboardPreferencesService;
  late final AppBehaviorPreferencesService _behaviorPreferencesService;

  /// 判断页面是否明确运行在 Windows，测试可通过构造参数稳定覆盖。
  bool get _isWindows =>
      (widget.appPlatform ?? AppPlatformDetector.current) ==
      AppPlatform.windows;

  /// 判断当前平台是否支持前台剪贴板链接检测。
  bool get _supportsClipboardDetection {
    final AppPlatform platform =
        widget.appPlatform ?? AppPlatformDetector.current;
    return platform.isDesktop || platform.isMobile;
  }

  /// Prefer the live app preferences and create a local controller for standalone settings.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visualController =
        VisualPreferencesScope.maybeOf(context) ??
        (_fallbackVisualController ??= VisualPreferencesController(
          service: widget.visualPreferencesService,
        )..addListener(_handleFallbackVisualChanged));
    unawaited(_visualController.initialize());
  }

  /// Refresh the standalone page after its visual preferences load or save.
  void _handleFallbackVisualChanged() {
    if (mounted) setState(() {});
  }

  /// 页面创建后读取设备里已经保存的播放器偏好。
  /// 当前自定义应用图标路径（null = 默认图标）。
  final ValueNotifier<String?> _customIconPath = ValueNotifier<String?>(null);

  @override
  void initState() {
    super.initState();
    // 读取已保存的自定义图标，避免把「自定义」误显示成「默认」。
    unawaited(() async {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? saved = prefs.getString(AppIconService.iconPathKey);
      if (saved != null && saved.isNotEmpty && await File(saved).exists()) {
        _customIconPath.value = saved;
      }
    }());
    if (widget.showLayoutSettings) {
      _settingsLevel = _SettingsLevel.appearanceAndApplication;
    }
    WidgetsBinding.instance.addObserver(this);
    _focusPreferencesService =
        widget.focusPreferencesService ?? FocusPreferencesService();
    _windowsClipboardPreferencesService =
        widget.windowsClipboardPreferencesService ??
        WindowsClipboardLinkPreferencesService();
    _behaviorPreferencesService =
        widget.behaviorPreferencesService ?? AppBehaviorPreferencesService();
    AppBehaviorPreferencesService.changes.addListener(
      _refreshLearningCompletedRetention,
    );
    _fallbackUpdateController = AppUpdateController()
      ..addListener(_handleFallbackUpdateChanged);
    _fallbackThemeModeController = AppThemeModeController()
      ..addListener(_handleFallbackThemeModeChanged);
    unawaited(_fallbackThemeModeController.initialize());
    _loadPreferences();
  }

  /// 独立组件没有根更新作用域时，也能刷新开关和检查结果。
  void _handleFallbackUpdateChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  /// 独立组件没有根主题作用域时，也能让模式按钮随保存结果刷新。
  void _handleFallbackThemeModeChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  /// 从本地读取配置；读取失败时保留安全默认值，设置页仍可继续使用。
  Future<void> _loadPreferences() async {
    try {
      final layoutMode = await _layoutService.load();
      final PlaybackPreferences preferences = await widget.preferencesService
          .load();
      final FocusPreferences focusPreferences = await _focusPreferencesService
          .load();
      final bool windowsClipboardDetectionEnabled =
          await _windowsClipboardPreferencesService.loadEnabled();
      final bool accountReadOnly = await _behaviorPreferencesService
          .loadAccountReadOnly();
      final bool searchHistoryEnabled = await _behaviorPreferencesService
          .loadSearchHistoryEnabled();
      final bool watchHistoryEnabled = await _behaviorPreferencesService
          .loadWatchHistoryEnabled();
      final bool wbiSigningEnabled = await _behaviorPreferencesService
          .loadWbiSigningEnabled();
      final bool noteMarkdownEnabled = await _behaviorPreferencesService
          .loadNoteMarkdownEnabled();
      final bool hasDoNotDisturbAccess =
          widget.focusNotificationService.supportsDoNotDisturb
          ? await widget.focusNotificationService.hasDoNotDisturbAccess()
          : false;
      final retentionDays = await _behaviorPreferencesService
          .loadLearningCompletedRetentionDays();
      if (!mounted) {
        return;
      }
      setState(() {
        _preferences = preferences;
        _layoutMode = layoutMode;
        _focusPreferences = focusPreferences;
        _windowsClipboardDetectionEnabled = windowsClipboardDetectionEnabled;
        _accountReadOnly = accountReadOnly;
        _searchHistoryEnabled = searchHistoryEnabled;
        _watchHistoryEnabled = watchHistoryEnabled;
        _wbiSigningEnabled = wbiSigningEnabled;
        _noteMarkdownEnabled = noteMarkdownEnabled;
        _learningCompletedRetentionDays = retentionDays;
        _hasDoNotDisturbAccess = hasDoNotDisturbAccess;
        _loading = false;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  /// 保存账号只读开关；关闭后账号互动服务才允许提交写请求。
  Future<void> _setAccountReadOnly(bool enabled) async {
    await _saveBehaviorPreference(
      enabled: enabled,
      previous: _accountReadOnly,
      applyValue: (bool value) => _accountReadOnly = value,
      saveValue: _behaviorPreferencesService.saveAccountReadOnly,
      failureMessage: '账号只读设置保存失败，请稍后重试。',
    );
  }

  /// 保存搜索记录开关；关闭后保留已有记录但不再新增。
  Future<void> _setSearchHistoryEnabled(bool enabled) async {
    await _saveBehaviorPreference(
      enabled: enabled,
      previous: _searchHistoryEnabled,
      applyValue: (bool value) => _searchHistoryEnabled = value,
      saveValue: _behaviorPreferencesService.saveSearchHistoryEnabled,
      failureMessage: '搜索记录设置保存失败，请稍后重试。',
    );
  }

  /// 保存观看记录开关；关闭后保留已有记录但不再新增。
  Future<void> _setWatchHistoryEnabled(bool enabled) async {
    await _saveBehaviorPreference(
      enabled: enabled,
      previous: _watchHistoryEnabled,
      applyValue: (bool value) => _watchHistoryEnabled = value,
      saveValue: _behaviorPreferencesService.saveWatchHistoryEnabled,
      failureMessage: '观看记录设置保存失败，请稍后重试。',
    );
  }

  /// 统一执行行为开关的乐观更新、持久化和失败回滚。
  Future<void> _saveBehaviorPreference({
    required bool enabled,
    required bool previous,
    required ValueChanged<bool> applyValue,
    required Future<bool> Function(bool enabled) saveValue,
    required String failureMessage,
  }) async {
    if (_savingBehaviorPreference) {
      return;
    }
    setState(() {
      applyValue(enabled);
      _savingBehaviorPreference = true;
    });
    try {
      if (!await saveValue(enabled)) {
        throw StateError('无法保存应用行为偏好');
      }
    } catch (_) {
      if (mounted) {
        setState(() => applyValue(previous));
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(failureMessage)));
      }
    } finally {
      if (mounted) {
        setState(() => _savingBehaviorPreference = false);
      }
    }
  }

  /// 保存 WBI 选择；后续打开、重试和清晰度请求使用已保存的模式。
  Future<void> _setWbiSigningEnabled(bool enabled) => _saveBehaviorPreference(
    enabled: enabled,
    previous: _wbiSigningEnabled,
    applyValue: (bool value) => _wbiSigningEnabled = value,
    saveValue: _behaviorPreferencesService.saveWbiSigningEnabled,
    failureMessage: 'WBI 签名设置保存失败，请稍后重试。',
  );

  /// 保存笔记 Markdown 开关，继续使用真实的默认纯文本设置。
  Future<void> _setNoteMarkdownEnabled(bool enabled) => _saveBehaviorPreference(
    enabled: enabled,
    previous: _noteMarkdownEnabled,
    applyValue: (bool value) => _noteMarkdownEnabled = value,
    saveValue: _behaviorPreferencesService.saveNoteMarkdownEnabled,
    failureMessage: '笔记 Markdown 设置保存失败，请稍后重试。',
  );

  /// 在设置导入或重置后同步自动清理天数。
  Future<void> _refreshLearningCompletedRetention() async {
    final days = await _behaviorPreferencesService
        .loadLearningCompletedRetentionDays();
    if (mounted) setState(() => _learningCompletedRetentionDays = days);
  }

  /// 保存用户选中的保留时间，启用自动清理时立即检查已有任务。
  Future<void> _chooseLearningCompletedRetention() async {
    final days = await showDialog<int>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('学习清单已完成自动清理'),
        children: [
          for (final days
              in AppBehaviorPreferencesService
                  .learningCompletedRetentionDayOptions)
            SimpleDialogOption(
              key: Key('learning-completed-retention-option-$days'),
              onPressed: () => Navigator.pop(dialogContext, days),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      AppBehaviorPreferencesService.learningCompletedRetentionLabel(
                        days,
                      ),
                    ),
                  ),
                  if (days == _learningCompletedRetentionDays)
                    const Icon(Icons.check),
                ],
              ),
            ),
        ],
      ),
    );
    if (!mounted || days == null || _savingBehaviorPreference) return;
    setState(() => _savingBehaviorPreference = true);
    try {
      await _behaviorPreferencesService.saveLearningCompletedRetentionDays(
        days,
      );
      if (mounted) setState(() => _learningCompletedRetentionDays = days);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('自动清理设置保存失败，请稍后重试。')));
      }
      return;
    } finally {
      if (mounted) setState(() => _savingBehaviorPreference = false);
    }
    if (days > 0) {
      try {
        await (widget.learningListService ??
                LearningListService(
                  behaviorPreferencesService: _behaviorPreferencesService,
                ))
            .cleanupExpiredCompletedEntries();
      } catch (_) {
        // 清理失败时保留已保存的设置，下次读取清单时再试。
      }
    }
  }

  /// 保存前台剪贴板检测开关；失败时恢复原值并显示说明。
  Future<void> _setWindowsClipboardDetectionEnabled(bool enabled) async {
    if (_savingWindowsClipboardPreference) {
      return;
    }
    final bool previous = _windowsClipboardDetectionEnabled;
    setState(() {
      _windowsClipboardDetectionEnabled = enabled;
      _savingWindowsClipboardPreference = true;
    });
    try {
      final bool saved = await _windowsClipboardPreferencesService.saveEnabled(
        enabled,
      );
      if (!saved) {
        throw StateError('无法保存剪贴板开关');
      }
    } catch (_) {
      if (mounted) {
        setState(() => _windowsClipboardDetectionEnabled = previous);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('剪贴板检测设置保存失败，请稍后重试。')));
      }
    } finally {
      if (mounted) {
        setState(() => _savingWindowsClipboardPreference = false);
      }
    }
  }

  /// 从系统设置返回页面时重新读取勿扰特殊访问权限，让开关说明立即反映结果。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshDoNotDisturbAccess());
    }
  }

  /// 查询当前勿扰权限并刷新副标题；查询失败时按未授权处理。
  Future<void> _refreshDoNotDisturbAccess() async {
    if (!widget.focusNotificationService.supportsDoNotDisturb) {
      return;
    }
    final bool permitted = await widget.focusNotificationService
        .hasDoNotDisturbAccess();
    if (mounted) {
      setState(() => _hasDoNotDisturbAccess = permitted);
    }
  }

  /// 保存专注勿扰开关；首次开启或权限被撤销时解释用途并打开系统特殊访问页。
  Future<void> _setDoNotDisturbEnabled(bool enabled) async {
    if (_savingDoNotDisturb) {
      return;
    }
    final previous = _focusPreferences.enableDoNotDisturb;
    setState(() {
      _focusPreferences = _focusPreferences.copyWith(
        enableDoNotDisturb: enabled,
      );
      _savingDoNotDisturb = true;
    });
    try {
      final bool saved = await _focusPreferencesService.saveDoNotDisturbEnabled(
        enabled,
      );
      if (!saved) {
        throw StateError('无法保存勿扰模式开关');
      }
      if (!enabled) {
        await widget.focusNotificationService.setFocusDoNotDisturb(false);
        return;
      }
      if (_isWindows) {
        if (!mounted) {
          return;
        }
        final bool? openSettings = await showDialog<bool>(
          context: context,
          builder: (BuildContext dialogContext) => AlertDialog(
            title: const Text('Windows 系统专注需要手动启动'),
            content: const Text(
              'Windows 限制第三方应用自动开启系统专注。开启后，每次开始专注会提醒你前往 Windows“时钟”手动启动。',
            ),
            actions: <Widget>[
              TextButton(
                // 仅保存提醒开关，不离开当前个性化设置页。
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('知道了'),
              ),
              FilledButton(
                // 打开微软公开的勿扰设置入口，方便用户完成手动配置。
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('打开勿扰设置'),
              ),
            ],
          ),
        );
        if (openSettings == true) {
          await widget.focusNotificationService.openDoNotDisturbSettings();
        }
        return;
      }
      final bool permitted = await widget.focusNotificationService
          .hasDoNotDisturbAccess();
      if (!mounted) {
        return;
      }
      setState(() => _hasDoNotDisturbAccess = permitted);
      if (permitted) {
        return;
      }
      final bool? openSettings = await showDialog<bool>(
        context: context,
        builder: (BuildContext dialogContext) => AlertDialog(
          title: const Text('允许控制勿扰模式'),
          content: const Text('首次使用需授予勿扰模式访问权限。专注播放时自动开启勿扰，暂停或结束时恢复。'),
          actions: <Widget>[
            TextButton(
              // 稍后设置函数保留开关；每次开始专注仍会重新检查并提醒。
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('稍后设置'),
            ),
            FilledButton(
              // 打开设置函数进入 Android 特殊访问页面，由用户亲自授权。
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('打开系统设置'),
            ),
          ],
        ),
      );
      if (openSettings == true) {
        await widget.focusNotificationService.openDoNotDisturbSettings();
      }
    } on Object {
      if (mounted) {
        setState(() {
          _focusPreferences = _focusPreferences.copyWith(
            enableDoNotDisturb: previous,
          );
        });
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('勿扰模式设置保存失败，请稍后重试。')));
      }
    } finally {
      if (mounted) {
        setState(() => _savingDoNotDisturb = false);
      }
    }
  }

  /// Saves only the pause buffer, so a parallel do-not-disturb change stays intact.
  Future<void> _setPauseGraceMinutes(int minutes) async {
    final previous = _focusPreferences.pauseGraceMinutes;
    if (_savingPauseGrace || minutes == previous) return;
    setState(() {
      _savingPauseGrace = true;
      _focusPreferences = _focusPreferences.copyWith(
        pauseGraceMinutes: minutes,
      );
    });
    try {
      if (!await _focusPreferencesService.savePauseGraceMinutes(minutes)) {
        throw StateError('无法保存暂停思考缓冲');
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _focusPreferences = _focusPreferences.copyWith(
          pauseGraceMinutes: previous,
        );
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('暂停思考缓冲保存失败，请重试。')));
    } finally {
      if (mounted) setState(() => _savingPauseGrace = false);
    }
  }

  /// 保存双击行为；关闭后播放器任意区域双击都只切换播放或暂停。
  Future<void> _setDoubleTapSeekEnabled(bool enabled) async {
    if (_saving) {
      return;
    }
    final PlaybackPreferences previous = _preferences;
    setState(() {
      _preferences = _preferences.copyWith(enableDoubleTapSeek: enabled);
      _saving = true;
    });
    try {
      await widget.preferencesService.saveDoubleTapSeekEnabled(enabled);
    } catch (_) {
      if (mounted) {
        setState(() => _preferences = previous);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('设置保存失败，请稍后重试。')));
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  /// 打开真实大小的沉浸式控制栏预览，保存后更新设置摘要。
  Future<void> _editPlayerControlSize() async {
    final scale = await showPlayerControlSizeEditor(
      context: context,
      scale: _preferences.controlScale,
      service: widget.preferencesService,
      platform: widget.appPlatform ?? AppPlatformDetector.current,
    );
    if (mounted && scale != null) {
      setState(() => _preferences = _preferences.copyWith(controlScale: scale));
    }
  }

  /// 全屏编辑双击区域，保存成功后更新设置摘要。
  Future<void> _editDoubleTapRegions() async {
    final regions = await showFullscreenSettingsPreview<DoubleTapRegions>(
      context: context,
      platform: widget.appPlatform ?? AppPlatformDetector.current,
      theme: AppTheme.dark(
        seedColor:
            (AppThemeModeScope.maybeOf(context) ?? _fallbackThemeModeController)
                .seedColor,
      ),
      builder: (_) => DoubleTapRegionsPage(
        regions: _preferences.doubleTapRegions,
        service: widget.preferencesService,
      ),
    );
    if (mounted && regions != null) {
      setState(
        () => _preferences = _preferences.copyWith(doubleTapRegions: regions),
      );
    }
  }

  /// 保存播放暂停反馈开关，失败时恢复最近成功的配置。
  Future<void> _setPlaybackActionAnimation(bool enabled) async {
    if (_saving) return;
    final previous = _preferences;
    setState(() {
      _preferences = _preferences.copyWith(
        showPlaybackActionAnimation: enabled,
      );
      _saving = true;
    });
    try {
      await widget.preferencesService.savePlaybackActionAnimation(enabled);
    } catch (_) {
      if (mounted) {
        setState(() => _preferences = previous);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('动画设置保存失败，请重试。')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 立即保存笔记旗标显示设置，存储失败时恢复之前的开关状态。
  Future<void> _setShowNoteTimeMarkers(bool enabled) async {
    if (_saving) return;
    final previous = _preferences;
    setState(() {
      _preferences = _preferences.copyWith(showNoteTimeMarkers: enabled);
      _saving = true;
    });
    try {
      await widget.preferencesService.saveShowNoteTimeMarkers(enabled);
    } catch (_) {
      if (mounted) {
        setState(() => _preferences = previous);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('设置保存失败，请重试。')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 立即保存进入播放页时默认开启听视频的开关，存储失败时恢复之前的开关状态。
  Future<void> _setDefaultAudioOnly(bool enabled) async {
    if (_saving) return;
    final previous = _preferences;
    setState(() {
      _preferences = _preferences.copyWith(defaultAudioOnly: enabled);
      _saving = true;
    });
    try {
      await widget.preferencesService.saveDefaultAudioOnly(enabled);
    } catch (_) {
      if (mounted) {
        setState(() => _preferences = previous);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('听视频设置保存失败，请重试。')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Lets the user choose a subtitle priority and saves the selected strategy.
  Future<void> _editSubtitlePriority() async {
    final priority = await _chooseSetting(
      title: '字幕优先级',
      choices: SubtitlePriority.values,
      selected: _preferences.subtitlePriority,
      labelFor: (choice) => choice.label,
    );
    if (priority == null || priority == _preferences.subtitlePriority) return;
    await _saveSubtitlePlaybackPreference(subtitlePriority: priority);
  }

  /// Persists a subtitle setting and publishes the confirmed state to the page.
  Future<void> _saveSubtitlePlaybackPreference({
    bool? autoEnableSubtitles,
    SubtitlePriority? subtitlePriority,
  }) async {
    if (!mounted || _saving) return;
    setState(() => _saving = true);
    try {
      if (autoEnableSubtitles != null) {
        await widget.preferencesService.saveAutoEnableSubtitles(
          autoEnableSubtitles,
        );
      }
      if (subtitlePriority != null) {
        await widget.preferencesService.saveSubtitlePriority(subtitlePriority);
      }
      if (!mounted) return;
      setState(() {
        _preferences = _preferences.copyWith(
          autoEnableSubtitles: autoEnableSubtitles,
          subtitlePriority: subtitlePriority,
        );
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('字幕设置保存失败，请重试。')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Saves each add/delete immediately; closing the editor needs no confirmation.
  Future<void> _editPlaybackSpeeds() async {
    await showDialog<void>(
      context: context,
      builder: (context) => PlaybackSpeedsDialog(
        speeds: _preferences.playbackSpeeds,
        onChanged: (speeds) async {
          await widget.preferencesService.savePlaybackSpeeds(speeds);
          if (mounted) {
            setState(
              () =>
                  _preferences = _preferences.copyWith(playbackSpeeds: speeds),
            );
          }
        },
      ),
    );
  }

  /// 选择长按倍速，保存失败保留旧配置并提示，松手后的播放速度不受影响。
  Future<void> _editLongPressPlaybackSpeed() async {
    var value = _preferences.longPressPlaybackSpeed.toString();
    final speed = await showDialog<double>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, updateDialog) {
          final parsed = double.tryParse(value.trim());
          final valid =
              parsed != null &&
              parsed.isFinite &&
              parsed ==
                  PlaybackPreferences.normalizeLongPressPlaybackSpeed(parsed);
          return AlertDialog(
            title: const Text('自定义长按倍速'),
            content: TextFormField(
              key: const Key('long-press-speed-input'),
              initialValue: value,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: '倍速',
                helperText: '0.5–5 倍，最多两位小数',
                errorText: valid ? null : '请输入有效倍速',
                suffixText: 'x',
              ),
              onChanged: (text) => updateDialog(() => value = text),
              onFieldSubmitted: (_) {
                if (valid) Navigator.of(dialogContext).pop(parsed);
              },
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: valid
                    ? () => Navigator.of(dialogContext).pop(parsed)
                    : null,
                child: const Text('保存'),
              ),
            ],
          );
        },
      ),
    );
    if (speed == null || !mounted) return;
    setState(() => _saving = true);
    try {
      await widget.preferencesService.saveLongPressPlaybackSpeed(speed);
      if (mounted) {
        setState(
          () => _preferences = _preferences.copyWith(
            longPressPlaybackSpeed: speed,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('长按倍速保存失败，请重试。')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 保存无极倍速手势开关，失败时保留已保存的偏好。
  Future<void> _setSteplessPlaybackSpeedEnabled(bool enabled) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.preferencesService.saveSteplessPlaybackSpeedEnabled(enabled);
      if (mounted) {
        setState(
          () => _preferences = _preferences.copyWith(
            enableSteplessPlaybackSpeed: enabled,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('无极倍速设置保存失败，请重试。')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 保存下次启动布局，明确提示重启，并在写入失败时保留原选择。
  Future<void> _setLayoutMode(AppLayoutMode mode) async {
    if (_saving || mode == _layoutMode) return;
    setState(() => _saving = true);
    try {
      await _layoutService.save(mode);
      if (!mounted) return;
      setState(() => _layoutMode = mode);
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('重启后应用布局'),
          content: const Text('设置已保存，请重启 APP 以应用设置。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('好的'),
            ),
          ],
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('布局设置保存失败，请重试。')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 显示横竖屏布局选择；自动布局继续遵循设备尺寸，不强制桌面窗口旋转。
  Widget _buildLayoutModeTile() => ListTile(
    key: const Key('app-layout-preference'),
    leading: const SettingsIconSlot(icon: Icons.screen_rotation_rounded),
    title: const Text('横屏 / 竖屏布局'),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('更改后重启 APP 生效'),
        Wrap(
          spacing: 6,
          children: [
            for (final (mode, label) in const [
              (AppLayoutMode.adaptive, '自动'),
              (AppLayoutMode.landscape, '横屏'),
              (AppLayoutMode.portrait, '竖屏'),
            ])
              V7PillChip(
                label: label,
                selected: _layoutMode == mode,
                onTap: _saving ? null : () => unawaited(_setLayoutMode(mode)),
              ),
          ],
        ),
      ],
    ),
  );

  /// Saves two-finger picture gestures immediately and restores the old switch on failure.
  Future<void> _setTwoFingerVideoTransformEnabled(bool enabled) async {
    if (_saving) return;
    final previous = _preferences;
    setState(() {
      _preferences = _preferences.copyWith(
        enableTwoFingerVideoTransform: enabled,
      );
      _saving = true;
    });
    try {
      await widget.preferencesService.saveTwoFingerVideoTransformEnabled(
        enabled,
      );
    } catch (_) {
      if (mounted) {
        setState(() => _preferences = previous);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('设置保存失败，请重试。')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 保存单项线路偏好，成功后更新界面；失败维持原值并允许重试。
  Future<void> _setPlaybackRoute({
    PlaybackLinePreference? line,
    bool? preferNonPcdn,
  }) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await widget.preferencesService.saveRoutePreference(
        line: line,
        preferNonPcdn: preferNonPcdn,
      );
      if (mounted) {
        setState(
          () => _preferences = _preferences.copyWith(
            linePreference: line,
            preferNonPcdn: preferNonPcdn,
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('播放线路设置保存失败，请重试。')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 保存 Wi-Fi 或移动网络默认清晰度；失败时恢复进入选择前的配置。
  Future<void> _setDefaultQuality({
    required bool forWifi,
    required PreferredPlaybackQuality quality,
  }) async {
    if (_saving) {
      return;
    }
    final PlaybackPreferences previous = _preferences;
    setState(() {
      _preferences = forWifi
          ? _preferences.copyWith(wifiDefaultQuality: quality)
          : _preferences.copyWith(mobileDefaultQuality: quality);
      _saving = true;
    });
    try {
      if (forWifi) {
        await widget.preferencesService.saveWifiDefaultQuality(quality);
      } else {
        await widget.preferencesService.saveMobileDefaultQuality(quality);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _preferences = previous);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('默认清晰度保存失败，请稍后重试。')));
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  /// Creates a quality picker and explains the fallback to a lower quality.
  Widget _buildDefaultQualityTile({required bool forWifi}) {
    final PreferredPlaybackQuality selected = forWifi
        ? _preferences.wifiDefaultQuality
        : _preferences.mobileDefaultQuality;
    final title = forWifi ? 'Wi-Fi 默认清晰度' : '移动网络默认清晰度';
    final openChoices = _saving
        ? null
        : () => unawaited(_chooseDefaultQuality(forWifi, title, selected));
    return ListTile(
      key: Key(
        forWifi ? 'wifi-default-quality-tile' : 'mobile-default-quality-tile',
      ),
      leading: SettingsIconSlot(
        icon: forWifi ? Icons.wifi_rounded : Icons.signal_cellular_alt,
      ),
      title: Text(title),
      onTap: openChoices,
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('当前视频没有该档位时，自动选择下一档更低清晰度'),
          V7PillChip(
            key: Key(
              forWifi
                  ? 'wifi-default-quality-dropdown'
                  : 'mobile-default-quality-dropdown',
            ),
            label: selected.label,
            selected: true,
            icon: Icons.expand_more_rounded,
            onTap: openChoices,
          ),
        ],
      ),
    );
  }

  /// Writes the chosen quality for the network whose row opened the sheet.
  Future<void> _chooseDefaultQuality(
    bool forWifi,
    String title,
    PreferredPlaybackQuality selected,
  ) async {
    final choice = await _chooseSetting(
      title: title,
      choices: PreferredPlaybackQuality.values,
      selected: selected,
      labelFor: (quality) => quality.label,
    );
    if (mounted && choice != null && choice != selected) {
      await _setDefaultQuality(forWifi: forWifi, quality: choice);
    }
  }

  /// Opens a scrollable bottom selector with the current choice marked.
  Future<T?> _chooseSetting<T>({
    required String title,
    required List<T> choices,
    required T selected,
    required String Function(T) labelFor,
  }) {
    return showModalBottomSheet<T>(
      context: context,
      backgroundColor: V7ThemeTokens.of(context).surface,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: V7SectionHeader(title: title),
            ),
            for (final choice in choices)
              ListTile(
                title: Text(labelFor(choice)),
                selected: choice == selected,
                trailing: choice == selected
                    ? const Icon(Icons.check_rounded)
                    : null,
                onTap: () => Navigator.of(context).pop(choice),
              ),
          ],
        ),
      ),
    );
  }

  /// Saves the default source for the next opened video or part.
  Future<void> _setPreferOfflineCache(bool enabled) async {
    if (_saving || enabled == _preferences.preferOfflineCache) return;
    final previous = _preferences.preferOfflineCache;
    setState(() {
      _saving = true;
      _preferences = _preferences.copyWith(preferOfflineCache: enabled);
    });
    try {
      await widget.preferencesService.savePreferOfflineCache(enabled);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _preferences = _preferences.copyWith(preferOfflineCache: previous);
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('播放来源设置保存失败，请稍后重试。')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Saves the codec strategy for the next opened video.
  Future<void> _setCodecPreference(PlaybackCodecPreference preference) async {
    if (_saving || preference == _preferences.codecPreference) return;
    final previous = _preferences.codecPreference;
    setState(() {
      _saving = true;
      _preferences = _preferences.copyWith(codecPreference: preference);
    });
    try {
      await widget.preferencesService.saveCodecPreference(preference);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _preferences = _preferences.copyWith(codecPreference: previous);
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('视频编码设置保存失败，请稍后重试。')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 保存离线下载的网络限制；无法检测计费状态的平台只允许关闭。
  Future<void> _setWifiOnlyOfflineDownloads(bool enabled) async {
    if (_saving || enabled == _preferences.wifiOnlyOfflineDownloads) return;
    if (enabled && !_supportsMeteredNetworkDetection) return;
    final previous = _preferences.wifiOnlyOfflineDownloads;
    setState(() {
      _saving = true;
      _preferences = _preferences.copyWith(wifiOnlyOfflineDownloads: enabled);
    });
    try {
      await widget.preferencesService.saveWifiOnlyOfflineDownloads(enabled);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _preferences = _preferences.copyWith(
          wifiOnlyOfflineDownloads: previous,
        );
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('离线下载网络设置保存失败，请稍后重试。')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 读取当前平台的计费检测能力，测试可使用页面注入的平台。
  bool get _supportsMeteredNetworkDetection => PlatformCapabilities.forPlatform(
    widget.appPlatform ?? AppPlatformDetector.current,
  ).supportsMeteredNetworkDetection;

  /// 让省流选项的标题和说明反映当前平台实际使用的解码策略。
  Widget _buildCodecPreferenceTile(AppPlatform platform) {
    const dataSaver = PlaybackCodecPreference.dataSaver;
    final isAndroid = platform == AppPlatform.android;
    final dataSaverLabel = isAndroid ? dataSaver.label : '优先省流';
    final dataSaverDescription = isAndroid
        ? '设备支持硬解时优先选用低码率 HEVC / AV1 轨道'
        : '优先选用低码率 HEVC / AV1 轨道，解码失败自动回退 AVC，部分设备可能增加功耗';

    return ListTile(
      key: const Key('playback-codec-preference'),
      leading: const SettingsIconSlot(icon: Icons.memory_rounded),
      title: const Text('视频编码策略'),
      enabled: !_saving,
      onTap: _saving
          ? null
          : () => _codecMenuKey.currentState?.showButtonMenu(),
      subtitle: Text(
        _preferences.codecPreference == dataSaver
            ? '$dataSaverLabel：$dataSaverDescription'
            : '兼容优先：优先选用兼容性更好的 AVC 轨道',
      ),
      trailing: PopupMenuButton<PlaybackCodecPreference>(
        key: _codecMenuKey,
        style: _choiceMenuStyle(),
        enabled: !_saving,
        tooltip: '选择视频编码策略',
        icon: const Icon(Icons.arrow_drop_down),
        initialValue: _preferences.codecPreference,
        onSelected: _setCodecPreference,
        itemBuilder: (context) => [
          for (final option in PlaybackCodecPreference.values)
            PopupMenuItem(
              value: option,
              child: Text(option == dataSaver ? dataSaverLabel : option.label),
            ),
        ],
      ),
    );
  }

  /// Shows the saved online or offline preference and opens its choices.
  Widget _buildPlaybackSourceTile() => ListTile(
    leading: const SettingsIconSlot(icon: Icons.play_circle_outline_rounded),
    title: const Text('优先播放来源'),
    enabled: !_saving,
    onTap: _saving
        ? null
        : () => _playbackSourceMenuKey.currentState?.showButtonMenu(),
    subtitle: Text(
      _preferences.preferOfflineCache
          ? '离线优先：优先播放已下载缓存，无缓存时在线播放'
          : '在线优先：优先在线播放，离线时尝试本地缓存',
    ),
    trailing: PopupMenuButton<bool>(
      key: _playbackSourceMenuKey,
      style: _choiceMenuStyle(),
      enabled: !_saving,
      tooltip: '选择优先播放来源',
      icon: const Icon(Icons.arrow_drop_down),
      initialValue: _preferences.preferOfflineCache,
      onSelected: _setPreferOfflineCache,
      itemBuilder: (context) => const [
        PopupMenuItem(value: false, child: Text('在线播放优先')),
        PopupMenuItem(value: true, child: Text('离线缓存优先')),
      ],
    ),
  );

  /// Styles short choice menus as pill-shaped accessory buttons.
  ButtonStyle _choiceMenuStyle() {
    final tokens = V7ThemeTokens.of(context);
    return IconButton.styleFrom(
      backgroundColor: tokens.accentSoft,
      foregroundColor: tokens.accentText,
      shape: const StadiumBorder(),
    );
  }

  /// 保存启动检查开关；重新开启时控制器会立即执行一次 GitHub Release 检查。
  Future<void> _setUpdateCheckEnabled(
    AppUpdateController controller,
    bool enabled,
  ) async {
    if (_savingUpdatePreference) {
      return;
    }
    setState(() => _savingUpdatePreference = true);
    try {
      await controller.setEnabled(enabled);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('更新检查设置保存失败，请稍后重试。')));
      }
    } finally {
      if (mounted) {
        setState(() => _savingUpdatePreference = false);
      }
    }
  }

  /// 保存全应用外观模式；失败时控制器会恢复旧值并向用户说明。
  Future<void> _setThemeMode(
    AppThemeModeController controller,
    ThemeMode mode,
  ) async {
    final bool saved = await controller.setMode(mode);
    if (!saved && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('深色模式设置保存失败，请稍后重试。')));
    }
  }

  /// 创建浅色、深色和跟随系统三段式选择器，切换后整套应用立即生效。
  Widget _buildThemeModeTile(AppThemeModeController controller) {
    final tokens = V7ThemeTokens.of(context);
    return Padding(
      key: const Key('theme-mode-setting'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: SettingsIconSlot(icon: Icons.brightness_6_outlined),
            title: Text('深色模式'),
            subtitle: Text('默认跟随系统'),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<ThemeMode>(
              key: const Key('theme-mode-segmented-button'),
              showSelectedIcon: false,
              direction: MediaQuery.textScalerOf(context).scale(14) > 22
                  ? Axis.vertical
                  : Axis.horizontal,
              style: SegmentedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                backgroundColor: tokens.surfaceSubtle,
                foregroundColor: tokens.textSecondary,
                selectedBackgroundColor: tokens.accentSoft,
                selectedForegroundColor: tokens.accentText,
                side: BorderSide(color: tokens.borderStrong),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              segments: [
                for (final (mode, label) in const [
                  (ThemeMode.light, '浅色'),
                  (ThemeMode.dark, '深色'),
                  (ThemeMode.system, '跟随系统'),
                ])
                  ButtonSegment(
                    value: mode,
                    label: _buildThemeModeSample(mode, label),
                  ),
              ],
              selected: <ThemeMode>{controller.mode},
              // 模式选择函数只接受一个值，并交给全应用控制器立即应用和保存。
              onSelectionChanged: controller.saving
                  ? null
                  : (Set<ThemeMode> selection) {
                      unawaited(_setThemeMode(controller, selection.first));
                    },
            ),
          ),
        ],
      ),
    );
  }

  /// Draws a miniature surface for each mode inside its native segment.
  Widget _buildThemeModeSample(ThemeMode mode, String label) {
    const light = Color(0xFFE7EDF5);
    const dark = Color(0xFF11151D);
    final darkMode = mode == ThemeMode.dark;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(
          child: Container(
            width: 44,
            height: 24,
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: darkMode ? dark : light,
              gradient: mode == ThemeMode.system
                  ? const LinearGradient(
                      colors: [light, dark],
                      stops: [0.48, 0.52],
                    )
                  : null,
              borderRadius: BorderRadius.circular(5),
            ),
            child: Align(
              alignment: Alignment.bottomLeft,
              child: Container(
                width: 24,
                height: 8,
                decoration: BoxDecoration(
                  color: darkMode ? const Color(0xFF344159) : Colors.white,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(label, key: Key('theme-mode-${mode.name}-option')),
      ],
    );
  }

  /// 创建主题强调色选择区，点按色块后整套应用立即换色并持久化。
  Widget _buildThemeColorTile(AppThemeModeController controller) {
    final brightness = switch (controller.mode) {
      ThemeMode.light => Brightness.light,
      ThemeMode.dark => Brightness.dark,
      ThemeMode.system => MediaQuery.platformBrightnessOf(context),
    };
    final tokens = V7ThemeTokens.resolve(
      brightness: brightness,
      seedColor: controller.seedColor,
    );
    return Padding(
      key: const Key('theme-color-setting'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: SettingsIconSlot(icon: Icons.palette_outlined),
            title: Text('主题颜色'),
            subtitle: Text('选择界面强调色'),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 4,
            runSpacing: 4,
            children: <Widget>[
              for (final (String label, int value) in _themeColorOptions)
                _buildThemeSwatch(controller, brightness, label, value),
            ],
          ),
          _buildVisualPreview(tokens),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              key: const Key('reset-theme-color'),
              onPressed: controller.saving
                  ? null
                  : () => unawaited(_resetThemeColor(controller)),
              child: const Text('恢复默认'),
            ),
          ),
        ],
      ),
    );
  }

  /// Keeps the old seed identity while showing the corresponding V7 color.
  Widget _buildThemeSwatch(
    AppThemeModeController controller,
    Brightness brightness,
    String label,
    int value,
  ) {
    final selected = controller.seedColor.toARGB32() == value;
    final palette = V7ThemeTokens.resolve(
      brightness: brightness,
      seedColor: Color(value),
    );
    return Semantics(
      selected: selected,
      button: true,
      child: Tooltip(
        message: label,
        child: InkWell(
          key: Key('theme-color-option-${value.toRadixString(16)}'),
          customBorder: const CircleBorder(),
          onTap: controller.saving
              ? null
              : () => unawaited(_setThemeColor(controller, Color(value))),
          child: SizedBox.square(
            dimension: 48,
            child: Center(
              child: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: palette.accentFill,
                  shape: BoxShape.circle,
                  border: selected
                      ? Border.all(
                          color: Theme.of(context).colorScheme.onSurface,
                          width: 2,
                        )
                      : null,
                ),
                child: selected
                    ? const Icon(
                        Icons.check_rounded,
                        color: Colors.white,
                        size: 18,
                      )
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Shows the chosen theme and the three visual preferences on a sample cover.
  Widget _buildVisualPreview(V7ThemeTokens tokens) {
    final prefs = _visualController.preferences;
    return DecoratedBox(
      key: const Key('settings-visual-preview'),
      decoration: BoxDecoration(
        color: tokens.surface,
        border: Border.all(color: tokens.borderStrong),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 64,
                height: 40,
                child: ColoredBox(
                  color: tokens.buttonFill,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Icon(Icons.play_arrow_rounded, color: tokens.onAccent),
                      if (prefs.showCoverProgress)
                        const Align(
                          alignment: Alignment.bottomLeft,
                          child: SizedBox(
                            width: 25,
                            height: 3,
                            child: ColoredBox(color: Colors.white),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('外观预览', style: TextStyle(color: tokens.text)),
                  Text(
                    '08:24 / 24:10',
                    style: v7TabularFiguresStyle(
                      Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: tokens.textSecondary,
                      ),
                      enabled: prefs.tabularTime,
                    ),
                  ),
                ],
              ),
            ),
            if (prefs.showUnreadBadge)
              Badge(
                backgroundColor: tokens.buttonFill,
                textColor: tokens.onAccent,
                label: const Text('2'),
              ),
          ],
        ),
      ),
    );
  }

  /// Shows the controller's latest state and reports a failed appearance write.
  Future<void> _saveVisualPreference(
    Future<bool> Function(bool) save,
    bool enabled,
  ) async {
    if (!await save(enabled) && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('外观偏好保存失败，请重试。')));
    }
  }

  /// Creates native toggles from the same controller used by the live preview.
  List<Widget> _buildVisualPreferenceTiles() {
    final controller = _visualController;
    final prefs = controller.preferences;
    final enabled = controller.loaded && !controller.saving;
    return [
      for (final (key, title, icon, value, save) in [
        (
          'show-unread-badge',
          '侧栏显示未读角标',
          Icons.notifications_outlined,
          prefs.showUnreadBadge,
          controller.setShowUnreadBadge,
        ),
        (
          'show-cover-progress',
          '封面底边显示进度轨',
          Icons.video_library_outlined,
          prefs.showCoverProgress,
          controller.setShowCoverProgress,
        ),
        (
          'tabular-time',
          '时间码使用等宽数字',
          Icons.timer_outlined,
          prefs.tabularTime,
          controller.setTabularTime,
        ),
      ])
        SwitchListTile.adaptive(
          key: Key(key),
          secondary: SettingsIconSlot(icon: icon),
          title: Text(title),
          value: value,
          onChanged: enabled
              ? (value) => unawaited(_saveVisualPreference(save, value))
              : null,
        ),
    ];
  }

  /// 保存新的主题强调色；失败时控制器会恢复旧值并向用户说明。
  Future<void> _setThemeColor(
    AppThemeModeController controller,
    Color color,
  ) async {
    final bool saved = await controller.setSeedColor(color);
    if (!saved && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('主题颜色保存失败，请稍后重试。')));
    }
  }

  /// 恢复默认主题颜色，失败时提示用户稍后重试。
  Future<void> _resetThemeColor(AppThemeModeController controller) async {
    final bool saved = await controller.resetSeedColor();
    if (!saved && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('主题颜色恢复失败，请稍后重试。')));
    }
  }

  /// 创建“账号与隐私”设置卡，集中管理账号写入和本机行为记录。
  SettingsSearchSection _buildAccountAndPrivacySection() {
    return _buildSettingsSection(
      key: const Key('settings-account-privacy-section'),
      icon: Icons.admin_panel_settings_outlined,
      title: '账号与隐私',
      children: <Widget>[
        SwitchListTile.adaptive(
          key: const Key('enable-account-read-only'),
          value: _accountReadOnly,
          // 账号只读开关函数保存后会被所有 B站写请求统一检查。
          onChanged: _savingBehaviorPreference ? null : _setAccountReadOnly,
          secondary: const SettingsIconSlot(icon: Icons.lock_outline_rounded),
          title: const Text('账号只读'),
          subtitle: const Text('开启后将无法进行点赞、投币、收藏、订阅合集等对账号写入的操作。'),
        ),
        SwitchListTile.adaptive(
          key: const Key('enable-search-history'),
          value: _searchHistoryEnabled,
          // 搜索记录开关函数只控制后续新增，已有记录仍可查看和清除。
          onChanged: _savingBehaviorPreference
              ? null
              : _setSearchHistoryEnabled,
          secondary: const SettingsIconSlot(icon: Icons.manage_search_rounded),
          title: const Text('启用搜索记录'),
          subtitle: const Text('关闭后不再新增搜索记录，已有记录会继续保留。'),
        ),
        SwitchListTile.adaptive(
          key: const Key('enable-watch-history'),
          value: _watchHistoryEnabled,
          // 观看记录开关函数只控制播放器后续写入，不阻止用户删除旧记录。
          onChanged: _savingBehaviorPreference ? null : _setWatchHistoryEnabled,
          secondary: const SettingsIconSlot(icon: Icons.history_rounded),
          title: const Text('启用观看记录'),
          subtitle: const Text('关闭后不再新增或更新观看进度，已有记录会继续保留。'),
        ),
        if (_supportsClipboardDetection)
          SwitchListTile.adaptive(
            key: const Key('enable-windows-clipboard-link-detection'),
            value: _windowsClipboardDetectionEnabled,
            // 剪贴板开关只保存本机选择，关闭时根监听器不会读取任何内容。
            onChanged: _savingWindowsClipboardPreference
                ? null
                : _setWindowsClipboardDetectionEnabled,
            secondary: const SettingsIconSlot(
              icon: Icons.content_paste_search_rounded,
            ),
            title: const Text('检测剪贴板中的 B站链接'),
            subtitle: const Text('前台检测到 B 站视频链接时询问是否打开。'),
          ),
        ListTile(
          key: const Key('open-content-blocklist-settings'),
          leading: const SettingsIconSlot(icon: Icons.block_outlined),
          title: const Text('黑名单'),
          subtitle: const Text('管理已屏蔽的视频、UP 主和关键词'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(builder: (_) => const ContentBlocklistPage()),
          ),
        ),
      ],
      secondaryTitle: '本机数据迁移',
      secondaryChildren: [
        ListTile(
          key: const Key('open-unified-export'),
          leading: const SettingsIconSlot(icon: Icons.inventory_2_outlined),
          title: const Text('统一导出'),
          subtitle: const Text('笔记、清单、专注、收藏、历史、订阅和已载入字幕'),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(builder: (_) => const UnifiedExportPage()),
          ),
        ),
        if (_settingsLevel == _SettingsLevel.accountAndPrivacy)
          _buildDataTransferTile(),
      ],
    );
  }

  /// Reuses the existing data migration page in privacy and application settings.
  Widget _buildDataTransferTile() {
    return ListTile(
      key: const Key('open-data-transfer'),
      leading: const SettingsIconSlot(icon: Icons.import_export_rounded),
      title: const Text('数据导入与导出'),
      subtitle: const Text('统一数据包、登录信息、设置迁移与恢复默认设置'),
      trailing: const Icon(Icons.chevron_right_rounded),
      onTap: () => Navigator.of(
        context,
      ).push<void>(MaterialPageRoute(builder: (_) => const DataTransferPage())),
    );
  }

  /// Puts the three shipped pause durations on one searchable settings row.
  Widget _buildPauseGraceTile() {
    return ListTile(
      key: const Key('pause-grace-minutes'),
      leading: const SettingsIconSlot(icon: Icons.coffee_outlined),
      title: const Text('视频暂停思考缓冲'),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('专注视频暂停后，超过缓冲时间会挂起专注计时'),
          Wrap(
            spacing: 6,
            children: [
              for (final minutes in FocusPreferencesService.pauseGraceOptions)
                V7PillChip(
                  key: Key('pause-grace-option-$minutes'),
                  label: '$minutes 分',
                  selected: _focusPreferences.pauseGraceMinutes == minutes,
                  onTap: _savingPauseGrace
                      ? null
                      : () => unawaited(_setPauseGraceMinutes(minutes)),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// 创建“播放与专注”设置卡，集中播放器行为、清晰度和专注系统能力。
  SettingsSearchSection _buildPlaybackAndFocusSection() {
    final platform = widget.appPlatform ?? AppPlatformDetector.current;
    final supportsMeteredDetection = _supportsMeteredNetworkDetection;
    final wifiOnlyDownloads = _preferences.wifiOnlyOfflineDownloads;
    final bool supportsDoNotDisturb =
        widget.focusNotificationService.supportsDoNotDisturb;
    return _buildSettingsSection(
      key: const Key('settings-playback-section'),
      icon: Icons.play_circle_outline_rounded,
      title: '播放与专注',
      children: <Widget>[
        ListTile(
          key: const Key('learning-completed-retention-tile'),
          leading: const SettingsIconSlot(icon: Icons.auto_delete_outlined),
          title: const Text('学习清单已完成自动清理'),
          subtitle: Text(
            '${AppBehaviorPreferencesService.learningCompletedRetentionLabel(_learningCompletedRetentionDays)} · 已完成不计入 ${LearningListService.maximumEntries} 条容量上限',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: _savingBehaviorPreference
              ? null
              : _chooseLearningCompletedRetention,
        ),
        _buildDefaultQualityTile(forWifi: true),
        _buildDefaultQualityTile(forWifi: false),
        _buildPlaybackSourceTile(),
        _buildCodecPreferenceTile(platform),
        SwitchListTile.adaptive(
          key: const Key('wifi-only-offline-downloads'),
          value: wifiOnlyDownloads,
          onChanged:
              _saving || (!supportsMeteredDetection && !wifiOnlyDownloads)
              ? null
              : _setWifiOnlyOfflineDownloads,
          secondary: const SettingsIconSlot(icon: Icons.wifi_lock_outlined),
          title: const Text('仅在未计量网络下载离线缓存'),
          subtitle: Text(
            supportsMeteredDetection
                ? '在计费网络下自动暂停离线缓存任务'
                : wifiOnlyDownloads
                ? '当前平台不支持检测计费网络，请关闭此开关后继续下载。'
                : '当前平台不支持检测计费网络，此功能暂不可用。',
          ),
        ),
        ListTile(
          key: const Key('playback-line-preference'),
          leading: const SettingsIconSlot(icon: Icons.alt_route_rounded),
          title: const Text('默认播放线路'),
          enabled: !_saving,
          onTap: _saving
              ? null
              : () => _lineMenuKey.currentState?.showButtonMenu(),
          subtitle: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                V7PillChip(
                  label: _preferences.linePreference.label,
                  selected: true,
                  onTap: _saving
                      ? null
                      : () => _lineMenuKey.currentState?.showButtonMenu(),
                ),
                const Text('不可用时自动尝试其他线路'),
              ],
            ),
          ),
          trailing: PopupMenuButton<PlaybackLinePreference>(
            key: _lineMenuKey,
            style: _choiceMenuStyle(),
            enabled: !_saving,
            tooltip: '选择默认播放线路',
            icon: const Icon(Icons.arrow_drop_down),
            initialValue: _preferences.linePreference,
            onSelected: (value) => _setPlaybackRoute(line: value),
            itemBuilder: (context) => [
              for (final line in PlaybackLinePreference.values)
                PopupMenuItem(
                  value: line,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(line.label),
                        Text(switch (line) {
                          PlaybackLinePreference.smart => '优先尝试 B 站提供的镜像线路',
                          PlaybackLinePreference.primary => '先试主线路，必要时切到备用线路',
                          PlaybackLinePreference.backup => '先试备用线路，主线路仍可回退',
                        }, style: Theme.of(context).textTheme.bodySmall),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        SwitchListTile.adaptive(
          key: const Key('prefer-non-pcdn'),
          value: _preferences.preferNonPcdn,
          // 开关只改变候选顺序，不删除原地址作为最后兜底。
          onChanged: _saving
              ? null
              : (value) => _setPlaybackRoute(preferNonPcdn: value),
          secondary: const SettingsIconSlot(icon: Icons.route_outlined),
          title: const Text('优先避开 PCDN'),
          subtitle: const Text('优先使用非 PCDN 线路'),
        ),
        SwitchListTile.adaptive(
          key: const Key('enable-wbi-signing'),
          value: _wbiSigningEnabled,
          onChanged: _savingBehaviorPreference ? null : _setWbiSigningEnabled,
          secondary: const SettingsIconSlot(icon: Icons.verified_user_outlined),
          title: const Text('启用 WBI 签名'),
          subtitle: const Text('在线播放遇到 -351 风控时可尝试开启，下次加载生效。'),
        ),
      ],
      secondaryTitle: '播放器与专注',
      secondaryChildren: [
        ListTile(
          key: const Key('player-control-size-preference'),
          leading: const SettingsIconSlot(icon: Icons.format_size_rounded),
          title: const Text('播放栏大小'),
          subtitle: Text('当前 ${(_preferences.controlScale * 100).round()}%'),
          trailing: const Icon(Icons.chevron_right),
          onTap: _saving ? null : _editPlayerControlSize,
        ),
        SwitchListTile.adaptive(
          key: const Key('show-note-time-markers'),
          value: _preferences.showNoteTimeMarkers,
          // 开关回调立即持久化，失败时恢复原值。
          onChanged: _saving ? null : _setShowNoteTimeMarkers,
          secondary: const SettingsIconSlot(icon: Icons.flag_outlined),
          title: const Text('显示笔记时间标记'),
          subtitle: const Text('在进度条上方标记笔记位置'),
        ),
        SwitchListTile.adaptive(
          key: const Key('enable-note-markdown'),
          value: _noteMarkdownEnabled,
          onChanged: _savingBehaviorPreference ? null : _setNoteMarkdownEnabled,
          secondary: const SettingsIconSlot(icon: Icons.text_snippet_outlined),
          title: const Text('启用笔记 Markdown'),
          subtitle: const Text('关闭后仅显示纯文本'),
        ),
        SwitchListTile.adaptive(
          key: const Key('auto-enable-subtitles-preference'),
          value: _preferences.autoEnableSubtitles,
          onChanged: _saving
              ? null
              : (value) =>
                    _saveSubtitlePlaybackPreference(autoEnableSubtitles: value),
          secondary: const SettingsIconSlot(icon: Icons.subtitles_outlined),
          title: const Text('默认开启字幕'),
          subtitle: const Text('播放在线 B 站视频时自动选择可用字幕'),
        ),
        SwitchListTile.adaptive(
          key: const Key('default-audio-only-preference'),
          value: _preferences.defaultAudioOnly,
          onChanged: _saving ? null : _setDefaultAudioOnly,
          secondary: const SettingsIconSlot(icon: Icons.headphones_outlined),
          title: const Text('默认开启听视频'),
          subtitle: const Text('进入播放页时默认仅播放音频，不加载画面'),
        ),
        ListTile(
          key: const Key('subtitle-priority-preference'),
          leading: const SettingsIconSlot(icon: Icons.low_priority_rounded),
          title: const Text('字幕优先级'),
          subtitle: Text(_preferences.subtitlePriority.label),
          trailing: const Icon(Icons.chevron_right),
          onTap: _saving ? null : _editSubtitlePriority,
        ),
        ListTile(
          key: const Key('playback-speeds-preference'),
          leading: const SettingsIconSlot(icon: Icons.speed),
          title: const Text('自定义播放倍速'),
          subtitle: Text(
            _preferences.playbackSpeeds
                .map(PlaybackPreferences.speedLabel)
                .join(' / '),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: _saving ? null : _editPlaybackSpeeds,
        ),
        SwitchListTile.adaptive(
          key: const Key('enable-stepless-playback-speed'),
          value: _preferences.enableSteplessPlaybackSpeed,
          onChanged: _saving ? null : _setSteplessPlaybackSpeedEnabled,
          secondary: const SettingsIconSlot(icon: Icons.speed_rounded),
          title: const Text('无极倍速'),
          subtitle: const Text('长按后左右拖动调节临时倍速，直接横滑仍调节进度。'),
        ),
        ListTile(
          key: const Key('long-press-speed-preference'),
          leading: const SettingsIconSlot(icon: Icons.fast_forward_rounded),
          title: const Text('自定义长按倍速'),
          subtitle: Text(
            '${PlaybackPreferences.speedLabel(_preferences.longPressPlaybackSpeed)} · 松手恢复原倍速',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: _saving ? null : _editLongPressPlaybackSpeed,
        ),
        SwitchListTile.adaptive(
          key: const Key('enable-double-tap-seek'),
          value: _preferences.enableDoubleTapSeek,
          // 双击开关函数立即更新界面并把选择保存到当前设备。
          onChanged: _saving ? null : _setDoubleTapSeekEnabled,
          secondary: const SettingsIconSlot(icon: Icons.touch_app_outlined),
          title: const Text('启用触摸双击快进快退'),
          subtitle: const Text('关闭后双击画面仅切换播放或暂停'),
        ),
        ListTile(
          key: const Key('double-tap-regions-preference'),
          leading: const SettingsIconSlot(icon: Icons.crop_free_rounded),
          title: const Text('自定义双击触发区'),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '全屏预览 · 触发高度 ${(100 * _preferences.doubleTapRegions.height).round()}%',
              ),
              DoubleTapZonesPreview(
                regions: _preferences.doubleTapRegions,
                seekEnabled: _preferences.enableDoubleTapSeek,
              ),
            ],
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: _saving ? null : _editDoubleTapRegions,
        ),
        SwitchListTile.adaptive(
          key: const Key('show-playback-action-animation'),
          value: _preferences.showPlaybackActionAnimation,
          onChanged: _saving ? null : _setPlaybackActionAnimation,
          secondary: const SettingsIconSlot(icon: Icons.animation_rounded),
          title: const Text('播放 / 暂停动画'),
          subtitle: const Text('在画面中央短暂显示播放或暂停标志。'),
        ),
        if (platform == AppPlatform.android || platform == AppPlatform.ios)
          SwitchListTile.adaptive(
            key: const Key('enable-two-finger-video-transform'),
            value: _preferences.enableTwoFingerVideoTransform,
            onChanged: _saving ? null : _setTwoFingerVideoTransformEnabled,
            secondary: const SettingsIconSlot(icon: Icons.pinch_outlined),
            title: const Text('启用双指缩放画面'),
            subtitle: const Text('全屏时双指拖动、缩放画面；双指双击恢复画面。'),
          ),
        _buildPauseGraceTile(),
        if (supportsDoNotDisturb || _isWindows)
          SwitchListTile.adaptive(
            key: const Key('enable-focus-do-not-disturb'),
            value: _focusPreferences.enableDoNotDisturb,
            // 开关函数在 Android 保存自动勿扰选择，在 Windows 保存手动启动提醒选择。
            onChanged: _savingDoNotDisturb ? null : _setDoNotDisturbEnabled,
            secondary: const SettingsIconSlot(
              icon: Icons.do_not_disturb_on_outlined,
            ),
            title: Text(_isWindows ? '开始时提醒开启 Windows 系统专注' : '专注状态将手机设为勿扰模式'),
            subtitle: _isWindows
                ? Text(
                    _focusPreferences.enableDoNotDisturb
                        ? '已开启提醒，请在 Windows“时钟”中手动启动'
                        : '已关闭',
                  )
                : Text(
                    !_focusPreferences.enableDoNotDisturb
                        ? '已关闭'
                        : _hasDoNotDisturbAccess
                        ? '已授权，播放时开启，暂停或结束时恢复'
                        : '尚未授权',
                  ),
          ),
      ],
    );
  }

  /// 自定义应用图标：改任务栏图标，可选在桌面生成带新图标的快捷方式。
  Widget _buildCustomAppIconTile() {
    return ValueListenableBuilder<String?>(
      valueListenable: _customIconPath,
      builder: (BuildContext context, String? path, Widget? _) {
        final bool custom = path != null && path.isNotEmpty;
        return ListTile(
          key: const Key('custom-app-icon-tile'),
          leading: const SettingsIconSlot(icon: Icons.apps_rounded),
          title: const Text('应用图标'),
          subtitle: Text(custom ? '已使用自定义图标（任务栏已同步）' : '默认图标'),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (custom)
                TextButton(
                  key: const Key('reset-app-icon'),
                  onPressed: () => unawaited(_resetAppIcon()),
                  child: const Text('恢复默认'),
                ),
              TextButton(
                key: const Key('pick-app-icon'),
                onPressed: () => unawaited(_pickAppIcon()),
                child: Text(custom ? '更换' : '选择图片'),
              ),
            ],
          ),
        );
      },
    );
  }

  /// 选择图片 → 询问是否创建桌面快捷方式 → 应用。
  Future<void> _pickAppIcon() async {
    final FilePickerResult? picked = await FilePicker.pickFiles(
      type: FileType.image,
      withData: false,
    );
    final String? sourcePath = picked?.files.single.path;
    if (sourcePath == null || sourcePath.isEmpty || !mounted) return;

    bool createShortcut = false;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => StatefulBuilder(
        builder: (BuildContext context, StateSetter setDialogState) {
          return AlertDialog(
            title: const Text('应用自定义图标'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text('任务栏图标会立即更新。'),
                const SizedBox(height: 8),
                CheckboxListTile(
                  key: const Key('create-desktop-shortcut'),
                  contentPadding: EdgeInsets.zero,
                  value: createShortcut,
                  onChanged: (bool? value) =>
                      setDialogState(() => createShortcut = value ?? false),
                  title: const Text('同时在桌面创建快捷方式'),
                  subtitle: const Text('桌面图标使用同一张图片'),
                ),
              ],
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('应用'),
              ),
            ],
          );
        },
      ),
    );
    if (confirmed != true) return;

    try {
      await const AppIconService().applyCustomIcon(
        File(sourcePath),
        createShortcut: createShortcut,
      );
      _customIconPath.value = sourcePath;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(createShortcut ? '图标已更新，桌面快捷方式已创建' : '任务栏图标已更新'),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('图标应用失败：$error')));
      }
    }
  }

  /// 恢复默认图标并删除自定义快捷方式。
  Future<void> _resetAppIcon() async {
    try {
      await const AppIconService().resetToDefault();
      _customIconPath.value = null;
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('已恢复默认图标')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('恢复默认图标失败：$error')));
      }
    }
  }

  /// 创建“外观与应用”设置卡，把主题、权限、更新、缓存和版本入口集中展示。
  SettingsSearchSection _buildApplicationSection(
    AppUpdateController updateController,
    AppThemeModeController themeModeController,
  ) {
    final releaseHighlights =
        updateController.availableUpdate?.releaseHighlights ?? const <String>[];
    final bool usesWindowsCapabilities =
        widget.focusNotificationService.usesWindowsBackend;
    final bool usesUnavailableCapabilities =
        widget.focusNotificationService.usesUnavailableBackend;
    return _buildSettingsSection(
      key: const Key('settings-application-section'),
      icon: Icons.tune_rounded,
      title: '外观与应用',
      children: <Widget>[
        if ((widget.appPlatform ?? AppPlatformDetector.current).isMobile)
          _buildLayoutModeTile(),
        _buildThemeModeTile(themeModeController),
        _buildThemeColorTile(themeModeController),
        if (!(widget.appPlatform ?? AppPlatformDetector.current).isMobile)
          _buildCustomAppIconTile(),
        const VideoTagSetting(key: Key('video-tag-mode')),
        ..._buildVisualPreferenceTiles(),
        if ((widget.appPlatform ?? AppPlatformDetector.current).isDesktop)
          ListTile(
            key: const Key('open-desktop-layout-settings'),
            leading: const SettingsIconSlot(
              icon: Icons.space_dashboard_outlined,
            ),
            title: const Text('界面布局'),
            subtitle: const Text('工作台栏宽、卡片封面与条目间距'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => const DesktopLayoutPage(),
              ),
            ),
          ),
        ListTile(
          key: const Key('ui-text-size-preference'),
          leading: const SettingsIconSlot(icon: Icons.text_fields),
          title: const Text('界面文字大小'),
          subtitle: const Text('独立调整应用界面文字大小'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(builder: (_) => const AppTextSizePage()),
          ),
        ),
      ],
      secondaryTitle: '应用维护',
      secondaryChildren: [
        ListTile(
          key: const Key('open-android-permissions'),
          leading: const SettingsIconSlot(
            icon: Icons.admin_panel_settings_outlined,
          ),
          title: Text(
            usesWindowsCapabilities || usesUnavailableCapabilities
                ? '系统能力'
                : '权限管理',
          ),
          subtitle: Text(
            usesWindowsCapabilities
                ? '检查 Windows 通知、未来提醒和安装包身份'
                : (widget.appPlatform ?? AppPlatformDetector.current).isApple
                ? '检查 Apple 通知、后台音频及系统权限'
                : (widget.appPlatform ?? AppPlatformDetector.current) ==
                      AppPlatform.linux
                ? '检查 Linux 通知、密钥环和桌面文件服务'
                : usesUnavailableCapabilities
                ? '当前平台的系统能力尚未接入'
                : '统一申请、检查、取消权限，并设置后台提醒保护',
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          // 权限管理入口函数打开统一页面，原有勿扰开关和功能内申请入口继续保留。
          onTap: () =>
              Navigator.of(context).pushNamed(AppRoutes.systemCapabilities),
        ),
        SwitchListTile.adaptive(
          key: const Key('enable-startup-update-check'),
          value: updateController.enabled,
          // 更新开关函数把用户选择交给全应用更新控制器保存。
          onChanged: _savingUpdatePreference
              ? null
              : (bool enabled) =>
                    _setUpdateCheckEnabled(updateController, enabled),
          secondary: const SettingsIconSlot(
            icon: Icons.system_update_alt_rounded,
          ),
          title: const Text('启动时检查更新'),
          subtitle: const Text('启动时自动检查新版本'),
        ),
        ListTile(
          key: const Key('open-http-user-agent-settings'),
          leading: const SettingsIconSlot(icon: Icons.http_rounded),
          title: const Text('HTTP User-Agent'),
          subtitle: const Text('普通网络请求的兼容标识 · 可恢复默认'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push<void>(
            MaterialPageRoute(
              builder: (_) => const HttpUserAgentSettingsPage(),
            ),
          ),
        ),
        ListTile(
          key: const Key('open-cache-management'),
          leading: const SettingsIconSlot(icon: Icons.storage_outlined),
          title: const Text('缓存管理'),
          subtitle: const Text('图片、视频和字幕 · 上限与自动清理'),
          trailing: const Icon(Icons.chevron_right_rounded),
          // 缓存入口函数进入已有缓存管理页面，不把两种设置混在一个开关中。
          onTap: () =>
              Navigator.of(context).pushNamed(AppRoutes.cacheManagement),
        ),
        _buildDataTransferTile(),
        ListTile(
          key: const Key('open-about-page'),
          leading: const SettingsIconSlot(icon: Icons.info_outline_rounded),
          title: const Text('关于'),
          subtitle: Text(
            releaseHighlights.isNotEmpty
                ? '新版本：${releaseHighlights.first}'
                : '项目地址、负责人、版本与更新',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (updateController.showUpdateBadge) ...<Widget>[
                Container(
                  key: const Key('settings-update-dot'),
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.error,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
              ],
              const Icon(Icons.chevron_right_rounded),
            ],
          ),
          // 关于入口函数打开版本、项目地址和更新状态页面。
          onTap: () => Navigator.of(context).pushNamed(AppRoutes.about),
        ),
      ],
    );
  }

  /// 按标题、说明与别名搜索本组实际设置，二级页无查询时显示全部。
  SettingsSearchSection _buildSettingsSection({
    required Key key,
    required IconData icon,
    required String title,
    required List<Widget> children,
    String? secondaryTitle,
    List<Widget> secondaryChildren = const [],
  }) {
    return SettingsSearchSection(
      key: key,
      icon: icon,
      title: title,
      query: _settingsLevel == _SettingsLevel.overview
          ? _settingsSearch.text
          : '',
      secondaryTitle: secondaryTitle,
      secondaryChildren: secondaryChildren,
      children: children,
    );
  }

  /// 创建设置首页的单个分类入口，并显示该分类包含的主要内容。
  Widget _buildSettingsCategoryTile({
    required Key key,
    required IconData icon,
    required String title,
    required String subtitle,
    required _SettingsLevel level,
  }) {
    return ListTile(
      key: key,
      leading: SettingsIconSlot(icon: icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right_rounded),
      selected: _settingsLevel == level,
      selectedTileColor: V7ThemeTokens.of(context).accentSoft,
      selectedColor: V7ThemeTokens.of(context).accentText,
      onTap: () {
        FocusScope.of(context).unfocus();
        setState(() {
          _settingsSearch.clear();
          _settingsLevel = level;
        });
      },
    );
  }

  /// Builds the shared ceramic search field for the overview and desktop rail.
  Widget _buildSettingsSearchField() {
    final tokens = V7ThemeTokens.of(context);
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: tokens.borderStrong),
    );
    return V7CeramicCard(
      radius: 12,
      highlight: false,
      child: TextField(
        key: const Key('settings-search'),
        controller: _settingsSearch,
        decoration: InputDecoration(
          border: border,
          enabledBorder: border,
          focusedBorder: border.copyWith(
            borderSide: BorderSide(color: tokens.accentText, width: 2),
          ),
          filled: true,
          fillColor: tokens.surface,
          prefixIcon: Icon(Icons.search_rounded, color: tokens.textMuted),
          hintText: '搜索设置项目',
          suffixIcon: _settingsSearch.text.trim().isEmpty
              ? null
              : IconButton(
                  tooltip: '清空搜索',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(_settingsSearch.clear),
                ),
        ),
        onChanged: (_) =>
            setState(() => _settingsLevel = _SettingsLevel.overview),
      ),
    );
  }

  /// Displays the same three category destinations on phone and desktop.
  Widget _buildSettingsCategories() {
    final tokens = V7ThemeTokens.of(context);
    return V7CeramicCard(
      child: Column(
        children: [
          _buildSettingsCategoryTile(
            key: const Key('open-account-privacy-settings'),
            icon: Icons.admin_panel_settings_outlined,
            title: '账号与隐私',
            subtitle: '账号只读、剪贴板与本机记录',
            level: _SettingsLevel.accountAndPrivacy,
          ),
          Divider(height: 1, color: tokens.border),
          _buildSettingsCategoryTile(
            key: const Key('open-playback-focus-settings'),
            icon: Icons.play_circle_outline_rounded,
            title: '播放与专注',
            subtitle: '清晰度、播放器手势与专注模式',
            level: _SettingsLevel.playbackAndFocus,
          ),
          Divider(height: 1, color: tokens.border),
          _buildSettingsCategoryTile(
            key: const Key('open-appearance-application-settings'),
            icon: Icons.tune_rounded,
            title: '外观与应用',
            subtitle: '主题、权限、更新、缓存与版本',
            level: _SettingsLevel.appearanceAndApplication,
          ),
        ],
      ),
    );
  }

  /// Uses the exact settings rows in search results, with only matching sections.
  Widget _buildSettingsResults(
    AppUpdateController updateController,
    AppThemeModeController themeController,
  ) {
    final sections = [
      _buildAccountAndPrivacySection(),
      _buildPlaybackAndFocusSection(),
      _buildApplicationSection(updateController, themeController),
    ].where((section) => !section.isEmpty).toList();
    if (sections.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: Text('没有匹配的设置项目')),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < sections.length; index++) ...[
          if (index > 0) const SizedBox(height: 12),
          sections[index],
        ],
      ],
    );
  }

  /// Keeps one active category and gives desktop search and results separate panes.
  Widget _buildSettingsBody(
    AppUpdateController updateController,
    AppThemeModeController themeModeController,
  ) {
    final overview = _settingsLevel == _SettingsLevel.overview;
    final searching = _settingsSearch.text.trim().isNotEmpty;
    final section = switch (_settingsLevel) {
      _SettingsLevel.accountAndPrivacy => _buildAccountAndPrivacySection(),
      _SettingsLevel.playbackAndFocus => _buildPlaybackAndFocusSection(),
      _SettingsLevel.appearanceAndApplication => _buildApplicationSection(
        updateController,
        themeModeController,
      ),
      _SettingsLevel.overview =>
        searching
            ? _buildSettingsResults(updateController, themeModeController)
            : _buildSettingsCategories(),
    };
    final pageKey = Key(
      overview ? 'settings-overview-list' : 'settings-detail-page',
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide =
            constraints.maxWidth >= 1000 &&
            MediaQuery.textScalerOf(context).scale(16) <= 20;
        if (wide) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 228,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Column(
                      children: [
                        _buildSettingsSearchField(),
                        if (!overview || searching) ...[
                          const SizedBox(height: 12),
                          _buildSettingsCategories(),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: KeyedSubtree(
                    key: ValueKey(_settingsLevel),
                    child: SingleChildScrollView(
                      key: pageKey,
                      padding: const EdgeInsets.only(bottom: 16),
                      child: section,
                    ),
                  ),
                ),
              ],
            ),
          );
        }
        return KeyedSubtree(
          key: ValueKey(_settingsLevel),
          child: SingleChildScrollView(
            key: pageKey,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (overview) ...[
                  _buildSettingsSearchField(),
                  const SizedBox(height: 16),
                ],
                section,
              ],
            ),
          ),
        );
      },
    );
  }

  /// 返回当前层级对应的页面标题。
  String get _pageTitle {
    return switch (_settingsLevel) {
      _SettingsLevel.overview => '个性化设置',
      _SettingsLevel.accountAndPrivacy => '账号与隐私',
      _SettingsLevel.playbackAndFocus => '播放与专注',
      _SettingsLevel.appearanceAndApplication => '外观与应用',
    };
  }

  /// 二级页面收到返回操作时先回到设置首页，不立即退出整个设置路由。
  void _returnToSettingsOverview() {
    setState(() => _settingsLevel = _SettingsLevel.overview);
  }

  /// 处理系统返回键；仅在二级页面尚未弹出路由时切回设置首页。
  void _handleSettingsPop(bool didPop, Object? result) {
    if (!didPop && _settingsLevel != _SettingsLevel.overview) {
      _returnToSettingsOverview();
    }
  }

  /// 创建带分类首页和二级内容页的个性化设置页面。
  @override
  Widget build(BuildContext context) {
    final tokens = V7ThemeTokens.of(context);
    final AppUpdateController updateController =
        AppUpdateScope.maybeOf(context) ?? _fallbackUpdateController;
    final AppThemeModeController themeModeController =
        AppThemeModeScope.maybeOf(context) ?? _fallbackThemeModeController;
    if (!updateController.loaded && !updateController.checking) {
      unawaited(updateController.initialize(checkOnStart: false));
    }
    return PopScope<Object?>(
      canPop: _settingsLevel == _SettingsLevel.overview,
      onPopInvokedWithResult: _handleSettingsPop,
      child: Scaffold(
        backgroundColor: tokens.bg,
        appBar: AppBar(
          backgroundColor: tokens.bg,
          foregroundColor: tokens.text,
          leading: _settingsLevel == _SettingsLevel.overview
              ? null
              : IconButton(
                  key: const Key('settings-level-back-button'),
                  // 顶部返回函数回到设置首页，并保留本页已经加载的开关状态。
                  onPressed: _returnToSettingsOverview,
                  icon: const Icon(Icons.arrow_back_rounded),
                  tooltip: '返回设置首页',
                ),
          title: Text(_pageTitle),
        ),
        body: AdaptivePageFrame(
          maxWidth: 1160,
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _buildSettingsBody(updateController, themeModeController),
        ),
      ),
    );
  }

  /// Releases the search field and the settings page's own fallback controllers.
  @override
  void dispose() {
    AppBehaviorPreferencesService.changes.removeListener(
      _refreshLearningCompletedRetention,
    );
    _settingsSearch.dispose();
    _fallbackVisualController?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _fallbackUpdateController
      ..removeListener(_handleFallbackUpdateChanged)
      ..dispose();
    _fallbackThemeModeController
      ..removeListener(_handleFallbackThemeModeChanged)
      ..dispose();
    super.dispose();
  }
}
