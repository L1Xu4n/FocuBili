import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/focus_design.dart';
import 'focus_hover.dart';

/// 桌面端页面骨架组件库。
///
/// 设计语言（第四版）只有六条规则，所有页面都用同一套零件表达：
///
/// 1. **页头单独成行**：26px 标题 + 11.5px 元信息，右侧放页面级动作，
///    不放 AppBar，避免和窗口标题栏重复。
/// 2. **内容装进面板**：白底 + 1px 描边 + 14px 圆角 + 极浅贴地阴影，
///    层级靠描边而不是重阴影。
/// 3. **面板自带标题行**：15px 粗体标题 + 12px 说明 + 右侧操作，
///    页面里不再出现散落的 Text 当标题。
/// 4. **数值用等宽数字**：KPI 用 27px 等宽，列表里的时长右对齐等宽，
///    保证竖向扫视时数字不跳动。
/// 5. **交互元素统一 3 态**：默认（surface3）/ 悬停（surface2 + borderStrong）
///  / 选中（accentSoft + accent 描边），120ms 过渡。
/// 6. **密度按桌面来**：行高 56-64，内边距 20，块间距 12。

/// 页面页头。标题、元信息与页面级动作。
class FocusPageHeader extends StatelessWidget {
  /// 创建桌面页头；`actions` 右对齐，窄窗口自动换行到标题下方。
  const FocusPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actions = const <Widget>[],
    this.leading,
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    final Widget heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(title, style: FocusText.pageTitle.copyWith(color: palette.ink1)),
        if (subtitle != null) ...<Widget>[
          const SizedBox(height: 3),
          Text(subtitle!, style: FocusText.meta.copyWith(color: palette.ink3)),
        ],
      ],
    );
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final bool stacked = constraints.maxWidth < 620;
        final Widget actionRow = Wrap(
          spacing: FocusSpace.sm,
          runSpacing: FocusSpace.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: actions,
        );
        if (stacked) {
          return Padding(
            padding: const EdgeInsets.only(bottom: FocusSpace.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (leading != null) ...<Widget>[
                  leading!,
                  const SizedBox(height: 10),
                ],
                heading,
                if (actions.isNotEmpty) ...<Widget>[
                  const SizedBox(height: FocusSpace.md),
                  actionRow,
                ],
              ],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: FocusSpace.lg),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              if (leading != null) ...<Widget>[
                leading!,
                const SizedBox(width: 14),
              ],
              Expanded(child: heading),
              if (actions.isNotEmpty) ...<Widget>[
                const SizedBox(width: FocusSpace.lg),
                actionRow,
              ],
            ],
          ),
        );
      },
    );
  }
}

/// 内容面板：白底 + 1px 描边，可带标题行。
class FocusPanel extends StatelessWidget {
  /// 创建面板；`title` 为空时不渲染标题行。
  const FocusPanel({
    super.key,
    required this.child,
    this.title,
    this.description,
    this.icon,
    this.trailing,
    this.padding = const EdgeInsets.all(FocusSpace.xl),
    this.titlePadding = const EdgeInsets.fromLTRB(
      FocusSpace.xl,
      FocusSpace.lg,
      FocusSpace.lg,
      0,
    ),
    this.clip = false,
    this.fill = false,
  });

  final Widget child;
  final String? title;
  final String? description;
  final IconData? icon;
  final Widget? trailing;
  final EdgeInsets padding;
  final EdgeInsets titlePadding;
  final bool clip;

  /// 为真时面板撑满父级给到的高度，内容区成为可滚动区域。
  ///
  /// 桌面端整页列表用它把页面变成「固定页头 + 满高数据区」，避免条目少时
  /// 面板只包住内容、下方露出大片画布。
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    final Widget? titleRow = title == null
        ? null
        : Padding(
            padding: titlePadding,
            child: Row(
              children: <Widget>[
                if (icon != null) ...<Widget>[
                  Icon(icon, size: 17, color: palette.ink2),
                  const SizedBox(width: 7),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        title!,
                        style: FocusText.sectionTitle.copyWith(
                          color: palette.ink1,
                        ),
                      ),
                      if (description case final String text)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            text,
                            style: FocusText.meta.copyWith(color: palette.ink3),
                          ),
                        ),
                    ],
                  ),
                ),
                ?trailing,
              ],
            ),
          );
    final Widget body = fill
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (titleRow case final Widget row) row,
              Expanded(
                child: Padding(padding: padding, child: child),
              ),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (titleRow case final Widget row) row,
              Padding(padding: padding, child: child),
            ],
          );
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: FocusRadius.allLg,
        border: Border.all(color: palette.border),
        boxShadow: FocusShadow.level1,
      ),
      clipBehavior: clip ? Clip.antiAlias : Clip.none,
      child: body,
    );
  }
}

