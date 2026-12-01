import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme/v7_palette.dart';
import '../../core/widgets/v7_surface.dart';
import '../../models/focus_session.dart';
import '../../services/focus_preferences_service.dart';
import 'focus_do_not_disturb.dart';
import 'focus_interruption_dialog.dart';
import 'focus_mode_picker.dart';
import 'focus_storage_notice.dart';
import 'focus_timer_controller.dart';

/// 提供播放器内开始和控制专注的底部面板。
class PlayerFocusSheet extends StatefulWidget {
  /// 创建播放器专注面板，并携带当前视频与分P来源信息。
  const PlayerFocusSheet({
    super.key,
    required this.controller,
    required this.defaultGoal,
    required this.partRemainingDuration,
    required this.bvid,
    required this.videoTitle,
    required this.partCid,
    required this.partPageNumber,
    required this.partTitle,
    this.videoIsPlaying = true,
    this.sourceFramePath,
    this.sourcePosition = Duration.zero,
  });

  final FocusTimerController controller;
  final String defaultGoal;
  final Duration partRemainingDuration;
  final String bvid;
  final String videoTitle;
  final int partCid;
  final int partPageNumber;
  final String partTitle;
  final bool videoIsPlaying;
  final String? sourceFramePath;
  final Duration sourcePosition;

  /// 创建保存目标输入和时长选择的面板状态。
  @override
  State<PlayerFocusSheet> createState() => _PlayerFocusSheetState();
}

/// 管理播放器专注面板中的表单、确认和控制器操作。
class _PlayerFocusSheetState extends State<PlayerFocusSheet> {
  late final TextEditingController _goalController;
  FocusSessionMode _mode = FocusSessionMode.pomodoro;
  int _pomodoroMinutes = 25;
  int? _pauseGraceMinutes;

  /// 初始化默认目标，并监听输入变化以更新开始按钮。
  @override
  void initState() {
    super.initState();
    _goalController = TextEditingController(text: widget.defaultGoal);
    _goalController.addListener(_handleGoalChanged);
    unawaited(_loadPauseGrace());
  }

  /// 读取本机缓冲档位用于说明；存储异常时由控制器采用默认值。
  Future<void> _loadPauseGrace() async {
    try {
      final preferences = await FocusPreferencesService().load();
      if (mounted) {
        setState(() => _pauseGraceMinutes = preferences.pauseGraceMinutes);
      }
    } catch (_) {
      // 专注仍可使用默认缓冲。
    }
  }

  /// 目标文字变化时刷新面板，不提前创建专注记录。
  void _handleGoalChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  /// 返回当前选择对应的实际计划时长。
  Duration? _selectedDuration() => FocusModePicker.plannedDurationFor(
    mode: _mode,
    pomodoroMinutes: _pomodoroMinutes,
    partRemainingDuration: widget.partRemainingDuration,
  );

  /// 从播放器创建带视频和分P来源的新专注记录。
  Future<void> _startFocus() async {
    final duration = _selectedDuration();
    if (duration == null) return;
    final bool started = await widget.controller.startFocus(
      goal: _goalController.text,
      duration: duration,
      mode: _mode,
      targetBvid: widget.bvid,
      targetPartCid: widget.partCid,
      pauseGraceMinutes: _pauseGraceMinutes,
      sourceBvid: widget.bvid,
      sourceVideoTitle: widget.videoTitle,
      sourcePartCid: widget.partCid,
      sourcePartPageNumber: widget.partPageNumber,
      sourcePartTitle: widget.partTitle,
      sourceFramePath: widget.sourceFramePath,
      sourcePosition: widget.sourcePosition,
      startImmediately: true,
    );
    if (!mounted) {
      return;
    }
    if (!started) {
      _showMessage('暂时无法开始专注，请检查目标和所选时长。');
      return;
    }
    await handleDoNotDisturbAfterFocusStart(context, widget.controller);
    if (!mounted) {
      return;
    }
    FocusScope.of(context).unfocus();
  }

  /// 给当前专注延长五分钟，并在达到三小时上限时显示提示。
  Future<void> _extendFiveMinutes() async {
    final bool extended = await widget.controller.extendFocus(
      const Duration(minutes: 5),
    );
    if (mounted && !extended) {
      _showMessage('计划总时长最多为 180 分钟。');
    }
  }

