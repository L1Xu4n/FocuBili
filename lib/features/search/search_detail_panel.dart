import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/focus_design.dart';
import '../common/focus_kaomoji.dart';
import '../../models/video_preview.dart';
import '../common/app_network_image.dart';

/// 搜索结果右侧的详情与决策面板。
///
/// 参考图只有「封面 + 标题 + 加入清单」，缺少播放入口和分 P 信息。
/// 这里把「要不要看」需要的判断依据一次给全：画质无关的播放量/弹幕/时长、
/// 主播放按钮、分 P 列表、简介与标签。
class SearchDetailPanel extends StatefulWidget {
  const SearchDetailPanel({
    super.key,
    required this.title,
    required this.ownerName,
    required this.coverUrl,
    required this.duration,
    required this.playCountText,
    required this.danmakuCountText,
    required this.publishedAtText,
    required this.parts,
    required this.inLearningList,
    required this.onPlay,
    required this.onToggleLearning,
    required this.onPlayPart,
    this.description = '',
    this.episodeCountText = '',
    this.busy = false,
  });

  final String title;
  final String ownerName;
  final String coverUrl;
  final Duration duration;
  final String playCountText;
  final String danmakuCountText;
  final String publishedAtText;
  final String description;
  final String episodeCountText;

  /// 直连 BV 号时才有完整分 P；关键词搜索只有单条。
  final List<VideoPart> parts;

  final bool inLearningList;
  final bool busy;
  final VoidCallback onPlay;
  final VoidCallback onToggleLearning;
  final ValueChanged<VideoPart> onPlayPart;

  @override
  State<SearchDetailPanel> createState() => _SearchDetailPanelState();
}

class _SearchDetailPanelState extends State<SearchDetailPanel> {
  bool _descriptionExpanded = false;

