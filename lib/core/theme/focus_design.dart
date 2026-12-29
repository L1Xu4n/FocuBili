import 'package:flutter/material.dart';

/// 桌面端设计令牌。
///
/// 所有颜色、间距、圆角和字号只在这里定义一次，页面不要再写死色值。
/// 取值与 `design/FocuBili-UI-设计语言与高保真稿.html` 中的 CSS 变量一一对应。
abstract final class FocusColors {
  /// 窗口底色。比卡片更暗一档，白卡片才有层次。
  static const Color canvas = Color(0xFFF6F7FA);

  /// 卡片与面板底色。
  static const Color surface = Color(0xFFFFFFFF);

  /// 次级面板底色，用于输入框、列表 hover。
  static const Color surface2 = Color(0xFFFAFBFD);

  /// 三级底色，用于标签、未选中分段控件。
  static const Color surface3 = Color(0xFFF2F4F9);

  /// 常规描边。桌面端层级靠 1px 边框表达，不靠阴影。
  static const Color border = Color(0xFFE6E9F1);

  /// 强调描边，用于输入框聚焦和可交互卡片 hover。
  static const Color borderStrong = Color(0xFFD6DBE7);

  /// 主文字。
  static const Color ink1 = Color(0xFF1A2030);

  /// 次要文字。
  static const Color ink2 = Color(0xFF4B5468);

  /// 弱化文字与占位符。
  static const Color ink3 = Color(0xFF7A8398);

  /// 导航与标题用的深靛蓝。
  static const Color primary = Color(0xFF2F3B63);

  /// 深靛蓝 hover 态。
  static const Color primaryHover = Color(0xFF3A4875);

  /// 浅靛蓝底，用于选中项背景。
  static const Color primarySoft = Color(0xFFEDF0F8);

  /// 可交互主色：按钮、进度条、链接、选中态。
  static const Color accent = Color(0xFF4C5FD7);

  /// Focus Cyan-Blue 主蓝（`RGB(0,174,236)`）：主按钮、激活图标、进度条。
  static const Color cyanBlue = Color(0xFF00AEEC);

  /// 主蓝 hover 态。
  static const Color cyanBlueHover = Color(0xFF0098D1);

  /// 主蓝 pressed 态。
  static const Color cyanBluePressed = Color(0xFF0086B8);

  /// 浅色状态胶囊底（蓝 12% 铺在白卡片上）。
  static const Color cyanBlueSoft = Color(0xFFE6F7FD);

  /// 深色状态胶囊底（蓝 16%）。
  static const Color cyanBlueSoftDark = Color(0x2900AEEC);

  /// 深色列表当前行底色（蓝 12%）。
  static const Color cyanBlueRowDark = Color(0x1F00AEEC);

  /// 深色列表当前行描边（蓝 35%）。
  static const Color cyanBlueBorderDark = Color(0x5900AEEC);

  /// 桌面端官方色阶（浅色）：画布纯白、导航浅灰、功能卡片淡灰。
  static const Color shellCanvasLight = Color(0xFFFFFFFF);
  static const Color shellRailLight = Color(0xFFF6F7F8);
  static const Color shellCardLight = Color(0xFFF7F8FA);
  static const Color shellNestedLight = Color(0xFFFFFFFF);
  static const Color shellHoverLight = Color(0xFFEFF0F2);
  static const Color shellInputLight = Color(0xFFF1F2F3);
  static const Color shellBorderLight = Color(0x0F000000);
  static const Color shellBorderStrongLight = Color(0x1F000000);

  /// 桌面端官方色阶（深色）：画布 #17181A、导航 #1F2023、卡片 #222429。
  static const Color shellCanvasDark = Color(0xFF17181A);
  static const Color shellRailDark = Color(0xFF1F2023);
  static const Color shellCardDark = Color(0xFF222429);
  static const Color shellNestedDark = Color(0xFF1C1E22);
  static const Color shellHoverDark = Color(0xFF2A2D34);
  static const Color shellInputDark = Color(0xFF26282C);
  static const Color shellBorderDark = Color(0x14FFFFFF);
  static const Color shellBorderStrongDark = Color(0x29FFFFFF);

