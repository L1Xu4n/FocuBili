part of 'player_page.dart';

const int _maximumVisibleDanmakuEntries = 60;

/// 保存一条滚动车道最后加入弹幕的时间和宽度，供后续条目执行追尾碰撞判断。
class _DanmakuScrollingLaneState {
  /// 创建车道尾部状态；时间使用视频毫秒，不受设备刷新率影响。
  const _DanmakuScrollingLaneState({
    required this.startedAt,
    required this.textWidth,
  });

  final int startedAt;
  final double textWidth;
}

/// 保存一条已经完成车道规划和文字布局的弹幕，逐帧绘制不再重新排版文字。
class _DanmakuLayoutItem {
  /// 创建包含原始弹幕、物理车道和两层文字画笔的只读渲染项。
  const _DanmakuLayoutItem({
    required this.entry,
    required this.startsAt,
    required this.lane,
    required this.textWidth,
    required this.textHeight,
    required this.fillPainter,
    required this.outlinePainter,
  });

  final DanmakuEntry entry;
  final Duration startsAt;
  final int lane;
  final double textWidth;
  final double textHeight;
  final TextPainter fillPainter;
  final TextPainter? outlinePainter;
}

/// 以画布宽度、实际轨道数及内容/样式缓存弹幕规划，避免折叠动画逐帧重排文字。
class _DanmakuLanePlanner {
  List<DanmakuEntry>? _cachedEntries;
  double? _cachedCanvasWidth;
  int? _cachedLaneCount;
  DanmakuPreferences? _cachedPreferences;
  List<_DanmakuLayoutItem> _cachedItems = const <_DanmakuLayoutItem>[];
  List<DanmakuEntry> _orderedEntries = const <DanmakuEntry>[];
  List<double?> _textWidths = const <double?>[];
  Map<int, _DanmakuTextLayout> _textLayouts = <int, _DanmakuTextLayout>{};

  /// 释放段落资源，并清除旧内容、宽度和样式的所有规划结果。
  void clear() {
    for (final _DanmakuTextLayout layout in _textLayouts.values) {
      layout.dispose();
    }
    _textLayouts.clear();
    _cachedEntries = null;
    _cachedCanvasWidth = null;
    _cachedLaneCount = null;
    _cachedPreferences = null;
    _cachedItems = const <_DanmakuLayoutItem>[];
    _orderedEntries = const <DanmakuEntry>[];
    _textWidths = const <double?>[];
  }

