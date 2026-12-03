part of 'player_page.dart';

/// 合集预览与完整面板共用的单条学习清单入口。
class _CollectionLearningButton extends StatefulWidget {
  /// 用指定 BV 号显示标记并打开学习清单弹层。
  const _CollectionLearningButton({
    super.key,
    required this.buttonKey,
    required this.bvid,
    required this.membership,
    required this.onAdd,
  });

  final Key buttonKey;
  final String bvid;
  final ValueListenable<Set<String>> membership;
  final Future<void> Function(BuildContext, String) onAdd;

  /// 为当前按钮创建独立的忙碌状态。
  @override
  State<_CollectionLearningButton> createState() =>
      _CollectionLearningButtonState();
}

class _CollectionLearningButtonState extends State<_CollectionLearningButton> {
  bool _busy = false;

  /// 阻止重复点击，统一加入流程结束后恢复按钮。
  Future<void> _add() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.onAdd(context, widget.bvid);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 根据学习清单标记显示图标，并为详情查询提供进度反馈。
  @override
  Widget build(BuildContext context) {
    final showProgress = _busy && ModalRoute.isCurrentOf(context) != false;
    return ValueListenableBuilder(
      valueListenable: widget.membership,
      builder: (context, bvids, _) {
        final added = bvids.contains(widget.bvid);
        return IconButton(
          key: widget.buttonKey,
          visualDensity: VisualDensity.compact,
          onPressed: _busy ? null : _add,
          tooltip: added ? '选择更多分 P' : '加入学习清单',
          icon: showProgress
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  added
                      ? Icons.playlist_add_check_rounded
                      : Icons.playlist_add_rounded,
                  size: 20,
                ),
        );
      },
    );
  }
}

/// 为合集卡片和展开面板提供相同的订阅按钮状态与文案。
Widget _buildCollectionSubscriptionButton({
  required Key key,
  required _CollectionSubscription state,
  required int seasonId,
  required Future<bool> Function() onToggle,
}) {
  final current = state.seasonId == seasonId;
  final loading = current && state.loading;
  return TextButton(
    key: key,
    onPressed: !current || loading || state.busy
        ? null
        : () => unawaited(onToggle()),
    child: loading
        ? const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              SizedBox(width: 6),
              Text('同步中…'),
            ],
          )
        : Text(
            current && state.busy
                ? '处理中…'
                : current && state.subscribed
                ? '已订阅合集'
                : '订阅合集',
          ),
  );
}

/// 组合播放器详情中的合集预览、UP 主资料和非全屏内容区域。
extension _PlayerCollectionView on _PlayerPageState {
  /// 将合集视频时长格式化为分秒或时分秒，供封面右下角紧凑显示。
  String _formatCollectionDuration(Duration duration) {
    final int seconds = duration.inSeconds.clamp(0, 1 << 31).toInt();
    final int hours = seconds ~/ 3600;
    final int minutes = (seconds % 3600) ~/ 60;
    final int rest = seconds % 60;
    return hours > 0
        ? '$hours:${minutes.toString().padLeft(2, '0')}:${rest.toString().padLeft(2, '0')}'
        : '$minutes:${rest.toString().padLeft(2, '0')}';
  }

  /// 将合集条目的发布日期格式化为年月日，日期缺失时返回稳定占位文字。
  String _formatCollectionPublishedDate(DateTime? value) {
    if (value == null) {
      return '日期未知';
    }
    final DateTime local = value.toLocal();
    return '${local.year}-'
        '${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
  }