/// 分段控件的一个选项。
class FocusSegment<T> {
  /// 创建分段选项，`count` 用于右侧的计数徽标。
  const FocusSegment({required this.value, required this.label, this.count});

  final T value;
  final String label;
  final int? count;
}

/// 胶囊分段控件。Windows 11 的 Segmented，选中项是白底浮起的小块。
class FocusSegmented<T> extends StatelessWidget {
  /// 创建分段控件；`value` 为 null 表示「全部」这类无选中语义的选项。
  const FocusSegmented({
    super.key,
    required this.segments,
    required this.value,
    required this.onChanged,
  });

  final List<FocusSegment<T>> segments;
  final T? value;
  final ValueChanged<T>? onChanged;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: palette.surface3,
        borderRadius: FocusRadius.allMd,
        border: Border.all(color: palette.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (final FocusSegment<T> segment in segments)
            _SegmentButton<T>(
              segment: segment,
              selected: segment.value == value,
              palette: palette,
              onTap: onChanged == null ? null : () => onChanged!(segment.value),
            ),
        ],
      ),
    );
  }
}

class _SegmentButton<T> extends StatelessWidget {
  const _SegmentButton({
    required this.segment,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final FocusSegment<T> segment;
  final bool selected;
  final FocusPalette palette;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: onTap == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: FocusMotion.fast,
          curve: FocusMotion.curve,
          padding: const EdgeInsets.symmetric(
            horizontal: FocusSpace.md,
            vertical: 6,
          ),
          decoration: BoxDecoration(
            color: selected ? palette.surface : Colors.transparent,
            borderRadius: FocusRadius.allSm,
            border: Border.all(
              color: selected ? palette.border : Colors.transparent,
            ),
            boxShadow: selected ? FocusShadow.level1 : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                segment.label,
                style: FocusText.caption.copyWith(
                  color: selected ? palette.ink1 : palette.ink2,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
              if (segment.count != null) ...<Widget>[
                const SizedBox(width: 6),
                Text(
                  '${segment.count}',
                  style: FocusText.meta.copyWith(
                    color: selected ? palette.accent : palette.ink3,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// KPI 指标块：说明 + 数值 + 备注，可带彩色图标底。
class FocusMetricTile extends StatelessWidget {
  /// 创建指标块；放在 [FocusMetricRow] 里自动均分宽度。
  const FocusMetricTile({
    super.key,
    required this.label,
    required this.value,
    this.hint,
    this.icon,
    this.accent,
  });

  final String label;
  final String value;
  final String? hint;
  final IconData? icon;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    final Color tint = accent ?? palette.accent;
    return Container(
      padding: const EdgeInsets.fromLTRB(
        FocusSpace.lg,
        FocusSpace.md,
        FocusSpace.lg,
        FocusSpace.md,
      ),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: FocusRadius.allMd,
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              if (icon != null) ...<Widget>[
                Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: tint.withValues(alpha: 0.12),
                    borderRadius: const BorderRadius.all(Radius.circular(7)),
                  ),
                  child: Icon(icon, size: 13, color: tint),
                ),
                const SizedBox(width: 7),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: FocusText.caption.copyWith(color: palette.ink3),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: FocusText.numeric.copyWith(
              color: palette.ink1,
              fontSize: 24,
            ),
          ),
          if (hint != null) ...<Widget>[
            const SizedBox(height: 2),
            Text(
              hint!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: FocusText.meta.copyWith(color: palette.ink3),
            ),
          ],
        ],
      ),
    );
  }
}

/// 一行均分的指标块；窄窗口自动折成两列。
class FocusMetricRow extends StatelessWidget {
  /// 创建指标行，`children` 数量不超过 4 时视觉最稳。
  const FocusMetricRow({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final int perRow = constraints.maxWidth >= 760
            ? children.length
            : (constraints.maxWidth >= 420 ? 2 : 1);
        return Wrap(
          spacing: FocusSpace.md,
          runSpacing: FocusSpace.md,
          children: <Widget>[
            for (final Widget child in children)
              SizedBox(
                width:
                    (constraints.maxWidth - FocusSpace.md * (perRow - 1)) /
                    perRow,
                child: child,
              ),
          ],
        );
      },
    );
  }
}

/// 空态：图标 + 标题 + 说明 + 可选动作，居中但不铺满整屏。
class FocusEmptyState extends StatelessWidget {
  /// 创建空态块。
  const FocusEmptyState({
    super.key,
    required this.title,
    this.message,
    this.icon = Icons.inbox_rounded,
    this.action,
  });

  final String title;
  final String? message;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: FocusSpace.xl,
        vertical: FocusSpace.section,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: palette.surface3,
              borderRadius: FocusRadius.allLg,
            ),
            child: Icon(icon, size: 24, color: palette.ink3),
          ),
          const SizedBox(height: FocusSpace.md),
          Text(
            title,
            textAlign: TextAlign.center,
            style: FocusText.cardTitle.copyWith(color: palette.ink1),
          ),
          if (message != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              message!,
              textAlign: TextAlign.center,
              style: FocusText.caption.copyWith(color: palette.ink3),
            ),
          ],
          if (action != null) ...<Widget>[
            const SizedBox(height: FocusSpace.lg),
            action!,
          ],
        ],
      ),
    );
  }
}

