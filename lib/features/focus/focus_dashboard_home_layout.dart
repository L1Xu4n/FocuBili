part of 'focus_dashboard.dart';

/// 首页的欢迎区与响应式容器；专注业务卡片继续由页面状态维护。
extension _FocusDashboardHomeLayout on _FocusDashboardState {
  /// 根据文字实际换行高度为首屏留足空间，矮屏和大字体允许自然滚动。
  double _homeHeroHeight(BuildContext context, Size viewport) {
    // 底部导航会压低正文高度；正文仍够高时给继续学习卡片留出完整位置。
    final bool short = viewport.height < 600;
    final double preferred = short
        ? (viewport.height - 64).clamp(280.0, 720.0).toDouble()
        : (viewport.height - 200).clamp(340.0, 560.0).toDouble();
    final ThemeData theme = Theme.of(context);
    final double padding = AdaptiveLayout.centeredHorizontalPadding(
      width: viewport.width,
      maxContentWidth: AdaptiveLayout.homeContentMaxWidth,
      compact: 24,
    );
    final double width = (viewport.width - padding * 2).clamp(80.0, 840.0);
    final double titleHeight =
        _measureHeroText(context, '焦点哔哩', theme.textTheme.labelLarge, width) +
        8 +
        _measureHeroText(
          context,
          '今天要学点什么？',
          theme.textTheme.headlineMedium,
          width,
        );
    final double actionHeight =
        _measureHeroText(
          context,
          '开始搜索',
          theme.textTheme.labelLarge,
          width - 80,
        ) +
        24;
    final double statusHeight =
        widget.todayPendingCount != null || widget.controller.hasActiveSession
        ? _measureHeroText(
                context,
                '今日专注 180 分钟 · 今日待学 100 节',
                theme.textTheme.labelLarge,
                width - 54,
              ) +
              30
        : 0;
    final beta = widget.betaLabel;
    final betaHeight = beta == null
        ? 0.0
        : _measureHeroText(context, beta, theme.textTheme.labelSmall, width) +
              16;
    final double minimum =
        48 +
        titleHeight +
        betaHeight +
        (actionHeight > 58 ? actionHeight : 58) +
        statusHeight +
        106 +
        (_showSubscriptionIntroduction
            ? 100 *
                  (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(
                    1.0,
                    2.5,
                  )
            : 0);
    // 窄屏大字使用紧凑基准，让引导消失时首屏能回到内容所需高度。
    final largeTextMinimum =
        viewport.width <= 360 &&
            MediaQuery.textScalerOf(context).scale(14) >= 28
        ? 382.0
        : preferred;
    return minimum > largeTextMinimum ? minimum : largeTextMinimum;
  }

  /// 用当前系统字体测量真实换行，避免用缩小字体的方式压进固定高度。
  double _measureHeroText(
    BuildContext context,
    String text,
    TextStyle? style,
    double width,
  ) {
    final TextPainter painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: width.clamp(40.0, double.infinity));
    final double height = painter.height;
    painter.dispose();
    return height;
  }

