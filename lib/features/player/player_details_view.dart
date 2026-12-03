part of 'player_page.dart';

/// 合集卡片和面板共用的账号订阅状态。
typedef _CollectionSubscription = ({
  int? seasonId,
  bool subscribed,
  bool known,
  bool loading,
  bool busy,
  String? notice,
});

/// 保存软件收藏夹多选面板的最终勾选结果，以及用户是否希望继续创建新目录。
class _AppFavoriteFolderSelection {
  /// 创建一份不会再被弹窗内部修改的软件收藏夹选择结果。
  _AppFavoriteFolderSelection({
    required Set<String> selectedIds,
    this.createNewFolder = false,
  }) : selectedIds = Set<String>.unmodifiable(selectedIds);

  final Set<String> selectedIds;
  final bool createNewFolder;
}

/// 保存收藏夹多选面板的最终勾选结果，以及用户是否希望继续创建新目录。
class _FavoriteFolderSelection {
  /// 创建一份不会再被弹窗内部修改的收藏夹选择结果。
  _FavoriteFolderSelection({
    required Set<int> selectedMediaIds,
    this.createNewFolder = false,
  }) : selectedMediaIds = Set<int>.unmodifiable(selectedMediaIds);

  final Set<int> selectedMediaIds;
  final bool createNewFolder;
}

/// 组合播放器的详情、合集预览、UP 主资料和播放反馈视图。
extension _PlayerDetailsView on _PlayerPageState {
  /// 将公开统计格式化为紧凑的万或亿单位。
  String _formatCount(int value) {
    if (value >= 100000000) {
      return '${(value / 100000000).toStringAsFixed(1)}亿';
    }
    if (value >= 10000) {
      return '${(value / 10000).toStringAsFixed(1)}万';
    }
    return value.clamp(0, 1 << 31).toString();
  }

  /// 将发布日期格式化为年月日和小时分钟；接口没有日期时返回“日期未知”。
  String _formatPublishedAt(DateTime? value) {
    if (value == null) {
      return '日期未知';
    }
    final String month = value.month.toString().padLeft(2, '0');
    final String day = value.day.toString().padLeft(2, '0');
    final String hour = value.hour.toString().padLeft(2, '0');
    final String minute = value.minute.toString().padLeft(2, '0');
    return '${value.year}-$month-$day $hour:$minute';
  }