  /// B 站品牌粉。只用于标识「这是 B 站的内容」，不用于按钮和进度。
  static const Color pink = Color(0xFFFB5A88);

  /// 粉色浅底，用于 UP 徽标、合集标签背景。
  static const Color pinkSoft = Color(0xFFFFF0F4);

  /// 完成、成功。
  static const Color ok = Color(0xFF1E9E6A);

  /// 成功浅底。
  static const Color okSoft = Color(0xFFEAF8F2);

  /// 警示，用于「会员专属」「受权限限制」。
  static const Color warn = Color(0xFFC77A16);

  /// 错误。
  static const Color danger = Color(0xFFD14343);

  /// 播放器深色背景。
  static const Color playerCanvas = Color(0xFF0E121B);

  /// 播放器面板底色。
  static const Color playerSurface = Color(0xFF161B26);

  /// 播放器区域描边。
  static const Color playerBorder = Color(0xFF252C3B);

  /// 播放器主文字。
  static const Color playerInk = Color(0xFFE8ECF4);

  /// 播放器次要文字。
  static const Color playerInkDim = Color(0xFF96A0B5);

  /// 深色模式下的窗口底色。
  static const Color darkCanvas = Color(0xFF12161F);

  /// 深色模式下的卡片底色。
  static const Color darkSurface = Color(0xFF1A202B);

  /// 深色模式下的描边。
  static const Color darkBorder = Color(0xFF2A3140);

  /// 深色模式下的主文字。
  static const Color darkInk1 = Color(0xFFE9EDF5);

  /// 深色模式下的次要文字。
  static const Color darkInk2 = Color(0xFFAEB8C9);

  // ---- 深色骨架（PC_UI_OPTIMIZATION_SPEC §1.2）----
  // 顶层标题栏与主画布、导航 Rail、卡片、次级胶囊各差一档，
  // 层级靠这点明度差表达，不再额外堆阴影。

  /// 深色：顶部标题栏 / 主画布背景。
  static const Color deepCanvas = Color(0xFF17181A);

  /// 深色：左侧导航 Rail / 右侧固定抽屉。
  static const Color deepRail = Color(0xFF1F2023);

  /// 深色：卡片容器底色。
  static const Color deepSurface = Color(0xFF222429);

  /// 深色：卡片 hover / 次级胶囊。
  static const Color deepSurface2 = Color(0xFF2A2D34);

  /// 深色：标签与更高一档的胶囊。
  static const Color deepSurface3 = Color(0xFF2C2F36);

  /// 深色：内嵌输入框底部。
  static const Color deepInput = Color(0xFF1A1C20);

  /// 深色：细描边与分割线（白 8%）。
  static const Color deepBorder = Color(0xFF2B2D31);

  /// 深色：更强一档的描边。
  static const Color deepBorderStrong = Color(0xFF3A3D42);

  /// 深色：主文本 / 次文本 / 弱文本。
  static const Color deepInk1 = Color(0xFFF1F2F3);
  static const Color deepInk2 = Color(0xFF9499A0);
  static const Color deepInk3 = Color(0xFF61666D);
}

/// 间距刻度。桌面端默认密度比移动端紧一档。
abstract final class FocusSpace {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double section = 28;
  static const double page = 24;
}

/// 圆角刻度。
abstract final class FocusRadius {
  static const double sm = 6;
  static const double md = 10;
  static const double lg = 14;
  static const double xl = 18;
  static const double pill = 999;

  static const BorderRadius allSm = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius allMd = BorderRadius.all(Radius.circular(md));
  static const BorderRadius allLg = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius allXl = BorderRadius.all(Radius.circular(xl));
  static const BorderRadius allPill = BorderRadius.all(Radius.circular(pill));
}

