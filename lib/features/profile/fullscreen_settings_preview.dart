import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/layout/device_orientation_policy.dart';
import '../../core/theme/v7_palette.dart';
import '../../core/widgets/v7_surface.dart';
import '../../models/playback_preferences.dart';
import '../../platform/app_platform.dart';
import '../../services/windows_fullscreen_coordinator.dart';

/// 让设置预览使用真实全屏视口，离开时恢复原来的方向和桌面窗口状态。
Future<T?> showFullscreenSettingsPreview<T>({
  required BuildContext context,
  required AppPlatform platform,
  required WidgetBuilder builder,
  ThemeData? theme,
}) async {
  bool? wasFullscreen;
  bool? wasMaximized;
  final previewToken = Object();
  var acquiredWindowsFullscreen = false;
  final mobile = platform.isMobile;
  try {
    if (mobile) {
      await SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else if (platform == AppPlatform.windows) {
      try {
        acquiredWindowsFullscreen = await WindowsFullscreenCoordinator.instance
            .acquire(previewToken, checkExternalFullscreen: true);
      } catch (_) {
        // 原生窗口不可用时，仍允许打开应用内预览。
      }
    } else if (platform.isDesktop) {
      try {
        wasFullscreen = await windowManager.isFullScreen();
        wasMaximized = await windowManager.isMaximized();
        if (wasMaximized && !wasFullscreen) await windowManager.unmaximize();
        await windowManager.setFullScreen(true);
      } catch (_) {
        // 无原生窗口的组件检查仍可预览完整页面。
      }
    }
    if (!context.mounted) return null;
    return await Navigator.of(context).push<T>(
      MaterialPageRoute<T>(
        fullscreenDialog: true,
        builder: theme == null
            ? builder
            : (context) => Theme(
                data: theme,
                child: Builder(builder: builder),
              ),
      ),
    );
  } finally {
    if (mobile) {
      final view = WidgetsBinding.instance.platformDispatcher.views.first;
      await SystemChrome.setPreferredOrientations(
        DeviceOrientationPolicy.startupOrientations(
          logicalSize: DeviceOrientationPolicy.logicalSizeForView(view),
          isMobile: mobile,
        ),
      );
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    } else if (platform == AppPlatform.windows) {
      if (acquiredWindowsFullscreen) {
        try {
          await WindowsFullscreenCoordinator.instance.release(
            previewToken,
            dropOwnerOnFailure: true,
          );
        } catch (_) {
          // 窗口通道异常时仍保留预览路由的返回结果。
        }
      }
    } else if (platform.isDesktop && wasFullscreen != null) {
      try {
        await windowManager.setFullScreen(wasFullscreen);
        if (wasMaximized == true && !wasFullscreen) {
          await windowManager.maximize();
        }
      } catch (_) {
        // 窗口已退出时不再操作原生窗口。
      }
    }
  }
}

/// Read-only diagram of the configured touch zones before opening the editor.
class DoubleTapZonesPreview extends StatelessWidget {
  /// Uses the current settings, including whether edge seeking is enabled.
  const DoubleTapZonesPreview({
    super.key,
    required this.regions,
    required this.seekEnabled,
  });

  final DoubleTapRegions regions;
  final bool seekEnabled;

  /// Shows all three zones on a dark playback surface in either app theme.
  @override
  Widget build(BuildContext context) {
    final tokens = V7ThemeTokens.of(context);
    final left = (regions.leftWidth * 100).round();
    final right = (regions.rightWidth * 100).round();
    final divider = SizedBox(
      width: 1,
      height: 32,
      child: ColoredBox(color: tokens.onAccent.withValues(alpha: 0.2)),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 8),
      child: V7GlassBar(
        key: const Key('double-tap-zones-preview'),
        radius: 12,
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: Row(
          children: [
            _buildZone(
              seekEnabled
                  ? Icons.fast_rewind_rounded
                  : Icons.play_arrow_rounded,
              '左 $left%',
              seekEnabled ? '快退' : '播放或暂停',
              tokens,
            ),
            divider,
            _buildZone(
              Icons.play_arrow_rounded,
              '中 ${100 - left - right}%',
              '播放或暂停',
              tokens,
            ),
            divider,
            _buildZone(
              seekEnabled
                  ? Icons.fast_forward_rounded
                  : Icons.play_arrow_rounded,
              '右 $right%',
              seekEnabled ? '快进' : '播放或暂停',
              tokens,
            ),
          ],
        ),
      ),
    );
  }

  /// Pairs the gesture icon with its saved share of the video width.
  Widget _buildZone(
    IconData icon,
    String label,
    String action,
    V7ThemeTokens tokens,
  ) {
    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 18, color: Colors.white, semanticLabel: action),
          const SizedBox(height: 4),
          Text(
            label,
            textAlign: TextAlign.center,
            style: v7TabularFiguresStyle(
              TextStyle(fontSize: 11, color: tokens.onAccent),
            ),
          ),
        ],
      ),
    );
  }
}