/// 列表行容器：悬停时整行换底色，可点击、可选中。
class FocusListRow extends StatefulWidget {
  /// 创建列表行；`onTap` 为空时只作为静态行展示。
  const FocusListRow({
    super.key,
    required this.child,
    this.onTap,
    this.selected = false,
    this.padding = const EdgeInsets.symmetric(
      horizontal: FocusSpace.lg,
      vertical: FocusSpace.md,
    ),
    this.borderRadius,
  });

  final Widget child;
  final VoidCallback? onTap;
  final bool selected;
  final EdgeInsets padding;
  final BorderRadius? borderRadius;

  @override
  State<FocusListRow> createState() => _FocusListRowState();
}

class _FocusListRowState extends State<FocusListRow> {
  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    // 选中底色是静止层、悬停底色是单独一层淡入：整行不再做 decoration 补间，
    // 外层带阴影的卡片也就不会跟着逐帧重绘（浅色模式下的「闪两下」）。
    return FocusHoverSurface(
      baseColor: widget.selected ? palette.accentSoft : Colors.transparent,
      hoverColor: widget.selected ? palette.accentSoft : palette.surface2,
      borderRadius: widget.borderRadius ?? FocusRadius.allSm,
      padding: widget.padding,
      cursor: widget.onTap == null
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      onTap: widget.onTap,
      enabled: widget.onTap != null,
      builder: (BuildContext context, bool _) => widget.child,
    );
  }
}

/// 面板工具栏：搜索框 + 分段 + 动作，窄窗口自动折行。
class FocusToolbar extends StatelessWidget {
  /// 创建工具栏；`search` 建议放一个 [FocusSearchField]。
  const FocusToolbar({
    super.key,
    this.search,
    this.leading = const <Widget>[],
    this.trailing = const <Widget>[],
    this.wrap = false,
  });

  final Widget? search;
  final List<Widget> leading;
  final List<Widget> trailing;
  final bool wrap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final bool stacked = wrap || constraints.maxWidth < 720;
        if (stacked) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              ?search,
              if (search != null && (leading.isNotEmpty || trailing.isNotEmpty))
                const SizedBox(height: FocusSpace.md),
              if (leading.isNotEmpty || trailing.isNotEmpty)
                Wrap(
                  spacing: FocusSpace.md,
                  runSpacing: FocusSpace.sm,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[...leading, ...trailing],
                ),
            ],
          );
        }
        return Row(
          children: <Widget>[
            if (search != null)
              Expanded(
                flex: constraints.maxWidth > 900 ? 4 : 3,
                child: search!,
              ),
            if (search != null && leading.isNotEmpty)
              const SizedBox(width: FocusSpace.md),
            ...leading,
            const Spacer(),
            ...trailing,
          ],
        );
      },
    );
  }
}