  /// 按时间顺序规划弹幕车道；没有安全车道时丢弃该条，默认不让文字互相覆盖。
  List<_DanmakuLayoutItem> plan(
    List<DanmakuEntry> entries,
    Size size,
    DanmakuPreferences preferences,
  ) {
    final double laneHeight = preferences.fontSize * 1.55;
    final double displayHeight = size.height * preferences.displayArea;
    final int laneCount = (displayHeight / laneHeight)
        .floor()
        .clamp(1, preferences.laneCount)
        .toInt();
    // 高度本身只影响绘制时的裁切与顶部位置；仅实际车道数参与碰撞规划。
    final bool sameTextBasis =
        _cachedCanvasWidth == size.width &&
        identical(_cachedPreferences, preferences);
    final bool sameTextLayout =
        sameTextBasis && identical(_cachedEntries, entries);
    if (sameTextLayout && _cachedLaneCount == laneCount) {
      return _cachedItems;
    }

    int retainedPlanCount = 0;
    if (!sameTextLayout) {
      // Stable ordering lets the previous segment's suffix match even when
      // several comments have the same timestamp.
      final indexed = entries.indexed.toList()
        ..sort((left, right) {
          final int order = left.$2.position.compareTo(right.$2.position);
          return order == 0 ? left.$1.compareTo(right.$1) : order;
        });
      final ordered = indexed.map((item) => item.$2).toList(growable: false);
      final int retainedStart = sameTextBasis
          ? _retainedSuffixStart(ordered)
          : -1;
      if (retainedStart >= 0) {
        final int retainedCount = _orderedEntries.length - retainedStart;
        final widths = List<double?>.filled(ordered.length, null);
        widths.setRange(0, retainedCount, _textWidths, retainedStart);
        // Only accepted text layouts own painters. Move the retained ones to
        // their new source index; release discarded layouts exactly once.
        final layouts = <int, _DanmakuTextLayout>{};
        for (final entry in _textLayouts.entries) {
          if (entry.key < retainedStart) {
            entry.value.dispose();
          } else {
            layouts[entry.key - retainedStart] = entry.value;
          }
        }
        _textWidths = widths;
        _textLayouts = layouts;
        if (_cachedLaneCount == laneCount) {
          retainedPlanCount = retainedCount;
        }
      } else {
        clear();
        _textWidths = List<double?>.filled(ordered.length, null);
      }
      _cachedEntries = entries;
      _cachedCanvasWidth = size.width;
      _cachedPreferences = preferences;
      _orderedEntries = ordered;
    }
    final List<_DanmakuScrollingLaneState?> scrollingLanes =
        List<_DanmakuScrollingLaneState?>.filled(laneCount, null);
    final int travelDurationMilliseconds =
        (preferences.scrollDurationSeconds * 1000).round();
    final DanmakuLaunchScheduler launchScheduler = DanmakuLaunchScheduler(
      travelDuration: Duration(milliseconds: travelDurationMilliseconds),
      maximumVisibleEntries: _maximumVisibleDanmakuEntries,
    );
    final List<_DanmakuLayoutItem> items = <_DanmakuLayoutItem>[];
    final Map<int, _DanmakuTextLayout> nextLayouts =
        <int, _DanmakuTextLayout>{};
    if (retainedPlanCount > 0) {
      // Carry prior decisions (including previously dropped entries). Seed the
      // scheduler and lanes with the accepted layout objects, preserving their
      // launch times and trajectories while new comments are appended.
      final previousItems = <TextPainter, _DanmakuLayoutItem>{
        for (final item in _cachedItems) item.fillPainter: item,
      };
      for (int index = 0; index < retainedPlanCount; index += 1) {
        final layout = _textLayouts.remove(index);
        if (layout == null) {
          continue;
        }
        final item = previousItems[layout.fillPainter]!;
        nextLayouts[index] = layout;
        items.add(item);
        launchScheduler.commit(item.startsAt);
        scrollingLanes[item.lane] = _DanmakuScrollingLaneState(
          startedAt: item.startsAt.inMilliseconds,
          textWidth: item.textWidth,
        );
      }
    }
    for (
      int index = retainedPlanCount;
      index < _orderedEntries.length;
      index += 1
    ) {
      final DanmakuEntry entry = _orderedEntries[index];
      final Duration? scheduledStart = launchScheduler.candidateFor(
        entry.position,
      );
      if (scheduledStart == null) {
        continue;
      }
      // 轨道数变化时复用已有段落与宽度。只保留入轨段落；被丢弃条目仅缓存
      // 宽度，避免在收缩/展开画布时长期持有高密度弹幕的全部 TextPainter。
      final _DanmakuTextLayout? cachedLayout = _textLayouts[index];
      _DanmakuTextLayout? textLayout = cachedLayout;
      final double textWidth = _textWidths[index] ??=
          (textLayout ??= _buildTextLayout(
            entry,
            size.width,
            preferences,
          )).width;
      final int startedAt = scheduledStart.inMilliseconds;
      final int preferredLane =
          (startedAt ~/ 100 + entry.content.hashCode).abs() % laneCount;
      // 顶部、底部和反向类型只保留为筛选来源，展示时统一进入右到左滚动车道。
      final int lane = _findScrollingLane(
        laneStates: scrollingLanes,
        startedAt: startedAt,
        newTextWidth: textWidth,
        canvasWidth: size.width,
        durationMilliseconds: travelDurationMilliseconds,
        preferredLane: preferredLane,
      );
      if (lane < 0) {
        if (cachedLayout == null) {
          textLayout?.dispose();
        }
        continue;
      }
      textLayout ??= _buildTextLayout(entry, size.width, preferences);
      _textLayouts.remove(index);
      nextLayouts[index] = textLayout;
      launchScheduler.commit(scheduledStart);
      scrollingLanes[lane] = _DanmakuScrollingLaneState(
        startedAt: startedAt,
        textWidth: textLayout.width,
      );
      items.add(
        _DanmakuLayoutItem(
          entry: entry,
          startsAt: scheduledStart,
          lane: lane,
          textWidth: textLayout.width,
          textHeight: textLayout.height,
          fillPainter: textLayout.fillPainter,
          outlinePainter: textLayout.outlinePainter,
        ),
      );
    }
    items.sort(
      (_DanmakuLayoutItem left, _DanmakuLayoutItem right) =>
          left.startsAt.compareTo(right.startsAt),
    );
    // 仍在新规划中的段落已转移至 nextLayouts，释放其余不再入轨的段落。
    for (final _DanmakuTextLayout layout in _textLayouts.values) {
      layout.dispose();
    }
    _textLayouts = nextLayouts;
    _cachedLaneCount = laneCount;
    _cachedItems = List<_DanmakuLayoutItem>.unmodifiable(items);
    return _cachedItems;
  }

