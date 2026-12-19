import 'package:flutter/material.dart';

import '../../core/layout/app_scroll_behavior.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/focus_design.dart';
import '../../core/widgets/focus_lift_card.dart';
import '../common/app_network_image.dart';

/// 「我的」页的横向内容条：标题 + 计数 + 查看全部，下面是可横向滚动的卡片。
///
/// B 站官方桌面客户端与 Windows 原生视频应用都是这个结构：一屏能看到
/// 一行封面，滚轮横向滑动，鼠标悬停给出播放暗示。旧版把每个入口做成
/// 一张大卡片、点进去再看列表，桌面端要多点一次才看得到内容。
class ProfileMediaSection extends StatelessWidget {
  const ProfileMediaSection({
    super.key,
    required this.title,
    required this.children,
    this.count,
    this.onMore,
    this.emptyHint,
    this.cardHeight = 172,
  });

  final String title;
  final int? count;
  final VoidCallback? onMore;

  /// 空态提示；为空表示没有数据时整块不显示。
  final String? emptyHint;
  final double cardHeight;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    if (children.isEmpty && emptyHint == null) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              title,
              style: FocusText.sectionTitle.copyWith(
                color: palette.ink1,
                fontSize: 16,
              ),
            ),
            if (count != null && count! > 0) ...<Widget>[
              const SizedBox(width: FocusSpace.sm),
              Text(
                '$count',
                style: FocusText.meta.copyWith(color: palette.ink3),
              ),
            ],
            const Spacer(),
            if (onMore != null)
              TextButton(
                onPressed: onMore,
                style: TextButton.styleFrom(
                  foregroundColor: palette.ink3,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text('查看全部'),
                    Icon(Icons.chevron_right_rounded, size: 16),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: FocusSpace.sm),
        if (children.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: FocusSpace.xl),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: FocusRadius.allLg,
              border: Border.all(color: palette.border),
            ),
            child: Text(
              emptyHint ?? '',
              style: FocusText.caption.copyWith(color: palette.ink3),
            ),
          )
        else
          SizedBox(
            height: cardHeight,
            child: HorizontalMouseScroll(
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(vertical: 2),
                itemCount: children.length,
                separatorBuilder: (BuildContext context, int index) =>
                    const SizedBox(width: FocusSpace.md),
                itemBuilder: (BuildContext context, int index) =>
                    children[index],
              ),
            ),
          ),
      ],
    );
  }
}

/// 单张视频卡片：16:9 封面 + 两行标题 + 一行元信息。
///
/// 与官方「历史记录」一致：封面右下角显示时长，标题下方显示 UP 主与时间。
class ProfileVideoCard extends StatefulWidget {
  const ProfileVideoCard({
    super.key,
    required this.coverUrl,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.durationLabel = '',
    this.progress,
    this.width,
    this.badge,
    this.opening = false,
  });

  final String coverUrl;
  final String title;
  final String subtitle;
  final String durationLabel;

  /// 0 到 1 的观看进度；为空表示不画进度条。
  final double? progress;

  /// 固定宽度；为空表示铺满父级（网格里的卡片用这种）。
  final double? width;
  final String? badge;
  final bool opening;
  final VoidCallback onTap;

  @override
  State<ProfileVideoCard> createState() => _ProfileVideoCardState();
}

