import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/focus_design.dart';
import '../../models/learning_list_entry.dart';
import '../common/app_network_image.dart';
import '../common/workspace_layout_controller.dart';

/// 首页「继续学习」大卡。
///
/// 与参考图相比补了三件事：
/// 1. 封面回到 16:9 真实比例，而不是字卡；
/// 2. 进度、剩余时长、上次学习时间分三处显示，不让信息挤在一行；
/// 3. 主按钮只有一个，其余动作降级为文字按钮。
class FocusContinueCard extends StatefulWidget {
  const FocusContinueCard({
    super.key,
    required this.entry,
    required this.loading,
    required this.onContinue,
    required this.onOpenList,
    this.onOpenSearch,
  });

  /// 当前要继续的任务；为空表示清单里没有未完成项。
  final LearningListEntry? entry;

  /// 是否仍在读取本机清单。
  final bool loading;

  /// 继续学习。
  final VoidCallback onContinue;

  /// 打开完整清单。
  final VoidCallback onOpenList;

  /// 清单为空时引导去搜索。
  final VoidCallback? onOpenSearch;

  @override
  State<FocusContinueCard> createState() => _FocusContinueCardState();
}

class _FocusContinueCardState extends State<FocusContinueCard> {
  bool _hovered = false;

  /// 把秒数格式化为 `分:秒` 或 `时:分:秒`。
  static String _format(Duration value) {
    final int seconds = value.inSeconds.clamp(0, 24 * 60 * 60);
    final int hours = seconds ~/ 3600;
    final int minutes = (seconds % 3600) ~/ 60;
    final int rest = seconds % 60;
    return hours > 0
        ? '$hours:${minutes.toString().padLeft(2, '0')}:${rest.toString().padLeft(2, '0')}'
        : '$minutes:${rest.toString().padLeft(2, '0')}';
  }