  /// A continuous render window drops an old prefix and/or appends a new
  /// suffix. An unrelated source replacement must not inherit the old plan.
  int _retainedSuffixStart(List<DanmakuEntry> ordered) {
    if (ordered.isEmpty || _orderedEntries.isEmpty) {
      return -1;
    }
    final int start = _orderedEntries.indexWhere(
      (entry) => identical(entry, ordered.first),
    );
    if (start < 0) {
      return -1;
    }
    final int retained = _orderedEntries.length - start;
    if (retained > ordered.length ||
        (start == 0 && retained == ordered.length)) {
      return -1;
    }
    for (int i = 0; i < retained; i++) {
      if (!identical(_orderedEntries[start + i], ordered[i])) {
        return -1;
      }
    }
    return start;
  }

  /// 为单条弹幕创建可重复绘制的填充与描边段落，重复内容会附带合并计数。
  _DanmakuTextLayout _buildTextLayout(
    DanmakuEntry entry,
    double canvasWidth,
    DanmakuPreferences preferences,
  ) {
    final String displayText = entry.repeatCount > 1
        ? '${entry.content} ×${entry.repeatCount}'
        : entry.content;
    final Color fillColor = _DanmakuPainter.colorForEntry(
      entry,
    ).withValues(alpha: preferences.opacity);
    final TextPainter fillPainter = TextPainter(
      text: TextSpan(
        text: displayText,
        style: _DanmakuPainter.textStyleFor(
          preferences,
        ).copyWith(color: fillColor),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: canvasWidth * 0.92);
    final TextPainter? outlinePainter = preferences.strokeWidth <= 0
        ? null
        : (TextPainter(
            text: TextSpan(
              text: displayText,
              style: _DanmakuPainter.textStyleFor(preferences).copyWith(
                foreground: Paint()
                  ..style = PaintingStyle.stroke
                  ..strokeWidth = preferences.strokeWidth * 2
                  ..color = _DanmakuPainter.outlineColorFor(
                    fillColor,
                  ).withValues(alpha: preferences.opacity),
                shadows: null,
              ),
            ),
            textDirection: TextDirection.ltr,
            maxLines: 1,
            ellipsis: '…',
          )..layout(maxWidth: canvasWidth * 0.92));
    return _DanmakuTextLayout(
      width: fillPainter.width,
      height: fillPainter.height,
      fillPainter: fillPainter,
      outlinePainter: outlinePainter,
    );
  }

  /// 从期望车道开始寻找不会在进入或离屏前追尾的滚动弹幕车道。
  int _findScrollingLane({
    required List<_DanmakuScrollingLaneState?> laneStates,
    required int startedAt,
    required double newTextWidth,
    required double canvasWidth,
    required int durationMilliseconds,
    required int preferredLane,
  }) {
    for (int offset = 0; offset < laneStates.length; offset += 1) {
      final int lane = (preferredLane + offset) % laneStates.length;
      if (_canUseScrollingLane(
        previous: laneStates[lane],
        startedAt: startedAt,
        newTextWidth: newTextWidth,
        canvasWidth: canvasWidth,
        durationMilliseconds: durationMilliseconds,
      )) {
        return lane;
      }
    }
    return -1;
  }

  /// 同时检查旧弹幕是否完整进入画面，以及更宽的新弹幕是否会在旧弹幕离屏前追上。
  bool _canUseScrollingLane({
    required _DanmakuScrollingLaneState? previous,
    required int startedAt,
    required double newTextWidth,
    required double canvasWidth,
    required int durationMilliseconds,
  }) {
    if (previous == null) {
      return true;
    }
    final int elapsedMilliseconds = startedAt - previous.startedAt;
    if (elapsedMilliseconds <= 0) {
      return false;
    }
    if (elapsedMilliseconds >= durationMilliseconds) {
      return true;
    }
    final double progress = elapsedMilliseconds / durationMilliseconds;
    final double previousX =
        canvasWidth - (canvasWidth + previous.textWidth) * progress;
    final double previousRight = previousX + previous.textWidth;
    if (previousRight > canvasWidth) {
      return false;
    }
    if (previous.textWidth < newTextWidth &&
        previousRight * newTextWidth >
            canvasWidth * (canvasWidth - previousX)) {
      return false;
    }
    return true;
  }
}

/// 持有一条弹幕的文字段落，由规划器在尺寸或内容失效时释放。
class _DanmakuTextLayout {
  /// 创建已经完成 layout 的填充与可选描边画笔。
  const _DanmakuTextLayout({
    required this.width,
    required this.height,
    required this.fillPainter,
    required this.outlinePainter,
  });

  final double width;
  final double height;
  final TextPainter fillPainter;
  final TextPainter? outlinePainter;

  /// 释放不再需要的段落，避免高密度弹幕产生持续内存压力。
  void dispose() {
    fillPainter.dispose();
    outlinePainter?.dispose();
  }
}

/// 在播放器画面上绘制已经预排版的弹幕，只在当前可见时间窗口遍历有限条目。
class _DanmakuPainter extends CustomPainter {
  /// 按配置生成共享文字样式；具体颜色和描边由单条布局阶段补充。
  static TextStyle textStyleFor(DanmakuPreferences preferences) => TextStyle(
    fontSize: preferences.fontSize,
    fontWeight: FontWeight.w600,
    height: 1.15,
  );