  /// 把当前 BV 号复制到系统剪贴板，并用轻量提示确认操作成功。
  Future<void> _copyBvid() async {
    final text = _activeVideo.isCourse
        ? 'https://www.bilibili.com/cheese/play/ss${_activeVideo.courseSeasonId}'
        : _activeVideo.bvid;
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      _showTransientSnackBar(
        _activeVideo.isCourse ? '已复制课程链接' : '已复制 ${_activeVideo.bvid}',
      );
    }
  }

  /// 创建低流量缓存封面或头像，失败时显示固定占位图标。
  Widget _buildDetailImage(
    String url, {
    required double width,
    required double height,
    required BoxFit fit,
    IconData placeholderIcon = Icons.image_outlined,
    BilibiliImageVariant? imageVariant,
  }) {
    if (url.isEmpty) {
      return _buildDetailImagePlaceholder(width, height, placeholderIcon);
    }
    return AppNetworkImage(
      imageUrl: url,
      imageVariant:
          imageVariant ??
          (width == height
              ? BilibiliImageVariant.avatar
              : BilibiliImageVariant.cover16x9),
      httpHeaders: const <String, String>{
        'Referer': 'https://www.bilibili.com/',
      },
      width: width,
      height: height,
      fit: fit,
      memCacheWidth: 480,
      placeholder: (BuildContext context, String value) =>
          _buildDetailImagePlaceholder(width, height, placeholderIcon),
      errorWidget: (BuildContext context, String value, Object error) =>
          _buildDetailImagePlaceholder(width, height, placeholderIcon),
    );
  }

  /// 创建详情远程图片加载中或失败时使用的固定尺寸占位。
  Widget _buildDetailImagePlaceholder(
    double width,
    double height,
    IconData icon,
  ) {
    return SizedBox(
      width: width,
      height: height,
      child: ColoredBox(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: Icon(icon),
      ),
    );
  }

  /// 捕获在线播放代次、稿件分 P 和账号身份，供互动提交和回填核对。
  bool Function() _captureInteractionFence() {
    final video = _activeVideo;
    final cid = _currentPart.cid;
    final epoch = _onlineMetadataEpoch;
    final accountRevision = CacheLifecycle.account.value;
    final accountScope = CacheLifecycle.accountScope;
    return () =>
        mounted &&
        !_playingOffline &&
        epoch == _onlineMetadataEpoch &&
        CacheLifecycle.account.value == accountRevision &&
        CacheLifecycle.accountScope == accountScope &&
        _matchesVideoPart(video, cid);
  }

  /// 读取当前视频的关注、点赞、投币和收藏状态，失败时保留已有状态。
  Future<void> _loadVideoInteractionState() async {
    if (_playingOffline || _activeVideo.isCourse || _activeVideo.aid <= 0) {
      return;
    }
    final video = _activeVideo;
    final isSamePart = _captureInteractionFence();
    final revision = ++_interactionLoadRevision;
    // 同一分 P 上由写操作触发的新读取也会淘汰旧读取。
    bool isCurrent() => revision == _interactionLoadRevision && isSamePart();
    final Set<int> authorMids = <int>{
      if (video.ownerMid > 0) video.ownerMid,
      ...video.authors
          .map((VideoAuthor author) => author.mid)
          .where((int mid) => mid > 0),
    };
    if (mounted) {
      _updatePlayerState(() => _readingInteractionState = true);
    }
    try {
      final BilibiliInteractionState state = await _interactionService
          .loadVideoState(
            bvid: video.bvid,
            aid: video.aid,
            ownerMid: video.ownerMid,
          );
      if (!isCurrent()) return;
      final Map<int, bool> followingStates = <int, bool>{
        if (video.ownerMid > 0) video.ownerMid: state.isFollowing,
      };
      bool authorFollowComplete = true;
      await Future.wait(
        authorMids.where((int mid) => mid != video.ownerMid).map((
          int mid,
        ) async {
          try {
            followingStates[mid] = await _interactionService.loadFollowingState(
              mid,
            );
          } on Object {
            authorFollowComplete = false;
          }
        }),
      );
      if (!isCurrent() ||
          (_interactionNeedsOnlineRefresh &&
              (!state.isComplete || !authorFollowComplete))) {
        return;
      }
      _updatePlayerState(() {
        _interactionState = state;
        _interactionNeedsOnlineRefresh = false;
        _authorFollowingStates
          ..clear()
          ..addAll(followingStates);
      });
    } on Object {
      // 保留当前状态，首次完整读取成功前继续锁定互动。
    } finally {
      // 切换账号后仍要释放本次读取，已开始的新读取自行释放。
      if (mounted && revision == _interactionLoadRevision) {
        _updatePlayerState(() => _readingInteractionState = false);
      }
    }
  }

  /// 释放写入目标的锁，旧分 P 请求完成后通过当前分 P 的读取刷新状态。
  void _finishInteractionWrite(
    bool Function() isCurrent, {
    int? aid,
    int? mid,
  }) {
    final affectsCurrent = aid != null
        ? aid == _activeVideo.aid
        : mid == _activeVideo.ownerMid ||
              _activeVideo.authors.any((author) => author.mid == mid);
    // 即使已经切走，也要释放原目标的锁。
    void release() {
      if (aid != null) _videoInteractionActions.remove(aid);
      if (mid != null) _authorFollowActions.remove(mid);
    }

    if (!mounted || !affectsCurrent) {
      release();
      return;
    }
    _updatePlayerState(release);
    if ((!isCurrent() || _readingInteractionState) &&
        _onlineMetadataPart ==
            (_activeVideo.bvid, _activeVideo.aid, _currentPart.cid)) {
      _startVideoInteractionStateLoad();
    }
  }

  /// 查询当前账号与合集的订阅状态，用户主动重查时提示结果。
  Future<void> _loadCollectionSubscription({
    bool reset = false,
    bool surfaceError = false,
    bool force = false,
  }) async {
    final seasonId = _activeVideo.collection?.id;
    final previous = _collectionSubscription.value;
    final resetState = reset || previous.seasonId != seasonId;
    if (!resetState && (previous.loading || (previous.busy && !force))) {
      return;
    }

    final shouldLoad =
        seasonId != null &&
        seasonId > 0 &&
        (force ||
            widget.interactionService != null ||
            CacheLifecycle.accountScope != 'guest');
    final generation = ++_collectionSubscriptionGeneration;
    var subscribed = !resetState && previous.subscribed;
    var known = !resetState && previous.known;
    var notice = resetState || surfaceError ? null : previous.notice;
    _collectionSubscription.value = (
      seasonId: seasonId,
      subscribed: subscribed,
      known: known,
      loading: shouldLoad,
      busy: false,
      notice: notice,
    );
    if (!shouldLoad) return;

    try {
      subscribed = await _interactionService.loadCollectionSubscribedState(
        seasonId,
      );
      known = true;
      if (surfaceError) notice = '订阅状态已同步，请再次点击操作';
    } on Object catch (error) {
      known = false;
      if (surfaceError) notice = error.toString();
    }
    if (_isCurrentCollectionSubscription(seasonId, generation)) {
      _collectionSubscription.value = (
        seasonId: seasonId,
        subscribed: subscribed,
        known: known,
        loading: false,
        busy: false,
        notice: notice,
      );
      if (surfaceError && notice != null) _showTransientSnackBar(notice);
    }
  }

  /// 判断异步订阅读写结果是否仍属于播放器当前账号和合集。
  bool _isCurrentCollectionSubscription(int seasonId, int generation) =>
      mounted &&
      _activeVideo.collection?.id == seasonId &&
      _collectionSubscriptionGeneration == generation;

  /// 状态未知时先校验写权限并重查，状态已确认时才提交订阅变更。
  Future<bool> _toggleActiveCollectionSubscription(
    VideoCollection collection,
  ) async {
    final seasonId = collection.id;
    final state = _collectionSubscription.value;
    if (state.loading ||
        state.busy ||
        seasonId <= 0 ||
        state.seasonId != seasonId ||
        _activeVideo.collection?.id != seasonId) {
      return state.subscribed;
    }
    final generation = ++_collectionSubscriptionGeneration;
    _collectionSubscription.value = (
      seasonId: seasonId,
      subscribed: state.subscribed,
      known: state.known,
      loading: false,
      busy: true,
      notice: null,
    );
    var subscribed = state.subscribed;
    String notice;
    try {
      if (!state.known) {
        await _interactionService.ensureAccountWritable();
        if (_isCurrentCollectionSubscription(seasonId, generation)) {
          await _loadCollectionSubscription(surfaceError: true, force: true);
        }
        return mounted && _collectionSubscription.value.subscribed;
      }
      await _interactionService.setCollectionSubscribed(
        seasonId: seasonId,
        subscribe: !state.subscribed,
      );
      subscribed = !state.subscribed;
      notice = subscribed ? '已订阅合集，并同步到 B 站' : '已取消 B 站合集订阅';
    } on Object catch (error) {
      notice = error.toString();
    }
    if (_isCurrentCollectionSubscription(seasonId, generation)) {
      _collectionSubscription.value = (
        seasonId: seasonId,
        subscribed: subscribed,
        known: state.known,
        loading: false,
        busy: false,
        notice: notice,
      );
      _showTransientSnackBar(notice);
    }
    return mounted && _collectionSubscription.value.subscribed;
  }

  /// 执行指定作者的关注或取消关注，并只更新该作者按钮状态。
  Future<void> _toggleVideoFollow(VideoAuthor author) async {
    if (!mounted ||
        _interactionLoading ||
        _interactionAction != null ||
        author.mid <= 0 ||
        _authorFollowActions.contains(author.mid)) {
      return;
    }
    final bool following =
        _authorFollowingStates[author.mid] ??
        (author.mid == _activeVideo.ownerMid && _interactionState.isFollowing);
    final isCurrent = _captureInteractionFence();
    _updatePlayerState(() => _authorFollowActions.add(author.mid));
    try {
      await _interactionService.setFollowing(
        mid: author.mid,
        following: !following,
      );
      if (isCurrent()) {
        _updatePlayerState(() {
          _authorFollowingStates[author.mid] = !following;
          if (author.mid == _activeVideo.ownerMid) {
            _interactionState = _interactionState.copyWith(
              isFollowing: !following,
            );
          }
        });
        _showTransientSnackBar(
          following ? '已取消关注 ${author.name}' : '已关注 ${author.name}',
        );
      }
    } on Object catch (error) {
      if (isCurrent()) {
        _showTransientSnackBar(error.toString());
      }
    } finally {
      _finishInteractionWrite(isCurrent, mid: author.mid);
    }
  }

  /// 执行点赞或取消点赞，并在接口成功后更新按钮状态。
  Future<void> _toggleVideoLike() async {
    if (!mounted ||
        _interactionLoading ||
        _interactionAction != null ||
        _activeVideo.aid <= 0) {
      return;
    }
    final aid = _activeVideo.aid;
    final bool liked = _interactionState.isLiked;
    final isCurrent = _captureInteractionFence();
    _updatePlayerState(() => _videoInteractionActions[aid] = 'like');
    try {
      await _interactionService.setLiked(aid: aid, liked: !liked);
      if (isCurrent()) {
        _updatePlayerState(() {
          _interactionState = _interactionState.copyWith(isLiked: !liked);
          _likeCountDelta += liked ? -1 : 1;
        });
        _showTransientSnackBar(liked ? '已取消点赞' : '已点赞');
      }
    } on Object catch (error) {
      if (isCurrent()) {
        _showTransientSnackBar(error.toString());
      }
    } finally {
      _finishInteractionWrite(isCurrent, aid: aid);
    }
  }

  /// 弹出硬币数量选择面板，并按当前剩余额度隐藏不可用选项。
  Future<int?> _showCoinAmountSheet(int remainingCoins) {
    return showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                '选择投币数量',
                style: Theme.of(
                  sheetContext,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              ListTile(
                key: const Key('coin-option-1'),
                leading: const Icon(Icons.paid_outlined),
                title: const Text('投 1 枚硬币'),
                onTap: () => Navigator.of(sheetContext).pop(1),
              ),
              if (remainingCoins >= 2)
                ListTile(
                  key: const Key('coin-option-2'),
                  leading: const Icon(Icons.paid),
                  title: const Text('投 2 枚硬币'),
                  onTap: () => Navigator.of(sheetContext).pop(2),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 让用户选择投一枚或两枚硬币，并在接口成功后更新已投数量和公开计数。
  Future<void> _addVideoCoin() async {
    if (!mounted ||
        _interactionLoading ||
        _interactionAction != null ||
        _activeVideo.aid <= 0) {
      return;
    }
    final int remainingCoins = 2 - _interactionState.coinCount;
    if (remainingCoins <= 0) {
      _showTransientSnackBar('这支视频已经投满 2 枚硬币');
      return;
    }
    final aid = _activeVideo.aid;
    final isCurrent = _captureInteractionFence();
    final int? multiply = await _showCoinAmountSheet(remainingCoins);
    if (!isCurrent() || multiply == null || _interactionAction != null) {
      return;
    }
    _updatePlayerState(() => _videoInteractionActions[aid] = 'coin');
    try {
      await _interactionService.addCoin(aid: aid, multiply: multiply);
      if (isCurrent()) {
        _updatePlayerState(() {
          _interactionState = _interactionState.copyWith(
            coinCount: (_interactionState.coinCount + multiply).clamp(0, 2),
          );
          _coinCountDelta += multiply;
        });
        _showTransientSnackBar('已投 $multiply 枚硬币');
      }
    } on Object catch (error) {
      if (isCurrent()) {
        _showTransientSnackBar(error.toString());
      }
    } finally {
      _finishInteractionWrite(isCurrent, aid: aid);
    }
  }

  /// 显示可多选的收藏夹列表，并保留当前已经包含视频的预选状态。
  Future<_FavoriteFolderSelection?> _showFavoriteFolderSheet(
    List<BilibiliFavoriteFolder> folders,
  ) {
    final Set<int> selectedMediaIds = folders
        .where((BilibiliFavoriteFolder folder) => folder.containsVideo)
        .map((BilibiliFavoriteFolder folder) => folder.mediaId)
        .toSet();
    return showModalBottomSheet<_FavoriteFolderSelection>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (BuildContext sheetContext) => StatefulBuilder(
        // 弹窗状态函数只维护本次勾选集合，提交前不修改播放器或服务端状态。
        builder: (BuildContext context, StateSetter setSheetState) {
          void setChecked(int first, int last, bool checked) {
            setSheetState(() {
              for (var i = first; i <= last; i++) {
                final id = folders[i].mediaId;
                if (checked) {
                  selectedMediaIds.add(id);
                } else {
                  selectedMediaIds.remove(id);
                }
              }
            });
          }

          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.76,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 12, 8),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            '选择收藏夹',
                            style: Theme.of(sheetContext).textTheme.titleMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        TextButton.icon(
                          key: const Key('create-favorite-folder'),
                          onPressed: () => Navigator.of(sheetContext).pop(
                            _FavoriteFolderSelection(
                              selectedMediaIds: selectedMediaIds,
                              createNewFolder: true,
                            ),
                          ),
                          icon: const Icon(Icons.add_rounded),
                          label: const Text('新建收藏夹'),
                        ),
                      ],
                    ),
                  ),
                  if (folders.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 18,
                      ),
                      child: Text('当前还没有收藏夹，可以先创建一个。'),
                    )
                  else
                    Flexible(
                      child: DragCheckboxOptions(
                        itemCount: folders.length,
                        checkedAt: (index) =>
                            selectedMediaIds.contains(folders[index].mediaId),
                        onRangeChanged: setChecked,
                        builder: (context, controller, physics) =>
                            ListView.builder(
                              controller: controller,
                              physics: physics,
                              itemCount: folders.length,
                              itemBuilder: (context, index) {
                                final BilibiliFavoriteFolder folder =
                                    folders[index];
                                return DragCheckboxTile(
                                  key: Key('favorite-folder-${folder.mediaId}'),
                                  index: index,
                                  value: selectedMediaIds.contains(
                                    folder.mediaId,
                                  ),
                                  title: Text(folder.title),
                                  subtitle: Text('${folder.mediaCount} 个视频'),
                                  onChanged: (checked) =>
                                      setChecked(index, index, checked),
                                );
                              },
                            ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: <Widget>[
                        TextButton(
                          onPressed: () => Navigator.of(sheetContext).pop(),
                          child: const Text('取消'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          key: const Key('confirm-favorite-folders'),
                          onPressed: () => Navigator.of(sheetContext).pop(
                            _FavoriteFolderSelection(
                              selectedMediaIds: selectedMediaIds,
                            ),
                          ),
                          child: const Text('完成'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// 请求用户输入新收藏夹名称，空名称时禁用创建按钮。
  Future<({String title, bool isPrivate})?> _showCreateFavoriteFolderDialog() {
    String title = '';
    var isPrivate = false;
    return showDialog<({String title, bool isPrivate})>(
      context: context,
      builder: (BuildContext dialogContext) => StatefulBuilder(
        // 对话框状态函数只刷新名称校验，不改动播放器页面状态。
        builder: (BuildContext context, StateSetter setDialogState) {
          return AlertDialog(
            title: const Text('创建收藏夹'),
            scrollable: true,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  key: const Key('favorite-folder-name'),
                  autofocus: true,
                  maxLength: 20,
                  decoration: const InputDecoration(hintText: '输入收藏夹名称'),
                  // 名称变化函数用于即时启用或禁用确认按钮。
                  onChanged: (String value) {
                    setDialogState(() => title = value.trim());
                  },
                ),
                SwitchListTile.adaptive(
                  key: const Key('favorite-folder-private'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('私密收藏夹'),
                  subtitle: Text(isPrivate ? '仅自己可见' : '公开，其他人可见'),
                  value: isPrivate,
                  onChanged: (value) => setDialogState(() => isPrivate = value),
                ),
              ],
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: title.isEmpty
                    ? null
                    : () => Navigator.of(
                        dialogContext,
                      ).pop((title: title, isPrivate: isPrivate)),
                child: const Text('创建'),
              ),
            ],
          );
        },
      ),
    );
  }

  /// 打开收藏夹多选面板，一次提交全部新增和移除目录，也允许创建新目录后共同提交。
  Future<void> _toggleVideoFavorite() async {
    if (!mounted ||
        _interactionLoading ||
        _interactionAction != null ||
        _activeVideo.aid <= 0) {
      return;
    }
    final aid = _activeVideo.aid;
    final account = CacheLifecycle.account.value;
    final scope = CacheLifecycle.accountScope;
    final isCurrent = _captureInteractionFence();
    // 收藏面板还受账号会话约束，切换账号后旧选项失效。
    bool current() =>
        isCurrent() &&
        CacheLifecycle.account.value == account &&
        CacheLifecycle.accountScope == scope;
    List<BilibiliFavoriteFolder> folders;
    _updatePlayerState(() => _videoInteractionActions[aid] = 'favorite');
    try {
      folders = await _interactionService.loadFavoriteFolders(aid: aid);
    } on Object catch (error) {
      if (current()) {
        _showTransientSnackBar(error.toString());
      }
      return;
    } finally {
      // 目录查询只持锁到读取结束，提交时再次确认写锁可用。
      _videoInteractionActions.remove(aid);
      if (_activeVideo.aid == aid) _updatePlayerState(() {});
    }
    if (!current()) {
      return;
    }
    final _FavoriteFolderSelection? selection = await _showFavoriteFolderSheet(
      folders,
    );
    if (!current() || selection == null) {
      return;
    }
    final Set<int> initialMediaIds = folders
        .where((BilibiliFavoriteFolder folder) => folder.containsVideo)
        .map((BilibiliFavoriteFolder folder) => folder.mediaId)
        .toSet();
    final Set<int> selectedMediaIds = selection.selectedMediaIds.toSet();
    ({String title, bool isPrivate})? newFolder;
    if (selection.createNewFolder) {
      newFolder = await _showCreateFavoriteFolderDialog();
      if (!current() || newFolder == null) {
        return;
      }
    }
    if (_interactionAction != null) return;
    _updatePlayerState(() => _videoInteractionActions[aid] = 'favorite');
    try {
      if (newFolder != null) {
        final BilibiliFavoriteFolder createdFolder = await _interactionService
            .createFavoriteFolder(
              title: newFolder.title,
              isPrivate: newFolder.isPrivate,
            );
        if (!current()) return;
        selectedMediaIds.add(createdFolder.mediaId);
      }
      final Set<int> additions = selectedMediaIds.difference(initialMediaIds);
      final Set<int> deletions = initialMediaIds.difference(selectedMediaIds);
      await _interactionService.setFavoriteFolders(
        aid: aid,
        addMediaIds: additions,
        deleteMediaIds: deletions,
      );
      if (current()) {
        final bool wasFavorited = _interactionState.isFavorited;
        final bool nextFavorited = selectedMediaIds.isNotEmpty;
        _updatePlayerState(() {
          _interactionState = _interactionState.copyWith(
            isFavorited: nextFavorited,
            favoriteMediaId: nextFavorited ? selectedMediaIds.first : null,
            favoriteMediaIds: Set<int>.unmodifiable(selectedMediaIds),
            clearFavoriteMediaId: !nextFavorited,
            clearFavoriteMediaIds: !nextFavorited,
          );
          if (wasFavorited != nextFavorited) {
            _favoriteCountDelta += nextFavorited ? 1 : -1;
          }
        });
        if (additions.isEmpty && deletions.isEmpty) {
          _showTransientSnackBar('收藏夹没有变化');
        } else {
          _showTransientSnackBar(
            '已更新收藏夹：新增 ${additions.length} 个，移除 ${deletions.length} 个',
          );
        }
      }
    } on Object catch (error) {
      if (current()) {
        _showTransientSnackBar(error.toString());
      }
    } finally {
      _finishInteractionWrite(current, aid: aid);
    }
  }

  /// 创建可执行互动按钮，忙碌时显示固定尺寸进度指示。
  Widget _buildInteractionStat({
    required Key key,
    required IconData icon,
    required String label,
    required int value,
    required String action,
    required bool selected,
    required VoidCallback? onPressed,
  }) {
    final bool busy = _interactionAction == action;
    final bool disabled = _interactionLoading || _interactionAction != null;
    final tokens = V7ThemeTokens.of(context);
    return Expanded(
      child: Tooltip(
        message: label,
        child: TextButton(
          key: key,
          onPressed: disabled ? null : onPressed,
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 6),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            minimumSize: const Size(0, 48),
            foregroundColor: selected
                ? tokens.accentText
                : tokens.textSecondary,
            backgroundColor: selected ? tokens.accentSoft : null,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              busy
                  ? const SizedBox.square(
                      dimension: 25,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      icon,
                      size: 25,
                      color: selected ? tokens.accentText : null,
                    ),
              const SizedBox(height: 4),
              Text(
                value > 0 ? _formatCount(value) : label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 拦住禁用关注按钮区域的点击，避免外层作者卡打开会读取账号状态的主页。
  Widget _guardDisabledFollowTap(
    BuildContext buttonContext,
    Set<WidgetState> states,
    Widget? child,
  ) {
    final key = buttonContext.widget.key;
    if (states.contains(WidgetState.disabled) &&
        key is ValueKey<String> &&
        (key.value == 'video-owner-follow-button' ||
            key.value.startsWith('video-author-follow-button-'))) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        // 消耗按钮区域的手势，作者卡的其他区域仍可点开主页。
        onTap: () {},
        child: child,
      );
    }
    return child ?? const SizedBox.shrink();
  }

  /// 把公开统计和当前页面尚未重新拉取的本地增减量合并，并避免显示负数。
  int _adjustedInteractionCount(int baseValue, int delta) {
    return (baseValue + delta).clamp(0, 1 << 31);
  }

  /// Shares the current video's public URL and keeps its published share count.
  Widget _buildShareAction(int count) {
    return Expanded(
      child: Builder(
        builder: (buttonContext) => Tooltip(
          message: '分享',
          child: TextButton(
            key: const Key('video-share-button'),
            onPressed: _activeVideo.bvid.isEmpty
                ? null
                : () => unawaited(_shareCurrentVideo(buttonContext)),
            style: TextButton.styleFrom(
              foregroundColor: V7ThemeTokens.of(context).textSecondary,
              minimumSize: const Size(0, 48),
              padding: const EdgeInsets.symmetric(vertical: 6),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.share_outlined, size: 25),
                const SizedBox(height: 4),
                Text(
                  count > 0 ? _formatCount(count) : '分享',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Anchors the native share sheet at the button on platforms that need it.
  Future<void> _shareCurrentVideo(BuildContext buttonContext) async {
    final anchor = buttonContext.findRenderObject() as RenderBox?;
    final bvid = _activeVideo.bvid;
    try {
      await SharePlus.instance.share(
        ShareParams(
          text: '${_activeVideo.title}\nhttps://www.bilibili.com/video/$bvid',
          sharePositionOrigin: anchor != null && anchor.hasSize
              ? anchor.localToGlobal(Offset.zero) & anchor.size
              : null,
        ),
      );
    } catch (_) {
      if (mounted) _showTransientSnackBar('暂时无法分享此视频');
    }
  }

  /// 根据播放源和读取进度，说明账号互动暂时锁定的原因。
  String? get _videoInteractionHint {
    if (_playingOffline) return '离线播放期间暂不加载账号互动状态，切回在线播放后可操作。';
    if (!_interactionNeedsOnlineRefresh) return null;
    if (!_hasCurrentOnlineMetadata) {
      if (_playbackSnapshot.phase == PlaybackPhase.error && !_isRetrying) {
        return '在线播放源打开失败，暂无法读取账号互动状态。';
      }
      return '在线播放源打开后将读取账号互动状态。';
    }
    if (_readingInteractionState) return '正在读取账号互动状态…';
    return '账号互动状态暂不可用。请确认已登录 B 站后重试。';
  }

  /// 创建标题、播放统计、简介和 BV 编号信息区，不显示评论或发弹幕入口。
  Widget _buildVideoDescription() {
    final VideoStats stats = _activeVideo.stats;
    final interactionHint = _videoInteractionHint;
    final tokens = V7ThemeTokens.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        V7CeramicCard(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectionArea(
                child: Text(
                  _activeVideo.title,
                  key: const Key('video-title'),
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    color: tokens.text,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 14,
                runSpacing: 6,
                children: <Widget>[
                  _DetailMeta(
                    icon: Icons.play_circle_outline_rounded,
                    text: '${_formatCount(stats.viewCount)}播放',
                  ),
                  _DetailMeta(
                    icon: Icons.subtitles_outlined,
                    text: '${_formatCount(stats.danmakuCount)}弹幕',
                  ),
                  _DetailMeta(
                    icon: Icons.calendar_today_outlined,
                    text: _formatPublishedAt(_activeVideo.publishedAt),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Tooltip(
                message: _activeVideo.isCourse ? '复制课程链接' : '复制 BV 号',
                child: Ink(
                  decoration: ShapeDecoration(
                    color: tokens.surfaceSubtle,
                    shape: StadiumBorder(
                      side: BorderSide(color: tokens.border),
                    ),
                  ),
                  child: InkWell(
                    key: const Key('copy-bvid'),
                    // BV 文字长按函数只复制 BV 号，旁边显示的 AV 号不会混入剪贴板。
                    onTap: () => unawaited(_copyBvid()),
                    onLongPress: () => unawaited(_copyBvid()),
                    customBorder: const StadiumBorder(),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.content_copy_rounded,
                            size: 12,
                            color: tokens.textSecondary,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              _activeVideo.isCourse
                                  ? 'B站课堂 · SS${_activeVideo.courseSeasonId}'
                                  : _activeVideo.aid > 0
                                  ? '${_activeVideo.bvid} · AV${_activeVideo.aid}'
                                  : _activeVideo.bvid,
                              style: _playerTimeStyle(
                                (Theme.of(context).textTheme.bodySmall ??
                                        const TextStyle())
                                    .copyWith(color: tokens.textSecondary),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        _buildDescriptionCard(),
        if (!_activeVideo.isCourse) ...<Widget>[
          const SizedBox(height: 8),
          V7CeramicCard(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: Row(
              children: <Widget>[
                _buildInteractionStat(
                  key: const Key('video-like-button'),
                  icon: _interactionState.isLiked
                      ? Icons.thumb_up_alt
                      : Icons.thumb_up_alt_outlined,
                  label: _interactionState.isLiked ? '已点赞' : '点赞',
                  value: _adjustedInteractionCount(
                    stats.likeCount,
                    _likeCountDelta,
                  ),
                  action: 'like',
                  selected: _interactionState.isLiked,
                  onPressed: _activeVideo.aid > 0 ? _toggleVideoLike : null,
                ),
                _buildInteractionStat(
                  key: const Key('video-coin-button'),
                  icon: _interactionState.isCoined
                      ? Icons.paid
                      : Icons.paid_outlined,
                  label: _interactionState.isCoined ? '已投币' : '投币',
                  value: _adjustedInteractionCount(
                    stats.coinCount,
                    _coinCountDelta,
                  ),
                  action: 'coin',
                  selected: _interactionState.isCoined,
                  onPressed:
                      _activeVideo.aid > 0 && _interactionState.coinCount < 2
                      ? _addVideoCoin
                      : null,
                ),
                _buildInteractionStat(
                  key: const Key('video-favorite-button'),
                  icon: _interactionState.isFavorited
                      ? Icons.star
                      : Icons.star_border_rounded,
                  label: _interactionState.isFavorited ? '已收藏' : '收藏',
                  value: _adjustedInteractionCount(
                    stats.favoriteCount,
                    _favoriteCountDelta,
                  ),
                  action: 'favorite',
                  selected: _interactionState.isFavorited,
                  onPressed: _activeVideo.aid > 0 ? _toggleVideoFavorite : null,
                ),
                _buildShareAction(stats.shareCount),
              ],
            ),
          ),
          if (interactionHint != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: <Widget>[
                  Text(
                    interactionHint,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (_canRetryVideoInteractionState)
                    TextButton(
                      key: const Key('retry-video-interaction-state'),
                      onPressed: _retryVideoInteractionState,
                      child: const Text('重试'),
                    ),
                ],
              ),
            ),
        ],
      ],
    );
  }

  /// Keeps the saved tag preference and wraps the existing tag controls in the description.
  Widget _buildDescriptionCard() {
    return ListenableBuilder(
      listenable: _tagSession,
      builder: (context, _) {
        final hasDescription = _activeVideo.description.isNotEmpty;
        if (!hasDescription && !_tagSession.visible) {
          return const SizedBox.shrink();
        }
        final theme = Theme.of(context);
        final tokens = V7ThemeTokens.of(context);
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: V7CeramicCard(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (hasDescription) _buildExpandableDescription(),
                Theme(
                  data: theme.copyWith(
                    chipTheme: theme.chipTheme.copyWith(
                      backgroundColor: tokens.surfaceSubtle,
                      side: BorderSide(color: tokens.border),
                      shape: const StadiumBorder(),
                    ),
                  ),
                  child: PlayerVideoTags(session: _tagSession),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 创建放在“记笔记”左侧的学习清单按钮，并根据加入状态切换文字和图标。
  Widget _buildCurrentVideoLearningListButton() {
    final LearningListEntry? currentEntry = _currentLearningListEntry;
    final bool busy =
        _learningListLoading || _addingLearningBvid == _activeVideo.bvid;
    return PlayerLibraryAction(
      tooltip: currentEntry == null ? '加入学习清单' : '取消加入学习清单',
      key: const Key('current-video-learning-list-button'),
      busy: busy && !_choosingLearningParts,
      selected: currentEntry != null,
      // 顶部学习清单按钮函数会在加入与取消加入之间切换，并在取消前要求确认。
      onPressed: busy
          ? null
          : () => unawaited(_handleCurrentVideoLearningListTap()),
      icon: currentEntry == null
          ? Icons.playlist_add_rounded
          : Icons.playlist_add_check_rounded,
      label: _learningListLoading
          ? '读取中…'
          : currentEntry == null
          ? '加入 P${_currentPart.pageNumber}'
          : currentEntry.status == LearningListStatus.completed
          ? 'P${_currentPart.pageNumber} 已完成'
          : 'P${_currentPart.pageNumber} 已加入',
    );
  }

  /// 创建最多三行的简介；确实溢出时才显示蓝色展开文字，并保留 @UP 点击能力。
  Widget _buildExpandableDescription() {
    final TextStyle style =
        (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).copyWith(
          color: V7ThemeTokens.of(context).textSecondary,
          height: 1.4,
        );
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final TextPainter painter = TextPainter(
          text: TextSpan(text: _activeVideo.description, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 3,
        )..layout(maxWidth: constraints.maxWidth);
        final bool exceedsThreeLines = painter.didExceedMaxLines;
        painter.dispose();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SelectionArea(
              child: Text.rich(
                TextSpan(style: style, children: _buildDescriptionSpans(style)),
                key: const Key('video-description'),
                maxLines: _descriptionExpanded ? null : 3,
                overflow: _descriptionExpanded
                    ? TextOverflow.visible
                    : TextOverflow.ellipsis,
              ),
            ),
            if (exceedsThreeLines || _descriptionExpanded)
              TextButton(
                key: const Key('toggle-video-description'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                // 展开按钮只改变简介行数，不影响播放器或页面滚动位置。
                onPressed: _toggleDescriptionExpanded,
                child: Text(_descriptionExpanded ? '收起' : '展开'),
              ),
          ],
        );
      },
    );
  }

  /// 把普通简介、结构化 @UP 和 HTTP(S) 地址转换为富文本及可点击入口。
  List<InlineSpan> _buildDescriptionSpans(TextStyle baseStyle) {
    final List<VideoDescriptionSegment> segments =
        _activeVideo.descriptionSegments.isEmpty
        ? <VideoDescriptionSegment>[
            VideoDescriptionSegment(text: _activeVideo.description),
          ]
        : _activeVideo.descriptionSegments;
    return segments
        .map((VideoDescriptionSegment segment) {
          if (segment.isLink) {
            return TextSpan(
              text: segment.text,
              // 外链点击识别器先展示风险确认，不会直接把用户带离应用。
              recognizer: _descriptionLinkRecognizer(segment),
              style: baseStyle.copyWith(
                color: Theme.of(context).colorScheme.primary,
                decoration: TextDecoration.underline,
                decorationColor: Theme.of(context).colorScheme.primary,
              ),
            );
          }
          if (!segment.isMention) {
            return TextSpan(text: segment.text);
          }
          return TextSpan(
            text: segment.text,
            // UP 提及点击识别器让 @ 文本像普通文字一样参与换行，并保持可点击。
            recognizer: _descriptionMentionRecognizer(segment),
            style: baseStyle.copyWith(
              color: Theme.of(context).colorScheme.primary,
            ),
          );
        })
        .toList(growable: false);
  }

  /// 为一个 @UP 片段复用稳定的点击识别器，避免每次重建富文本都泄漏手势对象。
  TapGestureRecognizer _descriptionMentionRecognizer(
    VideoDescriptionSegment segment,
  ) {
    final String key = '${segment.mentionedMid}:${segment.text}';
    final TapGestureRecognizer recognizer = _descriptionMentionRecognizers
        .putIfAbsent(key, TapGestureRecognizer.new);
    recognizer.onTap = () => unawaited(_openDescriptionMention(segment));
    return recognizer;
  }

  /// 为一个外链片段复用稳定的点击识别器，保留原有的安全确认流程。
  TapGestureRecognizer _descriptionLinkRecognizer(
    VideoDescriptionSegment segment,
  ) {
    final String key = '${segment.linkUri}:${segment.text}';
    final TapGestureRecognizer recognizer = _descriptionLinkRecognizers
        .putIfAbsent(key, TapGestureRecognizer.new);
    recognizer.onTap = () => unawaited(_confirmAndOpenDescriptionLink(segment));
    return recognizer;
  }

  /// 释放简介富文本持有的手势识别器，避免播放器退出后仍保留点击回调。
  void _disposeDescriptionRecognizers() {
    for (final TapGestureRecognizer recognizer
        in _descriptionMentionRecognizers.values) {
      recognizer.dispose();
    }
    for (final TapGestureRecognizer recognizer
        in _descriptionLinkRecognizers.values) {
      recognizer.dispose();
    }
    _descriptionMentionRecognizers.clear();
    _descriptionLinkRecognizers.clear();
  }

  /// 打开简介中被提及 UP 主的公开主页，昵称只作为加载前的占位标题。
  Future<void> _openDescriptionMention(VideoDescriptionSegment segment) async {
    final int? mid = segment.mentionedMid;
    if (mid == null || mid <= 0) {
      return;
    }
    await _openOwnerProfile(
      VideoAuthor(mid: mid, name: segment.text.replaceFirst('@', '').trim()),
    );
  }

  /// 展示明确的离开应用风险说明，用户确认后才调用可注入的系统浏览器启动器。
  Future<void> _confirmAndOpenDescriptionLink(
    VideoDescriptionSegment segment,
  ) async {
    final Uri? uri = segment.linkUri;
    if (uri == null || !segment.isLink) {
      return;
    }
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('即将打开外部链接'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text('外部网站的内容和安全性不由焦点哔哩控制，请确认链接可信后再继续。'),
            const SizedBox(height: 12),
            SelectableText(
              uri.toString(),
              key: const Key('external-link-risk-uri'),
              style: TextStyle(
                color: Theme.of(dialogContext).colorScheme.primary,
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            key: const Key('cancel-external-link'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('confirm-external-link'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('继续访问'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    bool opened = false;
    try {
      opened = await (widget.externalLinkLauncher ?? launchExternalLink)(uri);
    } catch (_) {
      opened = false;
    }
    if (!opened && mounted) {
      _showTransientSnackBar('无法打开默认浏览器，请稍后重试。');
    }
  }
}
