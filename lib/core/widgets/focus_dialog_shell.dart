import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/focus_design.dart';

/// 桌面端居中弹窗外壳。
///
/// 手机端用底部抽屉（`showModalBottomSheet`）很自然，但在 Windows 上会变成
/// 一条从底边顶出来的「半屏纸片」：拖拽把手、全宽按钮、贴底操作区都是手机
/// 手势语言。桌面弹窗应该是居中卡片：固定标题栏 + 可滚动正文 + 右下操作区。
class FocusDialogShell extends StatelessWidget {
  /// 创建弹窗外壳；[content] 自行滚动，[actions] 固定在底部。
  const FocusDialogShell({
    super.key,
    required this.title,
    required this.onClose,
    required this.content,
    this.actions,
    this.subtitle,
    this.width = 560,
    this.maxHeightFactor = 0.82,
    this.closeKey,
    this.contentPadding = const EdgeInsets.fromLTRB(
      FocusSpace.xl,
      FocusSpace.md,
      FocusSpace.xl,
      FocusSpace.xl,
    ),
  });

  final String title;
  final String? subtitle;
  final Widget content;
  final Widget? actions;
  final VoidCallback onClose;
  final double width;
  final double maxHeightFactor;

  /// 关闭按钮的 key（测试与无障碍定位用）。
  final Key? closeKey;
  final EdgeInsets contentPadding;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    final Size screen = MediaQuery.sizeOf(context);
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(FocusSpace.xl),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: width,
          maxHeight: screen.height * maxHeightFactor,
        ),
        child: Material(
          color: palette.surface,
          elevation: 18,
          shadowColor: Colors.black.withValues(alpha: 0.35),
          surfaceTintColor: Colors.transparent,
          borderRadius: BorderRadius.circular(FocusRadius.lg),
          clipBehavior: Clip.antiAlias,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(FocusRadius.lg),
              border: Border.all(color: palette.border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    FocusSpace.xl,
                    FocusSpace.lg,
                    FocusSpace.md,
                    FocusSpace.sm,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              title,
                              style: FocusText.sectionTitle.copyWith(
                                color: palette.ink1,
                                fontSize: 16,
                              ),
                            ),
                            if (subtitle != null) ...<Widget>[
                              const SizedBox(height: 4),
                              Text(
                                subtitle!,
                                style: FocusText.meta.copyWith(
                                  color: palette.ink3,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      IconButton(
                        key: closeKey,
                        tooltip: '关闭',
                        onPressed: onClose,
                        iconSize: 18,
                        visualDensity: VisualDensity.compact,
                        color: palette.ink3,
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                Container(height: 1, color: palette.border),
                Flexible(
                  child: SingleChildScrollView(
                    padding: contentPadding,
                    child: content,
                  ),
                ),
                if (actions != null) ...<Widget>[
                  Container(height: 1, color: palette.border),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      FocusSpace.xl,
                      FocusSpace.md,
                      FocusSpace.xl,
                      FocusSpace.lg,
                    ),
                    child: actions,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 打开一个桌面居中弹窗，返回值为 `Navigator.pop` 的结果。
///
/// 桌面端统一「淡入 + 轻微放大」，不做手机式从底部滑入；全局路由（含导航栏）
/// 不参与转场，所以弹窗打开时左侧导航栏不会跟着抖动。
Future<T?> showFocusDesktopDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  String barrierLabel = '关闭弹窗',
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: barrierLabel,
    barrierColor: const Color(0x99000000),
    transitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (BuildContext context, _, _) => builder(context),
    transitionBuilder:
        (
          BuildContext context,
          Animation<double> animation,
          Animation<double> secondaryAnimation,
          Widget child,
        ) {
          final Animation<double> curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.96, end: 1).animate(curved),
              child: child,
            ),
          );
        },
  );
}