  /// 把 B 站返回的 RGB 整数颜色转换为带不透明 Alpha 的 Flutter 颜色。
  static Color colorForEntry(DanmakuEntry entry) {
    return Color(0xFF000000 | (entry.color & 0xFFFFFF));
  }

  /// 深色文字使用白描边，其余颜色使用黑描边，保证亮暗视频画面上都可阅读。
  static Color outlineColorFor(Color fillColor) {
    return fillColor.computeLuminance() < 0.28 ? Colors.white : Colors.black;
  }

  /// 创建由帧控制器驱动的画笔；原生播放器状态只负责周期性校准时间锚点。
  _DanmakuPainter({
    required this.entries,
    required this.positionAnchor,
    required this.playbackSpeed,
    required this.frameController,
    required this.lanePlanner,
    required this.preferences,
  }) : super(repaint: frameController);

  final List<DanmakuEntry> entries;
  final Duration positionAnchor;
  final double playbackSpeed;
  final AnimationController frameController;
  final _DanmakuLanePlanner lanePlanner;
  final DanmakuPreferences preferences;

  /// 将真实帧间时间乘播放倍速后加到原生锚点，使弹幕和视频使用同一时间轴。
  Duration _currentPosition() {
    final int realElapsedMicroseconds =
        (frameController.value * frameController.duration!.inMicroseconds)
            .round();
    return DanmakuTimeline.advance(
      positionAnchor: positionAnchor,
      realElapsed: Duration(microseconds: realElapsedMicroseconds),
      playbackSpeed: playbackSpeed,
    );
  }

  /// 绘制当前可见弹幕；段落、宽高和车道均复用缓存，不在每一帧重新 layout。
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || entries.isEmpty) {
      return;
    }
    final Duration position = _currentPosition();
    final List<_DanmakuLayoutItem> items = lanePlanner.plan(
      entries,
      size,
      preferences,
    );
    final Duration lookBehind = Duration(
      milliseconds: (preferences.scrollDurationSeconds * 1000).round() + 1000,
    );
    final int firstCandidate = _firstCandidateIndex(
      items,
      position - lookBehind,
    );
    int paintedEntries = 0;
    for (int index = firstCandidate; index < items.length; index += 1) {
      final _DanmakuLayoutItem item = items[index];
      if (item.startsAt > position ||
          paintedEntries >= _maximumVisibleDanmakuEntries) {
        break;
      }
      final Duration elapsed = position - item.startsAt;
      final double x = _horizontalOffsetForItem(item, elapsed, size.width);
      if (x >= size.width || x + item.textWidth <= 0) {
        continue;
      }
      final double displayHeight = size.height * preferences.displayArea;
      final double maximumTop = (displayHeight - item.textHeight)
          .clamp(0, double.infinity)
          .toDouble();
      final double y = (item.lane * preferences.fontSize * 1.55)
          .clamp(0, maximumTop)
          .toDouble();
      item.outlinePainter?.paint(canvas, Offset(x, y));
      item.fillPainter.paint(canvas, Offset(x, y));
      paintedEntries += 1;
    }
  }

  /// 使用二分查找跳过已经完整离屏的条目，避免六分钟大段每帧从头扫描。
  int _firstCandidateIndex(List<_DanmakuLayoutItem> items, Duration threshold) {
    int lower = 0;
    int upper = items.length;
    while (lower < upper) {
      final int middle = (lower + upper) ~/ 2;
      if (items[middle].startsAt < threshold) {
        lower = middle + 1;
      } else {
        upper = middle;
      }
    }
    return lower;
  }

  /// 计算统一的右到左横坐标；原顶部、底部和反向类型不会再从中间或左边生成。
  double _horizontalOffsetForItem(
    _DanmakuLayoutItem item,
    Duration elapsed,
    double canvasWidth,
  ) {
    return DanmakuTimeline.horizontalOffsetForDisplayMode(
      mode: item.entry.mode,
      elapsed: elapsed,
      canvasWidth: canvasWidth,
      textWidth: item.textWidth,
      travelDuration: Duration(
        milliseconds: (preferences.scrollDurationSeconds * 1000).round(),
      ),
    );
  }

  /// 当时间锚点、速度、样式、条目或规划器变化时请求静态重绘；连续移动由动画直接触发。
  @override
  bool shouldRepaint(covariant _DanmakuPainter oldDelegate) {
    return oldDelegate.positionAnchor != positionAnchor ||
        oldDelegate.playbackSpeed != playbackSpeed ||
        !identical(oldDelegate.preferences, preferences) ||
        !identical(oldDelegate.entries, entries) ||
        oldDelegate.lanePlanner != lanePlanner;
  }
}