  /// 在合集预览首次出现或切换视频后，把横向列表平滑定位到当前视频。
  void _scheduleCollectionPreviewLocation(VideoCollection collection) {
    final String currentBvid = _activeVideo.bvid;
    if (_locatedCollectionPreviewBvid == currentBvid) {
      return;
    }
    final int currentIndex = collection.indexOfBvid(currentBvid);
    if (currentIndex < 0) {
      return;
    }
    _locatedCollectionPreviewBvid = currentBvid;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_collectionPreviewScrollController.hasClients) {
        _locatedCollectionPreviewBvid = null;
        return;
      }
      final ScrollPosition position =
          _collectionPreviewScrollController.position;
      final double target = (currentIndex * 340.0)
          .clamp(0, position.maxScrollExtent)
          .toDouble();
      if ((position.pixels - target).abs() < 1) {
        return;
      }
      _collectionPreviewScrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    });
  }

  /// 创建一条横向合集视频预览，封面、标题和统计密度参考移动端视频列表。
  Widget _buildCollectionPreviewRow(
    VideoCollection collection,
    VideoCollectionEntry entry,
  ) {
    final bool current = entry.bvid == _activeVideo.bvid;
    final bool opening = _openingCollectionBvid == entry.bvid;
    final WatchHistoryEntry? watchHistory = _watchHistoryByBvid[entry.bvid];
    final tokens = V7ThemeTokens.of(context);
    return Material(
      color: current
          ? Color.alphaBlend(tokens.accentSoft, tokens.surface)
          : tokens.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: current ? tokens.accentBorder : tokens.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: Key('collection-preview-${entry.bvid}'),
        // 合集视频行点击函数在当前播放器中切换到所选视频。
        onTap: current || opening
            ? null
            : () => unawaited(_openCollectionVideo(entry)),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Center(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(9),
                  child: Stack(
                    children: <Widget>[
                      _buildDetailImage(
                        entry.thumbnailUrl,
                        width: 156,
                        height: 88,
                        fit: BoxFit.cover,
                        placeholderIcon: Icons.video_library_outlined,
                      ),
                      if (watchHistory != null && !current)
                        Positioned(
                          left: 5,
                          top: 5,
                          child: WatchHistoryBadge(
                            entry: watchHistory,
                            showPosition: false,
                          ),
                        ),
                      Positioned(
                        right: 5,
                        bottom: 5,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.black87,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 2,
                            ),
                            child: Text(
                              _formatCollectionDuration(entry.duration),
                              style: _playerTimeStyle(
                                const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (current)
                        Positioned(
                          left: 6,
                          top: 6,
                          child: DecoratedBox(
                            decoration: ShapeDecoration(
                              color: tokens.buttonFill,
                              shape: const StadiumBorder(),
                            ),
                            child: const Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 3,
                              ),
                              child: Text(
                                '正在播放',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                          ),
                        )
                      else if (opening)
                        const Positioned.fill(
                          child: ColoredBox(
                            color: Colors.black38,
                            child: Center(
                              child: CircularProgressIndicator(
                                color: Colors.white,
                                strokeWidth: 2,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    _PartTitleMarquee(
                      key: Key('collection-title-${entry.bvid}'),
                      text: entry.title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _formatCollectionPublishedDate(entry.publishedAt),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const Spacer(),
                    Wrap(
                      spacing: 6,
                      children: [
                        _DetailMeta(
                          icon: Icons.play_circle_outline_rounded,
                          text: _formatCount(entry.stats.viewCount),
                        ),
                        _DetailMeta(
                          icon: Icons.subtitles_outlined,
                          text: _formatCount(entry.stats.danmakuCount),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              SizedBox(
                width: 36,
                height: 36,
                child: _CollectionLearningButton(
                  key: ValueKey(entry.bvid),
                  buttonKey: Key(
                    'add-learning-player-collection-${entry.bvid}',
                  ),
                  bvid: entry.bvid,
                  membership: _collectionLearningMembership,
                  onAdd: (context, bvid) =>
                      _showCollectionLearningAdd(context, bvid, collection),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 创建当前视频所属 UGC 合集入口和横向滑动的视频预览，恢复原来的紧凑布局。
  Widget _buildCollectionPanel(VideoCollection collection) {
    final int currentIndex = collection.indexOfBvid(_activeVideo.bvid);
    _scheduleCollectionPreviewLocation(collection);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        V7CeramicCard(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final opener = InkWell(
                key: const Key('video-collection-card'),
                // 合集头部点击函数打开完整合集选择面板。
                onTap: () => unawaited(_showCollectionSheet(collection)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 13,
                  ),
                  child: Row(
                    children: <Widget>[
                      const Icon(Icons.collections_bookmark_outlined),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '合集 · ${collection.title}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                      Text(
                        currentIndex >= 0
                            ? '${currentIndex + 1}/${collection.totalCount}'
                            : '${collection.totalCount}支',
                        style: _playerTimeStyle(const TextStyle(fontSize: 12)),
                      ),
                      const SizedBox(width: 4),
                      const Icon(Icons.chevron_right_rounded),
                    ],
                  ),
                ),
              );
              if (collection.id <= 0) return opener;
              final subscriptionButton = ValueListenableBuilder(
                valueListenable: _collectionSubscription,
                builder: (context, state, _) =>
                    _buildCollectionSubscriptionButton(
                      key: const Key(
                        'player-collection-bilibili-subscribe-button',
                      ),
                      state: state,
                      seasonId: collection.id,
                      onToggle: () =>
                          _toggleActiveCollectionSubscription(collection),
                    ),
              );
              final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
              if (constraints.maxWidth < 260 * scale) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [opener, subscriptionButton],
                );
              }
              return Row(
                children: [
                  Expanded(child: opener),
                  subscriptionButton,
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height:
              100 +
              (MediaQuery.textScalerOf(context).scale(12) - 12).clamp(
                    0.0,
                    double.infinity,
                  ) *
                  8,
          child: HorizontalMouseScroll(
            child: ListView.separated(
              scrollCacheExtent: const ScrollCacheExtent.pixels(680),
              key: const Key('collection-preview-list'),
              controller: _collectionPreviewScrollController,
              scrollDirection: Axis.horizontal,
              itemCount: collection.entries.length,
              // 分隔函数为相邻合集预览保留固定的横向间距。
              separatorBuilder: (BuildContext context, int index) =>
                  const SizedBox(width: 10),
              // 构建函数复用带封面与统计的预览行，并限制成可横向滑动的紧凑卡片。
              itemBuilder: (BuildContext context, int index) => SizedBox(
                width: 330,
                child: _buildCollectionPreviewRow(
                  collection,
                  collection.entries[index],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// 创建可进入公开主页的作者资料卡，合作视频会展示全部作者。
  Widget _buildOwnerPanel() {
    final List<VideoAuthor> authors = _activeVideo.authors.isEmpty
        ? <VideoAuthor>[
            VideoAuthor(
              mid: _activeVideo.ownerMid,
              name: _activeVideo.ownerName,
              avatarUrl: _activeVideo.ownerAvatarUrl,
            ),
          ]
        : _activeVideo.authors;
    return V7CeramicCard(
      child: Column(
        key: const Key('video-owner-card'),
        children: <Widget>[
          if (authors.length > 1)
            const ListTile(dense: true, title: Text('作者')),
          ...authors.asMap().entries.map((MapEntry<int, VideoAuthor> entry) {
            final VideoAuthor author = entry.value;
            return ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 4,
              ),
              leading: ClipOval(
                child: _buildDetailImage(
                  author.avatarUrl,
                  width: 52,
                  height: 52,
                  fit: BoxFit.cover,
                  placeholderIcon: Icons.person_rounded,
                ),
              ),
              title: Text(
                author.name,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                author.role.isNotEmpty
                    ? author.role
                    : author.mid > 0
                    ? 'UID：${author.mid}'
                    : 'UP 主',
              ),
              trailing: _buildOwnerTrailing(author),
              // 作者卡点击函数暂停视频后进入对应公开主页。
              onTap: author.mid > 0
                  ? () => unawaited(_openOwnerProfile(author))
                  : null,
            );
          }),
        ],
      ),
    );
  }

  /// 为每一位有效作者显示独立的关注按钮，已关注时再次点击可取消。
  Widget? _buildOwnerTrailing(VideoAuthor author) {
    if (author.mid <= 0) {
      return null;
    }
    final bool busy = _authorFollowActions.contains(author.mid);
    final bool following =
        _authorFollowingStates[author.mid] ??
        (author.mid == _activeVideo.ownerMid && _interactionState.isFollowing);
    return SizedBox(
      width: 84,
      child: TextButton(
        key: author.mid == _activeVideo.ownerMid
            ? const Key('video-owner-follow-button')
            : Key('video-author-follow-button-${author.mid}'),
        onPressed: _interactionLoading || _interactionAction != null || busy
            ? null
            : () => unawaited(_toggleVideoFollow(author)),
        child: busy
            ? const SizedBox.square(
                dimension: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text(following ? '已关注' : '关注'),
      ),
    );
  }

  /// 创建可放入统一页面滚动中的简介区，并在普通竖屏保留分P和合集内容。
  Widget _buildNonFullscreenDetails() {
    final VideoCollection? collection = _activeVideo.collection;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const SizedBox(height: 4),
          LayoutBuilder(
            key: const Key('player-library-actions'),
            builder: (context, constraints) {
              final showOfflineAction = !_activeVideo.isCourse;
              final actions = <Widget>[
                _buildCurrentVideoLearningListButton(),
                if (showOfflineAction) _buildOfflineDownloadButton(),
                _buildAppFavoriteButton(),
                PlayerLibraryAction(
                  key: const Key('portrait-note-button'),
                  // 竖屏记笔记按钮函数在播放器下方打开编辑区，并固定播放器高度。
                  onPressed: () => unawaited(_openVideoNotes()),
                  icon: Icons.edit_note_rounded,
                  tooltip: '记笔记',
                  label: '记笔记',
                ),
              ];
              final scale = MediaQuery.textScalerOf(context).scale(12) / 12;
              // 课堂窄栏在大字号下改为纵向排列，避免留下单独一格的空位。
              final columns =
                  constraints.maxWidth >= actions.length * 64 * scale
                  ? actions.length
                  : showOfflineAction
                  ? 2
                  : 1;
              return V7CeramicCard(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Column(
                  spacing: 4,
                  children: [
                    for (
                      var first = 0;
                      first < actions.length;
                      first += columns
                    )
                      Row(
                        spacing: 8,
                        children: [
                          for (final action
                              in actions.skip(first).take(columns))
                            Expanded(child: action),
                        ],
                      ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 8),
          _buildVideoDescription(),
          if (_activeVideo.parts.length > 1) ...<Widget>[
            const SizedBox(height: 18),
            _buildPartSelector(),
          ],
          if (collection != null) ...<Widget>[
            const SizedBox(height: 20),
            _buildCollectionPanel(collection),
          ],
          const SizedBox(height: 20),
          _buildOwnerPanel(),
        ],
      ),
    );
  }

  /// 把最终页面组合交给同库视图扩展，状态类只保留生命周期和业务编排。
}