/// 字号与字重。13-14px 正文配合 1.65 行高是桌面阅读的舒适区。
abstract final class FocusText {
  /// 页面主标题。
  static const TextStyle pageTitle = TextStyle(
    fontSize: 26,
    height: 1.35,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.2,
  );

  /// 区块标题。
  static const TextStyle sectionTitle = TextStyle(
    fontSize: 15,
    height: 1.4,
    fontWeight: FontWeight.w700,
  );

  /// 卡片标题。
  static const TextStyle cardTitle = TextStyle(
    fontSize: 14,
    height: 1.5,
    fontWeight: FontWeight.w600,
  );

  /// 正文。
  static const TextStyle body = TextStyle(fontSize: 13.5, height: 1.65);

  /// 次要说明。
  static const TextStyle caption = TextStyle(fontSize: 12, height: 1.6);

  /// 元信息与计数。
  static const TextStyle meta = TextStyle(fontSize: 11.5, height: 1.5);

  /// 数值展示，等宽数字避免跳动。
  static const TextStyle numeric = TextStyle(
    fontSize: 27,
    height: 1.2,
    fontWeight: FontWeight.w700,
    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
  );
}

/// 阴影。桌面端只有浮层（弹窗、下拉、悬浮卡）才允许出现阴影。
abstract final class FocusShadow {
  /// 贴地阴影，用于可 hover 的卡片。
  static const List<BoxShadow> level1 = <BoxShadow>[
    BoxShadow(color: Color(0x0D171F38), blurRadius: 2, offset: Offset(0, 1)),
  ];

  /// 浮层阴影，用于对话框和下拉面板。
  static const List<BoxShadow> level2 = <BoxShadow>[
    BoxShadow(color: Color(0x1A171F38), blurRadius: 24, offset: Offset(0, 8)),
    BoxShadow(color: Color(0x0F171F38), blurRadius: 6, offset: Offset(0, 2)),
  ];
}

/// 布局断点。与原 `AdaptiveLayout` 保持兼容，另加桌面三栏阈值。
abstract final class FocusLayout {
  /// 低于此宽度走单栏移动布局。
  static const double workspace = 900;

  /// 从 900 起展开左侧导航文字。
  static const double expandedNavigation = 1024;

  /// 从 1040 起挂载右侧学习清单一栏。
  ///
  /// 1180 会把 1080 宽的窗口挡在门外（1080 是 1080p 屏的常用窗口宽度），
  /// 而三栏在 1040 时中栏仍有约 660，足够放下继续学习卡与 KPI。
  static const double rightRail = 1040;

  /// 左侧一体式导航栏宽度（官方 PC 端为 64dp）。
  static const double railWidth = 64;
  static const double railExpandedWidth = 200;

  /// 顶部标题栏高度（与导航栏顶部返回区等高，对齐官方 PC 端的 64dp）。
  static const double titleBarHeight = 64;

  /// 右侧学习清单固定宽度。
  static const double rightRailWidth = 300;

  /// 主内容区最大宽度，避免超宽屏拉成一条。
  static const double contentMaxWidth = 1080;

  /// 判断是否启用三栏桌面布局。
  static bool usesThreePane(Size size) =>
      size.width >= rightRail && size.width > size.height;

  /// 判断是否启用桌面工作台（左侧导航）。
  static bool usesWorkspace(Size size) =>
      size.width >= workspace && size.width > size.height;
}

/// 动效时长。桌面端反馈要快，超过 200ms 会显得拖沓。
abstract final class FocusMotion {
  /// 悬停、按下等即时反馈。
  static const Duration fast = Duration(milliseconds: 120);

  /// 面板展开、切换。
  static const Duration normal = Duration(milliseconds: 180);

  /// 页面级过渡。
  static const Duration slow = Duration(milliseconds: 260);

  /// 统一缓动曲线。
  static const Curve curve = Curves.easeOutCubic;
}