  /// 相对时间：桌面用户更关心「多久没看了」而不是精确时间戳。
  static String _relative(DateTime time) {
    final Duration gap = DateTime.now().difference(time);
    if (gap.inMinutes < 1) return '刚刚';
    if (gap.inHours < 1) return '${gap.inMinutes} 分钟前';
    if (gap.inDays < 1) return '${gap.inHours} 小时前';
    if (gap.inDays < 30) return '${gap.inDays} 天前';
    return '${time.month} 月 ${time.day} 日';
  }

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    // 三个状态的 key 与既有测试和主框架刷新逻辑保持一致。
    final Key cardKey = widget.loading
        ? const Key('continue-learning-loading')
        : (widget.entry == null
              ? const Key('continue-learning-empty')
              : const Key('continue-learning-card'));
    return Container(
      key: cardKey,
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: FocusRadius.allLg,
        border: Border.all(color: palette.border),
      ),
      padding: const EdgeInsets.all(FocusSpace.lg),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          // 封面宽度可在「设置 → 界面布局」调整；窄屏（单栏手机/分屏）固定收窄，
          // 避免文字列被挤到 200px 以内。
          final double preferred = WorkspaceLayoutScope.preferencesOf(
            context,
          ).continueCoverWidth;
          final double coverWidth = constraints.maxWidth < 560
              ? 120
              : preferred;
          if (widget.loading) {
            return _buildLoading(palette, coverWidth);
          }
          final LearningListEntry? entry = widget.entry;
          if (entry == null) {
            return _buildEmpty(palette, coverWidth);
          }
          return _buildContent(context, palette, entry, coverWidth);
        },
      ),
    );
  }

  /// 读取中：保留卡片高度，避免内容出现时页面跳动。
  Widget _buildLoading(FocusPalette palette, double coverWidth) {
    // 不锁死行高：文案在窄卡或大字模式下会换行，固定 112 会直接溢出。
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Container(
          width: coverWidth,
          height: coverWidth * 9 / 16,
          decoration: BoxDecoration(
            color: palette.surface3,
            borderRadius: FocusRadius.allMd,
          ),
        ),
        const SizedBox(width: FocusSpace.lg),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Container(
                height: 14,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: palette.surface3,
                  borderRadius: FocusRadius.allSm,
                ),
              ),
              const SizedBox(height: FocusSpace.sm),
              Container(
                height: 14,
                width: 220,
                decoration: BoxDecoration(
                  color: palette.surface3,
                  borderRadius: FocusRadius.allSm,
                ),
              ),
              const SizedBox(height: FocusSpace.lg),
              Row(
                children: <Widget>[
                  const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: FocusSpace.sm),
                  Text(
                    '正在读取学习清单…',
                    style: FocusText.caption.copyWith(color: palette.ink3),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 空态：不摆空插图，直接给出下一步动作。
  Widget _buildEmpty(FocusPalette palette, double coverWidth) {
    // 不锁死行高：文案在窄卡或大字模式下会换行，固定 112 会直接溢出。
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Container(
          width: coverWidth,
          height: coverWidth * 9 / 16,
          decoration: BoxDecoration(
            color: palette.surface3,
            borderRadius: FocusRadius.allMd,
          ),
          child: Icon(
            Icons.play_circle_outline_rounded,
            size: 30,
            color: palette.ink3,
          ),
        ),
        const SizedBox(width: FocusSpace.lg),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Text(
                '还没有正在学的视频',
                style: FocusText.sectionTitle.copyWith(color: palette.ink1),
              ),
              const SizedBox(height: FocusSpace.xs),
              Text(
                '搜索一个视频，加入学习清单后就会出现在这里。',
                style: FocusText.caption.copyWith(color: palette.ink3),
              ),
              const SizedBox(height: FocusSpace.md),
              Wrap(
                spacing: FocusSpace.sm,
                runSpacing: FocusSpace.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  if (widget.onOpenSearch != null)
                    FilledButton.icon(
                      onPressed: widget.onOpenSearch,
                      icon: const Icon(Icons.search_rounded, size: 18),
                      label: const Text('去找视频'),
                    ),
                  TextButton(
                    onPressed: widget.onOpenList,
                    child: const Text('打开清单'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 主体：封面 + 信息 + 进度 + 动作。
  Widget _buildContent(
    BuildContext context,
    FocusPalette palette,
    LearningListEntry entry,
    double coverWidth,
  ) {
    final double progress = entry.duration > Duration.zero
        ? (entry.position.inMilliseconds / entry.duration.inMilliseconds).clamp(
            0.0,
            1.0,
          )
        : 0.0;
    final Duration remaining = entry.duration - entry.position;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _buildCover(palette, entry, coverWidth),
          const SizedBox(width: FocusSpace.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    _Pill(
                      label: entry.status.label,
                      color: entry.status == LearningListStatus.completed
                          ? FocusColors.ok
                          : palette.accent,
                    ),
                    const SizedBox(width: FocusSpace.sm),
                    if (entry.partPageNumber > 0)
                      Text(
                        'P${entry.partPageNumber}',
                        style: FocusText.meta.copyWith(color: palette.ink3),
                      ),
                    const Spacer(),
                    Text(
                      '上次 ${_relative(entry.updatedAt)}',
                      style: FocusText.meta.copyWith(color: palette.ink3),
                    ),
                  ],
                ),
                const SizedBox(height: FocusSpace.sm),
                Text(
                  entry.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: FocusText.sectionTitle.copyWith(
                    color: palette.ink1,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: FocusSpace.xxs),
                Text(
                  <String>[
                    if (entry.ownerName.isNotEmpty) entry.ownerName,
                    if (entry.partTitle.isNotEmpty) entry.partTitle,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: FocusText.caption.copyWith(color: palette.ink3),
                ),
                const SizedBox(height: FocusSpace.md),
                _buildProgress(palette, entry, progress, remaining),
                const SizedBox(height: FocusSpace.md),
                Wrap(
                  spacing: FocusSpace.sm,
                  runSpacing: FocusSpace.sm,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    FilledButton.icon(
                      key: const Key('home-continue-learning'),
                      onPressed: widget.onContinue,
                      icon: const Icon(Icons.play_arrow_rounded, size: 20),
                      label: const Text('继续学习'),
                    ),
                    TextButton(
                      key: const Key('home-open-learning-list'),
                      onPressed: widget.onOpenList,
                      child: const Text('查看清单'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 16:9 封面。悬停时加深遮罩并浮出播放键，暗示「点这里能播」。
  Widget _buildCover(
    FocusPalette palette,
    LearningListEntry entry,
    double coverWidth,
  ) {
    return GestureDetector(
      onTap: widget.onContinue,
      child: ClipRRect(
        borderRadius: FocusRadius.allMd,
        child: SizedBox(
          width: coverWidth,
          height: coverWidth * 9 / 16,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              if (entry.thumbnailUrl.isEmpty)
                ColoredBox(color: palette.surface3)
              else
                AppNetworkImage(
                  imageUrl: entry.thumbnailUrl,
                  fit: BoxFit.cover,
                  memCacheWidth: 400,
                  errorWidget:
                      (BuildContext context, String url, Object error) =>
                          ColoredBox(color: palette.surface3),
                ),
              AnimatedContainer(
                duration: FocusMotion.fast,
                color: Colors.black.withValues(alpha: _hovered ? 0.34 : 0.12),
              ),
              Center(
                // 桌面封面使用明确的播放三角；旧颜表情在深色主题下会被
                // 字体回退渲染成几乎不可见的浅灰字符，白圆也过于突兀。
                child: Tooltip(
                  message: '继续学习',
                  child: AnimatedContainer(
                    duration: FocusMotion.fast,
                    width: _hovered ? 48 : 44,
                    height: _hovered ? 48 : 44,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(
                        alpha: _hovered ? 0.68 : 0.52,
                      ),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.28),
                      ),
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      size: 28,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),
              Positioned(
                right: 6,
                bottom: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.62),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    _format(entry.duration),
                    style: FocusText.meta.copyWith(
                      color: Colors.white,
                      fontSize: 10.5,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 进度条 + 已学/剩余两段文字。
  Widget _buildProgress(
    FocusPalette palette,
    LearningListEntry entry,
    double progress,
    Duration remaining,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        ClipRRect(
          borderRadius: FocusRadius.allPill,
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 6,
            backgroundColor: palette.surface3,
            valueColor: AlwaysStoppedAnimation<Color>(palette.accent),
          ),
        ),
        const SizedBox(height: FocusSpace.xs),
        Row(
          children: <Widget>[
            Text(
              '${_format(entry.position)} / ${_format(entry.duration)}',
              style: FocusText.meta.copyWith(
                color: palette.ink2,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
            const Spacer(),
            Text(
              remaining > Duration.zero ? '还剩 ${_format(remaining)}' : '已完成',
              style: FocusText.meta.copyWith(color: palette.ink3),
            ),
            const SizedBox(width: FocusSpace.sm),
            Text(
              '${(progress * 100).round()}%',
              style: FocusText.meta.copyWith(
                color: palette.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 小号状态标签。
class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(FocusRadius.sm),
      ),
      child: Text(
        label,
        style: FocusText.meta.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