class _ProfileVideoCardState extends State<ProfileVideoCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    final double? fixedWidth = widget.width;
    final Widget card = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _buildCover(context, palette),
        const SizedBox(height: FocusSpace.sm),
        // 固定两行高度：同一行卡片的标题行数不同时也能底对齐。
        SizedBox(
          height: 36,
          child: Text(
            widget.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: FocusText.caption.copyWith(
              color: _hovered ? palette.accent : palette.ink1,
              fontWeight: FontWeight.w600,
              height: 1.45,
            ),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          widget.subtitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: FocusText.meta.copyWith(color: palette.ink3),
        ),
      ],
    );
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        // 悬停时整卡上浮 + 柔和投影（与订阅、清单同一套浮态）。
        child: FocusLiftCard(
          hovered: _hovered,
          child: fixedWidth == null
              ? card
              : SizedBox(width: fixedWidth, child: card),
        ),
      ),
    );
  }

  /// 16:9 封面：固定宽度时按宽度换算高度，自适应宽度时用 AspectRatio。
  Widget _buildCover(BuildContext context, FocusPalette palette) {
    final double? fixedWidth = widget.width;
    final Widget stack = Stack(
      fit: StackFit.expand,
      children: <Widget>[
        if (widget.coverUrl.isEmpty)
          // 没有封面时不能只铺 surface3：官方浅色里它和画布同色，
          // 整张卡会变成「看不见的图 + 一行标题」。用描边 + 播放图标占位。
          DecoratedBox(
            decoration: BoxDecoration(
              color: palette.surface2,
              border: Border.all(color: palette.border),
              borderRadius: FocusRadius.allMd,
            ),
            child: Center(
              child: Icon(
                Icons.ondemand_video_outlined,
                size: 22,
                color: palette.ink3,
              ),
            ),
          )
        else
          AppNetworkImage(
            imageUrl: widget.coverUrl,
            httpHeaders: const <String, String>{
              'Referer': 'https://www.bilibili.com/',
            },
            fit: BoxFit.cover,
            memCacheWidth: fixedWidth == null ? 480 : (fixedWidth * 2).round(),
            errorWidget: (BuildContext context, String url, Object error) =>
                ColoredBox(color: palette.surface3),
          ),
        AnimatedContainer(
          duration: FocusMotion.fast,
          color: Colors.black.withValues(alpha: _hovered ? 0.26 : 0),
        ),
        if (_hovered)
          const Center(
            child: Icon(
              Icons.play_circle_fill_rounded,
              size: 40,
              color: Colors.white70,
            ),
          ),
        if (widget.opening)
          const ColoredBox(
            color: Colors.black45,
            child: Center(
              child: SizedBox.square(
                dimension: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        if (widget.badge != null)
          Positioned(
            left: 6,
            top: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: palette.accent,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                widget.badge!,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        if (widget.durationLabel.isNotEmpty)
          Positioned(
            right: 6,
            bottom: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.68),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                widget.durationLabel,
                style: const TextStyle(color: Colors.white, fontSize: 10.5),
              ),
            ),
          ),
        if (widget.progress != null)
          Align(
            alignment: Alignment.bottomCenter,
            child: LinearProgressIndicator(
              value: widget.progress!.clamp(0.0, 1.0),
              minHeight: 2.5,
              backgroundColor: Colors.white24,
              valueColor: AlwaysStoppedAnimation<Color>(palette.accent),
            ),
          ),
      ],
    );
    return AnimatedContainer(
      duration: FocusMotion.normal,
      decoration: BoxDecoration(
        borderRadius: FocusRadius.allMd,
        boxShadow: _hovered
            ? const <BoxShadow>[
                BoxShadow(
                  color: Color(0x26000000),
                  blurRadius: 14,
                  offset: Offset(0, 6),
                ),
              ]
            : const <BoxShadow>[],
      ),
      child: ClipRRect(
        borderRadius: FocusRadius.allMd,
        child: fixedWidth == null
            ? AspectRatio(aspectRatio: 16 / 9, child: stack)
            : SizedBox(
                width: fixedWidth,
                height: fixedWidth * 9 / 16,
                child: stack,
              ),
      ),
    );
  }
}

/// 收藏夹卡片：封面看最新一条收藏，角标显示条目数。
class ProfileFolderCard extends StatefulWidget {
  const ProfileFolderCard({
    super.key,
    required this.coverUrl,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.width,
    this.coverHeight,
  });

  final String coverUrl;
  final String title;
  final String subtitle;

  /// 固定宽度；为空表示铺满父级。
  final double? width;
  final double? coverHeight;
  final VoidCallback onTap;

  @override
  State<ProfileFolderCard> createState() => _ProfileFolderCardState();
}

class _ProfileFolderCardState extends State<ProfileFolderCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    final double? fixedWidth = widget.width;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: SizedBox(
          width: fixedWidth,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              AnimatedContainer(
                duration: FocusMotion.fast,
                decoration: BoxDecoration(
                  borderRadius: FocusRadius.allMd,
                  border: Border.all(
                    color: _hovered ? palette.accent : palette.border,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: FocusRadius.allMd,
                  child: _buildCover(palette),
                ),
              ),
              const SizedBox(height: FocusSpace.sm),
              Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: FocusText.caption.copyWith(
                  color: palette.ink1,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                widget.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: FocusText.meta.copyWith(color: palette.ink3),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 封面：固定尺寸时按尺寸铺满，自适应宽度时保持 16:9。
  Widget _buildCover(FocusPalette palette) {
    final Widget cover = widget.coverUrl.isEmpty
        ? DecoratedBox(
            decoration: BoxDecoration(
              color: palette.surface2,
              border: Border.all(color: palette.border),
              borderRadius: FocusRadius.allMd,
            ),
            child: Center(
              child: Icon(
                Icons.folder_special_outlined,
                size: 22,
                color: palette.ink3,
              ),
            ),
          )
        : Stack(
            fit: StackFit.expand,
            children: <Widget>[
              AppNetworkImage(
                imageUrl: widget.coverUrl,
                httpHeaders: const <String, String>{
                  'Referer': 'https://www.bilibili.com/',
                },
                fit: BoxFit.cover,
                memCacheWidth: widget.width == null
                    ? 480
                    : (widget.width! * 2).round(),
                errorWidget: (BuildContext context, String url, Object error) =>
                    ColoredBox(color: palette.surface3),
              ),
              ColoredBox(
                color: Colors.black.withValues(alpha: _hovered ? 0.3 : 0.14),
              ),
            ],
          );
    if (widget.width == null && widget.coverHeight == null) {
      return AspectRatio(aspectRatio: 16 / 9, child: cover);
    }
    return SizedBox(
      width: widget.width,
      height: widget.coverHeight ?? (widget.width ?? 240) * 9 / 16,
      child: cover,
    );
  }
}
