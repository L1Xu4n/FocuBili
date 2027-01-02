import 'package:flutter/material.dart';

import '../../core/theme/focus_palette.dart';
import '../../services/playback_preferences_service.dart';

/// 播放页外观模式（顶栏 `☰` 与设置页共用同一份状态）。
enum PlayerThemeMode {
  /// 跟随系统亮暗。
  followSystem,

  /// 浅色右栏。
  light,

  /// 深色右栏（官方默认）。
  dark,
}

/// 当前播放页外观模式。
final ValueNotifier<PlayerThemeMode> playerThemeMode =
    ValueNotifier<PlayerThemeMode>(PlayerThemeMode.dark);

/// 播放页右栏的明暗状态。
///
/// 由 [playerThemeMode] 派生：`dark` → true，`light` → false，
/// `followSystem` → 取系统亮度。**不影响全局主题**：看视频时右栏是深是浅，
/// 与主界面的明暗彼此独立。
final ValueNotifier<bool> playerPageDark = ValueNotifier<bool>(true);

/// 最近一次读到的系统亮度（没有 context 时也要能算出跟随结果）。
Brightness _systemBrightness = Brightness.dark;

/// 按模式刷新 [playerPageDark]；`followSystem` 时用系统亮度。
void applyPlayerThemeMode(
  PlayerThemeMode mode, {
  Brightness? systemBrightness,
}) {
  if (systemBrightness != null) {
    _systemBrightness = systemBrightness;
  } else {
    // 平台派发器在测试与桌面端都可用。
    _systemBrightness =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
  }
  playerThemeMode.value = mode;
  playerPageDark.value = switch (mode) {
    PlayerThemeMode.dark => true,
    PlayerThemeMode.light => false,
    PlayerThemeMode.followSystem => _systemBrightness == Brightness.dark,
  };
}

/// 切换并持久化播放页外观（顶栏 `☰` 与设置页都调它，双方实时同步）。
Future<void> setPlayerThemeMode(PlayerThemeMode mode) async {
  applyPlayerThemeMode(mode);
  await const PlaybackPreferencesService().savePlayerThemeMode(mode);
}

/// 启动时从本地读取一次，避免每次进播放页都闪一下默认深色。
Future<void> loadPlayerThemeModeFromStorage() async {
  final PlayerThemeMode mode = await const PlaybackPreferencesService()
      .loadPlayerThemeMode();
  applyPlayerThemeMode(mode);
}

/// 系统亮暗变化：只有 `followSystem` 才跟着变。
void handleSystemBrightnessChanged(Brightness brightness) {
  if (playerThemeMode.value != PlayerThemeMode.followSystem) return;
  applyPlayerThemeMode(
    PlayerThemeMode.followSystem,
    systemBrightness: brightness,
  );
}

/// 兼容旧调用：在「浅色 / 深色」之间切换（跟随系统会被视为深色）。
void togglePlayerPageDark() {
  final bool next = !playerPageDark.value;
  applyPlayerThemeMode(next ? PlayerThemeMode.dark : PlayerThemeMode.light);
}

/// 播放页右栏实际使用的调色板。
///
/// 右栏内容由 State 方法构建（不是在深色 Theme 的 context 里取色），
/// 直接 `FocusPalette.of(context)` 会拿到主界面的浅色骨架，
/// 结果就是「深色底 + 白色关注按钮 + 浅色 hover 行」的错位。
/// 这里按右栏明暗显式返回对应骨架。
FocusPalette playerPanePaletteOf(BuildContext context) =>
    playerPageDark.value ? FocusScheme.biliDark : FocusPalette.of(context);

/// 播放器内弹出菜单的统一外观：暗色半透明 + 1px 细描边 + 8dp 圆角。
///
/// 默认 Material 菜单是纯白卡片，在深色控制条上会暴露「移动端控件」的观感；
/// 这里统一成 PC 播放器的暗色浮层，字号和行高都收紧到桌面尺寸。
PopupMenuThemeData playerPopupMenuTheme(BuildContext context) {
  return PopupMenuThemeData(
    color: const Color(0xEB14161A),
    elevation: 0,
    surfaceTintColor: Colors.transparent,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: const BorderSide(color: Color(0x1FFFFFFF)),
    ),
    textStyle: const TextStyle(fontSize: 12.5, color: Color(0xFFF1F2F3)),
    menuPadding: const EdgeInsets.symmetric(vertical: 4),
  );
}