  /// 紧凑时长。
  static String _format(Duration value) {
    final int seconds = value.inSeconds.clamp(0, 24 * 60 * 60);
    final int hours = seconds ~/ 3600;
    final int minutes = (seconds % 3600) ~/ 60;
    final int rest = seconds % 60;
    return hours > 0
        ? '$hours:${minutes.toString().padLeft(2, '0')}:${rest.toString().padLeft(2, '0')}'
        : '$minutes:${rest.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    return Container(
      key: const Key('search-detail-panel'),
      width: 340,
      decoration: BoxDecoration(
        color: palette.surface,
        border: Border(left: BorderSide(color: palette.border)),
      ),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
          FocusSpace.lg,
          FocusSpace.lg,
          FocusSpace.lg,
          FocusSpace.xl,
        ),
        children: <Widget>[
          _buildCover(palette),
          const SizedBox(height: FocusSpace.md),
          Text(
            widget.title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: FocusText.sectionTitle.copyWith(
              color: palette.ink1,
              fontSize: 15.5,
            ),
          ),
          const SizedBox(height: FocusSpace.xs),
          Text(
            widget.ownerName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: FocusText.caption.copyWith(
              color: palette.ink2,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: FocusSpace.xs),
          Text(
            <String>[
              if (widget.playCountText.isNotEmpty) '${widget.playCountText} 播放',
              if (widget.danmakuCountText.isNotEmpty)
                '${widget.danmakuCountText} 弹幕',
              if (widget.duration > Duration.zero) _format(widget.duration),
              if (widget.publishedAtText.isNotEmpty) widget.publishedAtText,
            ].join(' · '),
            style: FocusText.meta.copyWith(
              color: palette.ink3,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: FocusSpace.md),
          // 主按钮是「加入学习清单」，播放是旁边的颜表情键：
          // 卡片上的播放是次要动作，把主视觉让给「要不要留在这份清单里」。
          Row(
            children: <Widget>[
              Expanded(
                child: FilledButton.icon(
                  key: const Key('search-detail-toggle-learning'),
                  onPressed: widget.busy ? null : widget.onToggleLearning,
                  icon: Icon(
                    widget.inLearningList
                        ? Icons.playlist_remove_rounded
                        : Icons.playlist_add_rounded,
                    size: 18,
                  ),
                  label: Text(widget.inLearningList ? '从清单移除' : '加入学习清单'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    backgroundColor: FocusPalette.of(context).ink1,
                    foregroundColor: Colors.white,
                  ),
                ),
              ),
              const SizedBox(width: FocusSpace.sm),
              FocusKaomojiPlay(
                key: const Key('search-detail-play'),
                height: 46,
                background: palette.surface,
                foreground: FocusPalette.of(context).ink1,
                tooltip: '播放',
                onTap: widget.busy ? null : widget.onPlay,
              ),
            ],
          ),
          const SizedBox(height: FocusSpace.lg),
          Divider(color: palette.border, height: 1),
          const SizedBox(height: FocusSpace.md),
          _buildParts(palette),
          if (widget.description.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: FocusSpace.lg),
            Text(
              '简介',
              style: FocusText.cardTitle.copyWith(color: palette.ink1),
            ),
            const SizedBox(height: FocusSpace.xs),
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: () => setState(
                  () => _descriptionExpanded = !_descriptionExpanded,
                ),
                child: Text(
                  widget.description.trim(),
                  maxLines: _descriptionExpanded ? null : 4,
                  overflow: _descriptionExpanded
                      ? TextOverflow.clip
                      : TextOverflow.ellipsis,
                  style: FocusText.caption.copyWith(color: palette.ink2),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 16:9 封面，中央粉色播放键是唯一使用品牌粉的按钮。
  Widget _buildCover(FocusPalette palette) {
    return GestureDetector(
      onTap: widget.busy ? null : widget.onPlay,
      child: ClipRRect(
        borderRadius: FocusRadius.allMd,
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              if (widget.coverUrl.isEmpty)
                ColoredBox(color: palette.surface3)
              else
                AppNetworkImage(
                  imageUrl: widget.coverUrl,
                  fit: BoxFit.cover,
                  memCacheWidth: 680,
                  errorWidget:
                      (BuildContext context, String url, Object error) =>
                          ColoredBox(color: palette.surface3),
                ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.28),
                    ],
                  ),
                ),
              ),
              Center(
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: FocusColors.pink,
                    shape: BoxShape.circle,
                    boxShadow: FocusShadow.level1,
                  ),
                  child: const Icon(
                    Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 26,
                  ),
                ),
              ),
              if (widget.episodeCountText.isNotEmpty)
                Positioned(
                  left: 8,
                  top: 8,
                  child: _Badge(text: widget.episodeCountText),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 分 P 列表。没有详情时给出明确说明，而不是留白。
  Widget _buildParts(FocusPalette palette) {
    final List<VideoPart> parts = widget.parts;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Text(
              '分 P',
              style: FocusText.cardTitle.copyWith(color: palette.ink1),
            ),
            const SizedBox(width: FocusSpace.sm),
            Text(
              parts.isEmpty ? '—' : '${parts.length}',
              style: FocusText.meta.copyWith(color: palette.ink3),
            ),
          ],
        ),
        const SizedBox(height: FocusSpace.sm),
        if (parts.isEmpty)
          Text(
            '这条结果还没有分 P 信息，直接播放即可。',
            style: FocusText.meta.copyWith(color: palette.ink3),
          )
        else
          Column(
            children: <Widget>[
              for (final VideoPart part in parts.take(30))
                _PartRow(
                  part: part,
                  onTap: widget.busy ? null : () => widget.onPlayPart(part),
                ),
              if (parts.length > 30)
                Padding(
                  padding: const EdgeInsets.only(top: FocusSpace.xs),
                  child: Text(
                    '仅显示前 30 P，共 ${parts.length} P',
                    style: FocusText.meta.copyWith(color: palette.ink3),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

/// 分 P 行：序号、标题、时长右对齐。
class _PartRow extends StatefulWidget {
  const _PartRow({required this.part, required this.onTap});

  final VideoPart part;
  final VoidCallback? onTap;

  @override
  State<_PartRow> createState() => _PartRowState();
}

class _PartRowState extends State<_PartRow> {
  bool _hovered = false;

  static String _format(Duration value) {
    final int seconds = value.inSeconds.clamp(0, 24 * 60 * 60);
    final int hours = seconds ~/ 3600;
    final int minutes = (seconds % 3600) ~/ 60;
    final int rest = seconds % 60;
    return hours > 0
        ? '$hours:${minutes.toString().padLeft(2, '0')}:${rest.toString().padLeft(2, '0')}'
        : '$minutes:${rest.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: FocusMotion.fast,
          padding: const EdgeInsets.symmetric(
            horizontal: FocusSpace.sm,
            vertical: 6,
          ),
          margin: const EdgeInsets.only(bottom: 2),
          decoration: BoxDecoration(
            color: _hovered ? palette.surface3 : Colors.transparent,
            borderRadius: FocusRadius.allSm,
          ),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: 30,
                child: Text(
                  'P${widget.part.pageNumber}',
                  style: FocusText.meta.copyWith(
                    color: palette.ink3,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  widget.part.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: FocusText.caption.copyWith(
                    color: _hovered ? palette.accent : palette.ink1,
                  ),
                ),
              ),
              const SizedBox(width: FocusSpace.sm),
              Text(
                _format(widget.part.duration),
                style: FocusText.meta.copyWith(
                  color: palette.ink3,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 封面左上角的角标，例如「共 12 P」。
class _Badge extends StatelessWidget {
  const _Badge({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: FocusText.meta.copyWith(color: Colors.white, fontSize: 10.5),
      ),
    );
  }
}