/// 统一的桌面搜索框：白底、1px 描边、聚焦换成强调色。
class FocusSearchField extends StatelessWidget {
  /// 创建搜索框。
  const FocusSearchField({
    super.key,
    required this.controller,
    required this.hintText,
    this.onChanged,
    this.fieldKey,
    this.autofocus = false,
    this.fillColor,
    this.trailing,
  });

  final TextEditingController controller;
  final String hintText;
  final ValueChanged<String>? onChanged;
  final Key? fieldKey;
  final bool autofocus;
  final Color? fillColor;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    return TextField(
      key: fieldKey,
      controller: controller,
      autofocus: autofocus,
      onChanged: onChanged,
      style: FocusText.body.copyWith(color: palette.ink1),
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: fillColor ?? palette.surface2,
        hintText: hintText,
        hintStyle: FocusText.body.copyWith(color: palette.ink3),
        prefixIcon: Icon(Icons.search_rounded, size: 18, color: palette.ink3),
        suffixIcon: trailing,
        contentPadding: const EdgeInsets.symmetric(vertical: 11),
        border: OutlineInputBorder(
          borderRadius: FocusRadius.allMd,
          borderSide: BorderSide(color: palette.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: FocusRadius.allMd,
          borderSide: BorderSide(color: palette.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: FocusRadius.allMd,
          borderSide: BorderSide(color: palette.accent),
        ),
      ),
    );
  }
}

/// 状态胶囊：用于「学习中 / 已完成 / 未开始」这类状态标签。
class FocusStatusChip extends StatelessWidget {
  /// 创建状态胶囊；`color` 决定文字与底色（自动取 12% 透明度做底）。
  const FocusStatusChip({
    super.key,
    required this.label,
    required this.color,
    this.icon,
  });

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: FocusRadius.allPill,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(icon, size: 11, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: FocusText.meta.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// 细进度条：桌面列表里替代默认 LinearProgressIndicator。
class FocusProgressBar extends StatelessWidget {
  /// 创建 4px 高的圆角进度条。
  const FocusProgressBar({
    super.key,
    required this.value,
    this.color,
    this.height = 4,
  });

  final double value;
  final Color? color;
  final double height;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    return ClipRRect(
      borderRadius: FocusRadius.allPill,
      child: LinearProgressIndicator(
        value: value.clamp(0, 1),
        minHeight: height,
        backgroundColor: palette.surface3,
        valueColor: AlwaysStoppedAnimation<Color>(color ?? palette.accent),
      ),
    );
  }
}

/// 表格列头：11.5px、弱化、字间距略放大。
class FocusColumnHeader extends StatelessWidget {
  /// 创建列头行。
  const FocusColumnHeader({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: FocusSpace.lg,
        vertical: FocusSpace.sm,
      ),
      decoration: BoxDecoration(
        color: palette.surface2,
        border: Border(bottom: BorderSide(color: palette.border)),
      ),
      child: DefaultTextStyle.merge(
        style: FocusText.meta.copyWith(
          color: palette.ink3,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
        ),
        child: Row(children: children),
      ),
    );
  }
}

