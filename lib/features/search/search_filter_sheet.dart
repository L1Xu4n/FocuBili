import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../../core/layout/adaptive_layout.dart';
import '../../core/theme/v7_palette.dart';
import '../../core/widgets/v7_surface.dart';

/// 限制筛选面板高度，固定关闭入口和操作区，让较长的条件单独滚动。
class SearchFilterSheet extends StatelessWidget {
  /// 接收筛选内容、底部操作和关闭回调，草稿与保存逻辑由搜索页管理。
  const SearchFilterSheet({
    super.key,
    required this.content,
    required this.onClose,
    this.actions,
    this.title = '筛选',
  });

  final Widget content;
  final Widget? actions;
  final VoidCallback onClose;
  final String title;

  /// Opens the same draft in a centered dialog or an inset mobile sheet.
  static Future<T?> show<T>(
    BuildContext context, {
    required WidgetBuilder builder,
  }) {
    const scrim = Color(0x66101725);
    if (AdaptiveLayout.usesWorkspace(MediaQuery.sizeOf(context))) {
      return showDialog<T>(
        context: context,
        barrierColor: scrim,
        builder: (context) => Dialog(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          constraints: const BoxConstraints.tightFor(width: 520),
          child: builder(context),
        ),
      );
    }
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      barrierColor: scrim,
      backgroundColor: Colors.transparent,
      constraints: const BoxConstraints(maxWidth: 720),
      builder: builder,
    );
  }

  /// 按键盘上方可用高度显示面板，保留外侧空隙与始终可见的关闭按钮。
  @override
  Widget build(BuildContext context) {
    final tokens = V7ThemeTokens.of(context);
    final radius = BorderRadius.circular(22);
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          8,
          0,
          8,
          8 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: LayoutBuilder(
          // 键盘占用高度已由外层扣除，剩余空间的 86% 用于筛选面板。
          builder: (BuildContext context, BoxConstraints constraints) {
            return ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: constraints.maxHeight * .86,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: radius,
                  boxShadow: tokens.sheetShadows,
                ),
                child: ClipRRect(
                  borderRadius: radius,
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                    child: Material(
                      color: tokens.surface.withValues(alpha: .96),
                      child: ChipTheme(
                        data: ChipTheme.of(context).copyWith(
                          backgroundColor: tokens.surfaceSubtle,
                          selectedColor: tokens.accentSoft,
                          side: BorderSide(color: tokens.border),
                          shape: const StadiumBorder(),
                        ),
                        child: Column(
                          key: const Key('search-filter-sheet'),
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Padding(
                              padding: const EdgeInsets.only(
                                left: 20,
                                right: 8,
                              ),
                              child: Row(
                                children: <Widget>[
                                  Expanded(
                                    child: V7SectionHeader(
                                      title: title,
                                      icon: Icons.tune_rounded,
                                    ),
                                  ),
                                  IconButton(
                                    key: const Key('close-search-filter'),
                                    tooltip: '关闭筛选',
                                    onPressed: onClose,
                                    icon: const Icon(Icons.close_rounded),
                                  ),
                                ],
                              ),
                            ),
                            Flexible(
                              child: SingleChildScrollView(
                                key: const Key('search-filter-scroll'),
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  12,
                                  20,
                                  20,
                                ),
                                child: content,
                              ),
                            ),
                            if (actions != null) ...[
                              Divider(height: 1, color: tokens.border),
                              Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  12,
                                  20,
                                  16,
                                ),
                                child: actions,
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