  /// 提前结束前要求用户确认，避免在播放器中误触。
  Future<void> _confirmEndFocus() async {
    final String? reason = await showFocusTerminationReasonDialog(context);
    if (reason != null) {
      await widget.controller.endFocusEarly(reason: reason);
    }
  }

  /// 手动暂停时先鼓励继续，坚持暂停才追加一条打断记录。
  Future<void> _pauseWithEncouragement() async {
    await showFocusInterruptionFlow(
      context,
      controller: widget.controller,
      kind: FocusInterruptionKind.manualPause,
    );
  }

  /// 在当前底部面板上方显示一次短操作提示。
  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// 将倒计时格式化为分秒或时分秒。
  String _formatCountdown(Duration duration) {
    final int totalSeconds = duration.isNegative
        ? 0
        : (duration.inMilliseconds + 999) ~/ 1000;
    final int hours = totalSeconds ~/ 3600;
    final int minutes = (totalSeconds % 3600) ~/ 60;
    final int seconds = totalSeconds % 60;
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:'
          '${seconds.toString().padLeft(2, '0')}';
    }
    return '${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}';
  }

  /// 创建没有活动专注时的目标和时长选择表单。
  Widget _buildReadyContent() {
    if (widget.controller.loadFailed) {
      return FocusStorageNotice(onRetry: widget.controller.initialize);
    }
    return Column(
      key: const Key('player-focus-ready'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextField(
          key: const Key('player-focus-goal'),
          controller: _goalController,
          maxLength: FocusTimerController.maximumGoalCharacters,
          decoration: const InputDecoration(
            labelText: '本次专注目标',
            prefixIcon: Icon(Icons.flag_outlined),
          ),
        ),
        const SizedBox(height: 8),
        FocusModePicker(
          mode: _mode,
          onModeChanged: (mode) => setState(() => _mode = mode),
          pomodoroMinutes: _pomodoroMinutes,
          onPomodoroMinutesChanged: (minutes) =>
              setState(() => _pomodoroMinutes = minutes),
          partRemainingDuration: widget.partRemainingDuration,
          pauseGraceMinutes:
              _pauseGraceMinutes ?? FocusSession.defaultPauseGraceMinutes,
          keyPrefix: 'player-focus',
        ),
      ],
    );
  }

  /// 按控制器的实时状态显示缓冲倒计时或自动挂起提示。
  Widget _buildPauseGraceBanner(BuildContext context) {
    final suspended = widget.controller.isAutoSuspendedByPauseTimeout;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final foreground = dark ? const Color(0xFFFFD28A) : const Color(0xFF754909);
    final background = dark ? const Color(0xFF3B2B15) : const Color(0xFFFFF2DB);
    return DecoratedBox(
      key: Key(
        suspended ? 'player-focus-auto-suspended' : 'player-focus-pause-grace',
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(
              suspended ? Icons.pause_circle_outline : Icons.coffee_outlined,
              color: foreground,
              size: 19,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                suspended
                    ? '已自动挂起 · 播放视频后恢复'
                    : '思考缓冲中 · 剩余 ${_formatCountdown(widget.controller.pauseGraceRemaining)}',
                style: v7TabularFiguresStyle(
                  TextStyle(color: foreground, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 创建活动专注的倒计时、暂停继续、续时和结束控制区。
  Widget _buildActiveContent(FocusSession session) {
    final bool paused = session.status == FocusSessionStatus.paused;
    final bool free = session.mode == FocusSessionMode.free;
    final tokens = V7ThemeTokens.of(context);
    return Column(
      key: const Key('player-focus-active'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          session.goal,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        if (widget.controller.isInPauseGrace ||
            widget.controller.isAutoSuspendedByPauseTimeout)
          _buildPauseGraceBanner(context)
        else
          Text(
            paused
                ? '会话已暂停，请主动继续。'
                : switch (session.mode) {
                    FocusSessionMode.part => '按本 P 时长 · 播完目标分 P 后结算',
                    FocusSessionMode.pomodoro => '番茄倒计时',
                    FocusSessionMode.free => '自由正计时',
                    FocusSessionMode.legacy => '会话连续计时，换视频或换 P 无需重新开始。',
                  },
          ),
        const SizedBox(height: 12),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            _formatCountdown(
              free
                  ? widget.controller.elapsedDuration
                  : widget.controller.remainingDuration,
            ),
            key: const Key('player-focus-countdown'),
            textAlign: TextAlign.center,
            style: v7TabularFiguresStyle(
              TextStyle(
                fontSize: 38,
                fontWeight: FontWeight.w700,
                color: tokens.accentText,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (!free)
          LinearProgressIndicator(
            value: widget.controller.progress,
            color: tokens.accentFill,
            backgroundColor: tokens.surfaceSubtle,
            minHeight: 7,
            borderRadius: BorderRadius.circular(999),
          ),
        const SizedBox(height: 18),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            FilledButton.icon(
              key: Key(paused ? 'resume-player-focus' : 'pause-player-focus'),
              // 暂停继续函数根据当前状态调用唯一合法的控制器操作。
              onPressed: () => unawaited(
                paused
                    ? widget.controller.resumeFocus()
                    : _pauseWithEncouragement(),
              ),
              icon: Icon(
                paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
              ),
              label: Text(paused ? '继续' : '暂停'),
            ),
            if (!free)
              OutlinedButton.icon(
                key: const Key('extend-player-focus'),
                // 续时函数在不超过三小时上限时增加五分钟。
                onPressed: () => unawaited(_extendFiveMinutes()),
                icon: const Icon(Icons.more_time_rounded),
                label: const Text('+5 分钟'),
              ),
            TextButton.icon(
              key: const Key('end-player-focus'),
              // 结束函数先显示确认弹窗，再归档实际专注时间。
              onPressed: () => unawaited(_confirmEndFocus()),
              icon: const Icon(Icons.stop_rounded),
              label: const Text('结束'),
            ),
          ],
        ),
      ],
    );
  }

  /// 创建标题和关闭入口，收起面板时保留正在运行的专注会话。
  Widget _buildHeader(BuildContext context) => Column(
    children: [
      Container(
        width: 36,
        height: 4,
        decoration: BoxDecoration(
          color: Theme.of(
            context,
          ).colorScheme.onSurfaceVariant.withValues(alpha: 0.3),
          borderRadius: BorderRadius.circular(999),
        ),
      ),
      const SizedBox(height: 16),
      Row(
        children: [
          const Expanded(
            child: Text(
              '专注',
              semanticsLabel: '播放器专注',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
            ),
          ),
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded),
            tooltip: '关闭',
          ),
        ],
      ),
    ],
  );

  /// 在控制器就绪且目标与时长有效时启用开始按钮。
  Widget _buildStartAction() => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: V7PrimaryButton(
      key: const Key('start-player-focus'),
      onPressed:
          widget.controller.isReady &&
              _goalController.text.trim().isNotEmpty &&
              _selectedDuration() != null
          ? () => unawaited(_startFocus())
          : null,
      child: const Text('开始专注'),
    ),
  );

  /// 保留常规高度下固定的标题和操作，在空间受限时让整个面板滚动。
  @override
  Widget build(BuildContext context) {
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + keyboardInset),
        child: ListenableBuilder(
          listenable: widget.controller,
          builder: (BuildContext context, Widget? child) {
            final FocusSession? active = widget.controller.activeSession;
            final header = _buildHeader(context);
            final startAction = active == null && !widget.controller.loadFailed
                ? _buildStartAction()
                : const SizedBox.shrink();
            return LayoutBuilder(
              builder: (context, constraints) {
                // Reserve height for the fixed controls and a usable scroll viewport.
                final scaledTitle = MediaQuery.textScalerOf(context).scale(22);
                final scrollAll =
                    keyboardInset > 0 ||
                    constraints.maxHeight < 160 + scaledTitle;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    scrollAll ? const SizedBox.shrink() : header,
                    Expanded(
                      child: SingleChildScrollView(
                        primary: false,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Preserve the form's position in the widget tree when the keyboard opens.
                            scrollAll ? header : const SizedBox.shrink(),
                            Text(
                              '${widget.videoTitle} · P${widget.partPageNumber} ${widget.partTitle}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const SizedBox(height: 18),
                            if (active == null)
                              _buildReadyContent()
                            else
                              _buildActiveContent(active),
                            if (scrollAll) startAction,
                          ],
                        ),
                      ),
                    ),
                    if (!scrollAll) startAction,
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }

  /// 释放目标输入控制器和文字监听。
  @override
  void dispose() {
    _goalController
      ..removeListener(_handleGoalChanged)
      ..dispose();
    super.dispose();
  }
}