/// 页头动作按钮：图标 + 文字，选中态用强调色浅底。
class FocusHeaderButton extends StatelessWidget {
  /// 创建描边样式的页头按钮。
  const FocusHeaderButton({
    super.key,
    required this.icon,
    required this.label,
    this.onPressed,
    this.selected = false,
    this.buttonKey,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool selected;
  final Key? buttonKey;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    final Color foreground = onPressed == null
        ? palette.ink3
        : (selected ? palette.accent : palette.ink2);
    return Material(
      key: buttonKey,
      color: selected ? palette.accentSoft : palette.surface,
      borderRadius: FocusRadius.allMd,
      child: InkWell(
        onTap: onPressed,
        borderRadius: FocusRadius.allMd,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: FocusRadius.allMd,
            border: Border.all(
              color: selected ? palette.accent : palette.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: 15, color: foreground),
              const SizedBox(width: 6),
              Text(
                label,
                style: FocusText.caption.copyWith(
                  color: foreground,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 列表行内的小图标按钮：36×36，悬停出现浅底。
class FocusRowIconButton extends StatefulWidget {
  /// 创建行内图标按钮。
  const FocusRowIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onPressed,
    this.buttonKey,
    this.accent,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Key? buttonKey;
  final Color? accent;

  @override
  State<FocusRowIconButton> createState() => _FocusRowIconButtonState();
}

class _FocusRowIconButtonState extends State<FocusRowIconButton> {
  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    final Color foreground = widget.onPressed == null
        ? palette.borderStrong
        : (widget.accent ?? palette.ink2);
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: FocusHoverSurface(
        key: widget.buttonKey,
        hoverColor: palette.surface3,
        borderRadius: FocusRadius.allSm,
        cursor: widget.onPressed == null
            ? SystemMouseCursors.basic
            : SystemMouseCursors.click,
        onTap: widget.onPressed,
        enabled: widget.onPressed != null,
        builder: (BuildContext context, bool _) => SizedBox(
          width: 34,
          height: 34,
          child: Icon(widget.icon, size: 17, color: foreground),
        ),
      ),
    );
  }
}

/// 子页面页头的返回按钮。桌面窗口里子页会盖住一级导航，
/// 因此每个子页必须在页头提供一个明确的返回入口。
class FocusBackButton extends StatelessWidget {
  /// 创建 34×34 的圆形返回按钮。
  const FocusBackButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    return Tooltip(
      message: '返回',
      child: Material(
        color: palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: FocusRadius.allMd,
          side: BorderSide(color: palette.border),
        ),
        child: InkWell(
          onTap: onPressed,
          borderRadius: FocusRadius.allMd,
          child: SizedBox(
            width: 36,
            height: 36,
            child: Icon(
              Icons.arrow_back_rounded,
              size: 18,
              color: palette.ink2,
            ),
          ),
        ),
      ),
    );
  }
}

/// 一个配色方案选项：三枚色块预览 + 方案名，选中时用强调色描边。
///
/// 色块取自方案自己的中性骨架与默认强调色，和当前主题无关，
/// 这样在深色模式下也能一眼看出方案在浅色下长什么样之前先看对比。
class FocusSchemeOption extends StatelessWidget {
  /// 创建方案选项。
  const FocusSchemeOption({
    super.key,
    required this.scheme,
    required this.brightness,
    required this.selected,
    this.onTap,
  });

  /// 方案。
  final FocusScheme scheme;

  /// 用于取预览色块的明暗档位。
  final Brightness brightness;

  /// 是否当前选中。
  final bool selected;

  /// 点按回调；为空时不可点。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    final FocusPalette preview = scheme.paletteFor(brightness);
    final Color labelColor = selected ? palette.ink1 : palette.ink2;
    return Material(
      color: selected ? palette.accentSoft : palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: FocusRadius.allMd,
        side: BorderSide(
          color: selected ? palette.accent : palette.border,
          width: selected ? 1.5 : 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: FocusRadius.allMd,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final Widget swatches = Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  _Swatch(color: preview.canvas, bordered: true),
                  const SizedBox(width: 4),
                  _Swatch(color: preview.surface, bordered: true),
                  const SizedBox(width: 4),
                  _Swatch(color: scheme.defaultAccent),
                ],
              );
              final Widget label = Text(
                scheme.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: FocusText.meta.copyWith(
                  color: labelColor,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  fontSize: 11.5,
                ),
              );
              // 窄卡（「我的」里三列并排）走上下两行，宽卡（设置页整行）走单行。
              if (constraints.maxWidth >= 150) {
                return Row(
                  children: <Widget>[
                    swatches,
                    const SizedBox(width: FocusSpace.sm),
                    Expanded(child: label),
                    if (selected)
                      Icon(
                        Icons.check_circle_rounded,
                        size: 16,
                        color: palette.accent,
                      ),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      swatches,
                      if (selected) ...<Widget>[
                        const Spacer(),
                        Icon(
                          Icons.check_circle_rounded,
                          size: 14,
                          color: palette.accent,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 7),
                  label,
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 方案预览里的一枚方形色块。
class _Swatch extends StatelessWidget {
  const _Swatch({required this.color, this.bordered = false});

  final Color color;
  final bool bordered;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(3),
        border: bordered
            ? Border.all(
                color: FocusPalette.of(
                  context,
                ).borderStrong.withValues(alpha: 0.6),
              )
            : null,
      ),
    );
  }
}