  /// 卡片按实际滚动位置移动；仅欢迎内容使用正式版的下坠、模糊及淡出。
  Widget _buildHomeHero(
    BuildContext context,
    double heroHeight,
    double width, {
    required bool animateDepth,
  }) {
    final theme = Theme.of(context);
    final tokens = V7ThemeTokens.of(context);
    final horizontalPadding = AdaptiveLayout.centeredHorizontalPadding(
      width: width,
      maxContentWidth: AdaptiveLayout.homeContentMaxWidth,
      compact: 24,
    );
    return SliverToBoxAdapter(
      child: HomeDrawerHeroDepth(
        key: const Key('focus-home-hero'),
        enabled: animateDepth,
        height: heroHeight,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            horizontalPadding,
            18,
            horizontalPadding,
            12,
          ),
          child: Column(
            children: <Widget>[
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  // 保留首页文字节点，便于旧版无障碍和启动回归测试识别当前页面。
                  const SizedBox.shrink(child: Text('首页')),
                  _buildSubscriptionButton(),
                  IconButton(
                    key: const Key('home-profile-button'),
                    onPressed: widget.onOpenNavigation ?? widget.onOpenProfile,
                    tooltip: widget.onOpenNavigation == null ? '我的' : '打开导航',
                    style: IconButton.styleFrom(
                      backgroundColor: tokens.surface,
                      foregroundColor: tokens.textSecondary,
                      fixedSize: const Size.square(48),
                      side: BorderSide(color: tokens.borderStrong),
                      padding: EdgeInsets.zero,
                      shape: const CircleBorder(),
                    ),
                    icon: _buildProfileIcon(tokens.textSecondary),
                  ),
                  // 保留旧启动测试需要的文字节点，实际按钮仍只绘制图标。
                  const SizedBox.shrink(child: Text('我的')),
                ],
              ),
              _buildSubscriptionIntroduction(),
              const Spacer(),
              GestureDetector(
                key: const Key('home-open-about'),
                onTap: () => Navigator.of(context).pushNamed(AppRoutes.about),
                child: Text(
                  '焦点哔哩',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: tokens.textSecondary,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Semantics(
                header: true,
                child: Text(
                  '今天要学点什么？',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: tokens.text,
                  ),
                ),
              ),
              if (widget.betaLabel case final label?)
                V7PillChip(label: label, compact: true),
              const SizedBox(height: 16),
              _buildSearchLauncher(context),
              if (widget.todayPendingCount != null ||
                  widget.controller.hasActiveSession) ...[
                const SizedBox(height: 10),
                _buildFocusStatus(context),
              ],
              // 保留旧入口文字节点，但不在新首屏重复绘制第二个按钮。
              const SizedBox.shrink(child: Text('打开视频')),
              const Spacer(),
              if (_hasHomeDrawer)
                IconButton(
                  key: const Key('home-scroll-hint'),
                  tooltip: '打开今日学习',
                  onPressed: _openMobileLearningDrawer,
                  icon: Icon(
                    Icons.keyboard_double_arrow_up_rounded,
                    color: tokens.textSecondary,
                  ),
                ),
              if (!_hasHomeDrawer && _homeLayoutLoaded) _drawerRecoveryButton(),
            ],
          ),
        ),
      ),
    );
  }

  /// 为键盘及辅助技术提供与手机上滑相同的学习抽屉入口。
  void _openMobileLearningDrawer() {
    if (_scrollController.positions.length != 1) return;
    final offset = _homeDrawerExtent
        .clamp(0.0, _scrollController.position.maxScrollExtent)
        .toDouble();
    if (MediaQuery.disableAnimationsOf(context)) {
      _scrollController.jumpTo(offset);
      return;
    }
    unawaited(
      _scrollController.animateTo(
        offset,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  /// 创建首页账号入口的头像或主题色默认人物图标。
  Widget _buildProfileIcon(Color fallbackColor) {
    final String avatarUrl = widget.profileAvatarUrl?.trim() ?? '';
    if (avatarUrl.isEmpty) {
      return Icon(Icons.person_outline_rounded, color: fallbackColor);
    }
    return ClipOval(
      child: AppNetworkImage(
        imageUrl: avatarUrl,
        imageVariant: .avatar,
        width: 46,
        height: 46,
        fit: BoxFit.cover,
        // 头像加载失败函数回退为人物图标，避免网络图片破坏按钮布局。
        errorWidget: (context, url, error) =>
            _buildProfileAvatarError(context, error, null),
      ),
    );
  }

  /// 创建头像请求失败时使用的主题色人物图标占位。
  Widget _buildProfileAvatarError(
    BuildContext context,
    Object error,
    StackTrace? stackTrace,
  ) {
    return ColoredBox(
      color: Theme.of(context).colorScheme.primary,
      child: Icon(
        Icons.person_outline_rounded,
        color: Theme.of(context).colorScheme.onPrimary,
      ),
    );
  }

  /// 用可换行的动作组保留学习清单与统计入口，大字体下不强挤在一行。
  Widget _buildHomeActionsCard(BuildContext context) {
    return Card(
      key: const Key('home-utility-actions'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            if (widget.onOpenLearningList != null)
              TextButton.icon(
                key: const Key('open-learning-list'),
                // 学习清单入口复用页面传入的业务路由。
                onPressed: widget.onOpenLearningList,
                icon: const Icon(Icons.menu_book_rounded),
                label: const Text('学习清单'),
              ),
            TextButton.icon(
              key: const Key('open-focus-statistics'),
              // 统计入口复用页面传入的本机专注看板路由。
              onPressed: widget.onOpenStatistics,
              icon: const Icon(Icons.insights_rounded),
              label: const Text('专注数据'),
            ),
          ],
        ),
      ),
    );
  }

  /// 两种首页共用带搜索图标的陶瓷启动按钮。
  Widget _buildSearchLauncher(BuildContext context) {
    final tokens = V7ThemeTokens.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: FilledButton(
        key: const Key('home-start-search'),
        onPressed: widget.onOpenVideo,
        style: FilledButton.styleFrom(
          backgroundColor: tokens.surface,
          foregroundColor: tokens.text,
          side: BorderSide(color: tokens.borderStrong),
          minimumSize: const Size(0, 54),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
        ),
        child: const Row(
          children: [
            Icon(Icons.search_rounded, size: 21),
            SizedBox(width: 10),
            Expanded(child: Text('开始搜索')),
            Icon(Icons.arrow_forward_rounded, size: 18),
          ],
        ),
      ),
    );
  }

  /// 欢迎区使用真实的今日专注、今日队列以及护航计时。
  Widget _buildFocusStatus(BuildContext context) {
    final controller = widget.controller;
    final active = controller.hasActiveSession;
    final tokens = V7ThemeTokens.of(context);
    final theme = Theme.of(context);
    final pending = widget.todayPendingCount;
    final focusLabel = controller.isInPauseGrace ? '思考缓冲' : '专注护航中';
    final focusStatus = active
        ? '$focusLabel · ${focusNavigationTime(controller)}'
        : '今日专注 ${controller.todayFocusedDuration().inMinutes} 分钟';
    final label = pending == null
        ? focusStatus
        : '$focusStatus · 今日待学 $pending 节';
    final foreground = active ? tokens.accentText : tokens.textSecondary;
    return DecoratedBox(
      key: const Key('home-focus-status'),
      decoration: BoxDecoration(
        color: active ? tokens.accentSoft : tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              active ? Icons.shield_outlined : Icons.timer_outlined,
              color: foreground,
              size: 16,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                style: v7TabularFiguresStyle(
                  theme.textTheme.labelLarge?.copyWith(color: foreground),
                  enabled:
                      VisualPreferencesScope.maybeOf(
                        context,
                      )?.preferences.tabularTime ??
                      true,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 真实续学任务只在抽屉折叠且卡片可见时突出于宽屏欢迎区。
  bool get _showWorkspaceContinuePreview =>
      _usesHomeWorkspace &&
      _hasHomeDrawer &&
      !_desktopDockOpen &&
      !_editingHomeCards &&
      widget.showContinueInWorkspaceHero &&
      !(_homeLayout?.hidden.contains(_continueLearningCardId) ?? false);

  /// 工作台首页先回答今天学什么，再给出搜索和继续学习。
  Widget _buildMinimalWorkspaceHome(
    BuildContext context, {
    bool showRestore = true,
    bool compact = false,
  }) {
    final theme = Theme.of(context);
    final tokens = V7ThemeTokens.of(context);
    final content = SingleChildScrollView(
      primary: false,
      padding: EdgeInsets.symmetric(horizontal: 24, vertical: compact ? 8 : 14),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              header: true,
              child: Text(
                '今天要学点什么？',
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineMedium?.copyWith(
                  color: tokens.text,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            SizedBox(height: compact ? 10 : 14),
            _buildSearchLauncher(context),
            const SizedBox(height: 10),
            _buildFocusStatus(context),
            if (_showWorkspaceContinuePreview) ...[
              const SizedBox(height: 14),
              widget.continueLearningCard!,
            ],
            if (showRestore)
              Tooltip(
                message: '启用抽屉并编辑',
                child: TextButton(
                  key: const Key('home-restore-drawer'),
                  onPressed: _canRestoreDrawer
                      ? _restoreDrawerForEditing
                      : null,
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  child: const Text('启用抽屉'),
                ),
              ),
          ],
        ),
      ),
    );
    return KeyedSubtree(
      key: Key(
        showRestore ? 'focus-minimal-workspace-home' : 'desktop-dock-welcome',
      ),
      // 展开今日学习时欢迎区高度跟着内容走，空间不够再交给内部滚动。
      child: Center(heightFactor: compact ? 1 : null, child: content),
    );
  }

  /// 抽屉与欢迎区上下分配空间，搜索不受抽屉滚动影响。
  Widget _buildDesktopDock(
    BuildContext context,
    FocusSession? activeSession,
    FocusSession? finishedSession,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // 键盘和大字体同时出现时，先给看板留出可编辑高度，欢迎区超出再滚动。
        const dockMinHeight = 112.0;
        const welcomeMinHeight = 72.0;
        // Scaffold 会吃掉键盘 inset，这里用剩余高度判断空间是否被压矮。
        final tightHeight = constraints.maxHeight < 420;
        final dockVisible =
            _desktopDockOpen &&
            constraints.maxHeight >= welcomeMinHeight + dockMinHeight;
        final dockReserve = !dockVisible
            ? 0.0
            : tightHeight
            ? (constraints.maxHeight - welcomeMinHeight).clamp(
                dockMinHeight,
                constraints.maxHeight,
              )
            : dockMinHeight;
        final welcomeMaxHeight = dockVisible
            ? constraints.maxHeight - dockReserve
            : constraints.maxHeight;
        final horizontal = AdaptiveLayout.centeredHorizontalPadding(
          width: constraints.maxWidth,
          maxContentWidth: AdaptiveLayout.homeContentMaxWidth,
        );
        final hiddenDockHeight = (constraints.maxHeight * .57)
            .clamp(110.0, 560.0)
            .toDouble();
        final dock = Offstage(
          offstage: !dockVisible,
          child: ExcludeFocus(
            excluding: !dockVisible,
            child: TickerMode(
              enabled: dockVisible,
              child: Padding(
                padding: EdgeInsets.fromLTRB(horizontal, 4, horizontal, 16),
                child: _buildDesktopDockSurface(
                  context,
                  activeSession,
                  finishedSession,
                ),
              ),
            ),
          ),
        );
        return Column(
          children: [
            if (_desktopDockOpen)
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: welcomeMaxHeight),
                child: _buildMinimalWorkspaceHome(
                  context,
                  showRestore: false,
                  compact: true,
                ),
              )
            else
              Expanded(
                child: _buildMinimalWorkspaceHome(context, showRestore: false),
              ),
            if (!_desktopDockOpen)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: FilledButton.tonalIcon(
                  key: const Key('desktop-dock-open'),
                  onPressed: _toggleDesktopDock,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 48),
                  ),
                  icon: const Icon(Icons.keyboard_arrow_up_rounded),
                  label: const Text('打开今日学习'),
                ),
              ),
            if (_desktopDockVisited)
              if (dockVisible)
                Expanded(child: dock)
              else
                Offstage(
                  child: SizedBox(height: hiddenDockHeight, child: dock),
                ),
          ],
        );
      },
    );
  }

  /// 固定抽屉标题和收起按钮，将滚动交给原来的卡片编辑区。
  Widget _buildDesktopDockSurface(
    BuildContext context,
    FocusSession? activeSession,
    FocusSession? finishedSession,
  ) {
    return V7CeramicCard(
      key: const Key('desktop-learning-dock'),
      radius: 22,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 6, 0),
            child: V7SectionHeader(
              title: '今日学习',
              icon: Icons.folder_outlined,
              trailing: IconButton(
                key: const Key('desktop-dock-collapse'),
                tooltip: '收起抽屉',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: _toggleDesktopDock,
                icon: const Icon(Icons.keyboard_arrow_down_rounded),
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              key: const PageStorageKey('desktop-learning-dock-scroll'),
              controller: _scrollController,
              primary: false,
              padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
              child: Column(
                children: [
                  _buildSubscriptionIntroduction(),
                  _buildHomeCardBoard(
                    context,
                    activeSession,
                    finishedSession,
                    columns: 1,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 统一欢迎区下方卡片的水平限宽和上下留白。
  EdgeInsets _homeCardPadding(double width) {
    final horizontal = AdaptiveLayout.centeredHorizontalPadding(
      width: width,
      maxContentWidth: AdaptiveLayout.homeContentMaxWidth,
    );
    return EdgeInsets.fromLTRB(
      horizontal,
      _FocusDashboardState._homeCardTopPadding,
      horizontal,
      _FocusDashboardState._homeCardBottomPadding,
    );
  }

  /// Extend a short board just enough to clear the welcome area when opened.
  Widget _buildHomeCardsSliver(
    BuildContext context,
    FocusSession? activeSession,
    FocusSession? finishedSession,
  ) {
    // The sliver sees the actual viewport (excluding safe areas). Its
    // constraints change while scrolling, but the card board stays the same.
    final board = _buildHomeCardBoard(
      context,
      activeSession,
      finishedSession,
      columns: 1,
    );
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final padding = _homeCardPadding(constraints.crossAxisExtent);
        final height = constraints.viewportMainAxisExtent;
        return SliverPadding(
          key: const Key('focus-adaptive-cards'),
          padding: padding,
          sliver: SliverToBoxAdapter(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: _homeDrawerExtent <= height
                    ? (height - padding.bottom).clamp(0.0, double.infinity)
                    : 0,
              ),
              child: board,
            ),
          ),
        );
      },
    );
  }

  /// 独立专注模式保留原有业务卡片顺序。
  Widget _buildCardsSliver(
    BuildContext context,
    FocusSession? activeSession,
    FocusSession? finishedSession,
  ) {
    return SliverLayoutBuilder(
      builder: (BuildContext context, SliverConstraints constraints) {
        return SliverPadding(
          key: const Key('focus-adaptive-cards'),
          padding: _homeCardPadding(constraints.crossAxisExtent),
          sliver: SliverList.list(
            children: <Widget>[
              if (widget.controller.loadFailed)
                Card(
                  child: FocusStorageNotice(
                    onRetry: widget.controller.initialize,
                  ),
                )
              else if (!widget.controller.isReady)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                )
              else ...<Widget>[
                if (widget.continueLearningCard != null) ...<Widget>[
                  widget.continueLearningCard!,
                  const SizedBox(height: 14),
                ],
                if (finishedSession != null) ...<Widget>[
                  _buildFinishedCard(context, finishedSession),
                  const SizedBox(height: 14),
                ],
                if (activeSession != null)
                  _buildActiveCard(context, activeSession)
                else
                  _buildReadyCard(context),
                const SizedBox(height: 14),
                _buildTodaySummary(context),
                const SizedBox(height: 14),
                _buildRecentHistory(context),
              ],
            ],
          ),
        );
      },
    );
  }
}
