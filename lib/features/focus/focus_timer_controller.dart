import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../models/focus_session.dart';
import '../../models/focus_statistics.dart';
import '../../services/focus_session_service.dart';
import '../../services/focus_notification_service.dart';
import '../../services/focus_preferences_service.dart';

/// 定义可替换的当前时间读取函数，测试可以手动推进时间而无需真实等待。
typedef FocusClock = DateTime Function();

/// 描述一次专注开始时勿扰模式的检查结果，界面据此提示权限或启用状态。
enum FocusDoNotDisturbResult {
  disabled,
  enabled,
  manualWindowsRequired,
  permissionRequired,
  failed,
}

/// 管理全应用唯一的专注会话、最近观看书签、打断记录和本机持久化。
class FocusTimerController extends ChangeNotifier with WidgetsBindingObserver {
  /// 创建计时控制器；界面每秒刷新，会话时间独立于视频播放状态累计。
  FocusTimerController({
    FocusSessionService? service,
    FocusClock? clock,
    Duration tickInterval = const Duration(seconds: 1),
    FocusNotificationService? notificationService,
    FocusPreferencesService? focusPreferencesService,
  }) : _service = service ?? FocusSessionService(),
       _notificationService =
           notificationService ?? const FocusNotificationService(),
       _focusPreferencesService =
           focusPreferencesService ?? FocusPreferencesService(),
       _clock = clock ?? DateTime.now,
       _tickInterval = tickInterval;

  static const int maximumGoalCharacters = 60;
  static const Duration minimumDuration = Duration(minutes: 1);
  static const Duration maximumDuration = Duration(hours: 3);

  final FocusSessionService _service;
  final FocusNotificationService _notificationService;
  final FocusPreferencesService _focusPreferencesService;
  final FocusClock _clock;
  final Duration _tickInterval;
  FocusSession? _activeSession;
  FocusSession? _lastFinishedSession;
  List<FocusSession> _history = const <FocusSession>[];
  Timer? _ticker;
  Future<void>? _initialization;
  bool _ready = false;
  bool _loadFailed = false;
  bool _disposed = false;
  bool _observingLifecycle = false;
  bool _backgroundInterruptionRecorded = false;
  int _doNotDisturbSyncGeneration = 0;
  bool? _desiredDoNotDisturbState;
  bool? _appliedDoNotDisturbState;
  Future<void>? _doNotDisturbDrain;
  DateTime? _lastCheckpointAt;

  /// 表示本机状态是否已经读取完成。
  bool get isReady => _ready;

  /// 上次读取失败时，保留磁盘记录，并允许用户重试。
  bool get loadFailed => _loadFailed;

  /// 返回当前仍可继续、关联或终止的专注任务。
  FocusSession? get activeSession => _activeSession;

  /// 返回当前进程最近结束的记录，供全局完成弹窗和首页反馈使用。
  FocusSession? get lastFinishedSession => _lastFinishedSession;

  /// 返回不可修改的历史记录列表，最新记录排在最前。
  List<FocusSession> get history => List<FocusSession>.unmodifiable(_history);

  /// 判断当前是否存在活动专注任务。
  bool get hasActiveSession => _activeSession?.isActive == true;

  /// 使用当前绝对时间计算活动记录的剩余时长。
  Duration get remainingDuration =>
      _activeSession?.remainingAt(_clock()) ?? Duration.zero;

  /// 使用当前绝对时间计算活动记录已经真实专注的时长。
  Duration get elapsedDuration =>
      _activeSession?.elapsedAt(_clock()) ?? Duration.zero;

  /// 返回当前活动记录的完成比例，没有活动记录时为零。
  double get progress => _activeSession?.progressAt(_clock()) ?? 0;

  /// 表示当前计时正在使用视频暂停缓冲。
  bool get isInPauseGrace => _activeSession?.pauseGraceDeadlineAt != null;

  /// 返回缓冲剩余时长，截止前后都不会出现负值。
  Duration get pauseGraceRemaining {
    final deadline = _activeSession?.pauseGraceDeadlineAt;
    final remaining = deadline?.difference(_clock()) ?? Duration.zero;
    return remaining > Duration.zero ? remaining : Duration.zero;
  }

  /// 表示专注因缓冲超时挂起，可由绑定视频的播放恢复。
  bool get isAutoSuspendedByPauseTimeout =>
      _activeSession?.autoSuspendedByPauseTimeout == true;

  /// 读取本机专注状态并恢复计时；重复调用会复用同一个任务。
  Future<void> initialize() {
    if (_disposed || _ready) return _initialization ?? Future<void>.value();
    return _initialization ??= _loadInitialState().whenComplete(() {
      _initialization = null;
    });
  }

  /// 加载本机记录；进程中断后的活动会话安全暂停，等待用户主动继续。
  Future<void> _loadInitialState() async {
    if (!_observingLifecycle) {
      WidgetsBinding.instance.addObserver(this);
      _observingLifecycle = true;
    }
    final FocusStoredState storedState;
    try {
      storedState = await _service.loadState();
    } catch (_) {
      if (!_disposed) {
        _loadFailed = true;
        notifyListeners();
      }
      return;
    }
    if (_disposed) return;
    _loadFailed = false;
    _activeSession = storedState.activeSession?.asContinuousSession();
    _history = storedState.history;
    _ready = true;
    final FocusSession? active = _activeSession;
    if (active?.status == FocusSessionStatus.running) {
      final DateTime now = _clock();
      final FocusSession safelyPaused = active!.pauseAt(
        active.currentRunStartedAt ?? now,
        reason: FocusPauseReason.interruption,
      );
      _activeSession = safelyPaused.addInterruption(
        now,
        interruption: FocusInterruption(
          id: '${active.id}-${now.microsecondsSinceEpoch}',
          occurredAt: now,
          kind: FocusInterruptionKind.appBackground,
          reason: '专注被打断',
        ),
      );
      await _persist();
    }
    if (_disposed) return;
    _syncTicker();
    notifyListeners();
  }

  /// 创建新专注；固定目标和最近观看书签支持分别传入。
  Future<bool> startFocus({
    required String goal,
    required Duration duration,
    bool startImmediately = true,
    String? sourceBvid,
    String? sourceVideoTitle,
    int? sourcePartCid,
    int? sourcePartPageNumber,
    String? sourcePartTitle,
    String? sourceFramePath,
    Duration sourcePosition = Duration.zero,
    bool completeOnPartEnd = false,
    FocusSessionMode mode = FocusSessionMode.legacy,
    String? targetBvid,
    int? targetPartCid,
    int? pauseGraceMinutes,
  }) async {
    if (_disposed || !_ready || hasActiveSession) {
      return false;
    }
    final String normalizedGoal = _limitGoal(goal.trim());
    final validDuration = switch (mode) {
      FocusSessionMode.free => duration >= Duration.zero,
      FocusSessionMode.part => duration >= FocusSession.minimumPartDuration,
      _ => duration >= minimumDuration && duration <= maximumDuration,
    };
    if (normalizedGoal.isEmpty || !validDuration) {
      return false;
    }
    final normalizedTarget = targetBvid?.trim();
    final boundBvid = normalizedTarget?.isNotEmpty == true
        ? normalizedTarget
        : null;
    var graceMinutes =
        pauseGraceMinutes ?? FocusSession.defaultPauseGraceMinutes;
    if (pauseGraceMinutes == null &&
        (boundBvid != null || mode != FocusSessionMode.legacy)) {
      try {
        graceMinutes =
            (await _focusPreferencesService.load()).pauseGraceMinutes;
      } catch (_) {
        // 设置不可用时仍可用默认档位开始。
      }
      if (_disposed || hasActiveSession) return false;
    }
    final DateTime now = _clock();
    _activeSession = FocusSession.start(
      id: _newSessionId(now),
      goal: normalizedGoal,
      plannedDuration: duration,
      now: now,
      startImmediately: startImmediately,
      sourceBvid: sourceBvid,
      sourceVideoTitle: sourceVideoTitle,
      sourcePartCid: sourcePartCid,
      sourcePartPageNumber: sourcePartPageNumber,
      sourcePartTitle: sourcePartTitle,
      sourceFramePath: sourceFramePath,
      sourcePosition: sourcePosition,
      mode: mode,
      targetBvid: boundBvid,
      targetPartCid: targetPartCid,
      pauseGraceMinutes: graceMinutes,
    );
    _lastFinishedSession = null;
    _lastCheckpointAt = now;
    _syncTicker();
    notifyListeners();
    await _persist();
    return true;
  }

  /// 每次开始专注都检查本机开关；Windows 立即提示手动启动，Android 仅在真实计时时申请勿扰。
  Future<FocusDoNotDisturbResult> ensureDoNotDisturbForActiveFocus() async {
    final FocusSession? session = _activeSession;
    if (session == null) {
      return FocusDoNotDisturbResult.disabled;
    }
    try {
      final FocusPreferences preferences = await _focusPreferencesService
          .load();
      if (!preferences.enableDoNotDisturb) {
        return FocusDoNotDisturbResult.disabled;
      }
      if (!_notificationService.supportsDoNotDisturb) {
        return _notificationService.usesWindowsBackend
            ? FocusDoNotDisturbResult.manualWindowsRequired
            : FocusDoNotDisturbResult.failed;
      }
      if (session.status != FocusSessionStatus.running) {
        return FocusDoNotDisturbResult.disabled;
      }
      if (!await _notificationService.hasDoNotDisturbAccess()) {
        return FocusDoNotDisturbResult.permissionRequired;
      }
      final bool enabled = await _requestDoNotDisturbState(true);
      return enabled
          ? FocusDoNotDisturbResult.enabled
          : FocusDoNotDisturbResult.failed;
    } on Object {
      return FocusDoNotDisturbResult.failed;
    }
  }

  /// 打开 Android 勿扰模式特殊访问设置，供开始专注时的权限说明弹窗调用。
  Future<void> openDoNotDisturbSettings() {
    return _notificationService.openDoNotDisturbSettings();
  }

  /// 手动暂停专注并按默认原因记为一次打断；界面可使用 interruptFocus 提供详细原因。
  Future<void> pauseFocus() {
    return interruptFocus(
      kind: FocusInterruptionKind.manualPause,
      reason: '未填写原因',
    );
  }

  /// 记录一次用户或系统打断，任务保持活动状态且不会计入提前结束次数。
  Future<void> interruptFocus({
    required FocusInterruptionKind kind,
    required String reason,
    DateTime? reminderAt,
  }) async {
    final FocusSession? session = _activeSession;
    if (session == null || !session.isActive) {
      return;
    }
    final DateTime now = _clock();
    final String normalizedReason = reason.trim().isEmpty
        ? '未填写原因'
        : reason.trim();
    _activeSession = session.addInterruption(
      now,
      interruption: FocusInterruption(
        id: '${session.id}-${now.microsecondsSinceEpoch}',
        occurredAt: now,
        kind: kind,
        reason: normalizedReason,
        reminderAt: reminderAt,
      ),
    );
    _syncTicker();
    notifyListeners();
    await _persist();
  }

  /// 用户选择继续后恢复同一会话，不要求视频正在播放。
  Future<void> resumeFocus() async {
    final FocusSession? session = _activeSession;
    if (session == null || session.status != FocusSessionStatus.paused) {
      return;
    }
    _activeSession = session.resumeAt(_clock());
    _syncTicker();
    notifyListeners();
    await _persist();
    if (_activeSession?.status == FocusSessionStatus.running) {
      unawaited(_notificationService.cancelReminder(session.id));
    }
  }

  /// 播放状态只更新最近观看书签，不改变专注会话的计时或暂停状态。
  Future<void> updatePlaybackState({
    required String bvid,
    required int partCid,
    required bool isPlaying,
    String? videoTitle,
    int? partPageNumber,
    String? partTitle,
    Duration position = Duration.zero,
  }) async {
    final FocusSession? session = _activeSession;
    if (session == null ||
        videoTitle == null ||
        partPageNumber == null ||
        partTitle == null ||
        (session.sourceBvid == bvid && session.sourcePartCid == partCid)) {
      return;
    }
    await associateVideo(
      bvid: bvid,
      videoTitle: videoTitle,
      partCid: partCid,
      partPageNumber: partPageNumber,
      partTitle: partTitle,
      isPlaying: isPlaying,
      position: position,
    );
  }

  /// 接收通过播放器过滤的真实暂停或播放状态，仅作用于固定目标。
  Future<void> handleBoundVideoPlaybackChanged({
    required String bvid,
    required int? cid,
    required bool isPlaying,
    bool isSeekingOrBuffering = false,
  }) async {
    final session = _activeSession;
    if (session == null ||
        isSeekingOrBuffering ||
        session.targetBvid != bvid ||
        (session.targetPartCid != null && session.targetPartCid != cid)) {
      return;
    }
    final now = _clock();
    final deadline = session.pauseGraceDeadlineAt;
    if (deadline != null && _hasReachedPlan(session, now)) {
      final finishedAt = now.isAfter(deadline) ? deadline : now;
      await _completeNaturally(
        session.finishAt(finishedAt, finalStatus: FocusSessionStatus.completed),
      );
      return;
    }
    var next = session;
    if (deadline != null && !now.isBefore(deadline)) {
      next = session.suspendForPauseTimeout();
    }
    if (isPlaying) {
      if (next.autoSuspendedByPauseTimeout) {
        next = next.resumeAt(now);
      } else if (next.pauseGraceDeadlineAt != null) {
        next = next.clearPauseGraceAt(now);
      }
    } else if (next.status == FocusSessionStatus.running &&
        next.pauseGraceDeadlineAt == null) {
      next = next.beginPauseGraceAt(now);
    }
    if (!identical(next, session)) await _applyPlaybackTransition(next);
  }

  /// 保持已计时检查点同步，并将播放引起的状态切换持久化。
  Future<void> _applyPlaybackTransition(FocusSession next) async {
    _activeSession = next;
    _lastCheckpointAt = next.currentRunStartedAt;
    _syncTicker();
    notifyListeners();
    await _persist();
  }

  /// 兼容既有播放器入口；只有按本 P 模式的固定目标完播可以结算。
  Future<bool> completeForPlaybackPart({
    required String bvid,
    required int partCid,
  }) => handlePlaybackCompleted(bvid: bvid, partCid: partCid);

  /// 以实际投入时长归档匹配的目标分 P，重复完播边沿返回 false。
  Future<bool> handlePlaybackCompleted({
    required String bvid,
    required int partCid,
  }) async {
    final session = _activeSession;
    if (session == null ||
        session.mode != FocusSessionMode.part ||
        !session.completeOnPartEnd ||
        session.targetBvid != bvid ||
        session.targetPartCid != partCid) {
      return false;
    }
    await _completeNaturally(session.finishAtPartEnd(_clock()));
    return true;
  }

  /// 更新活动会话的最近观看书签，保持当前计时和暂停状态。
  Future<void> associateVideo({
    required String bvid,
    required String videoTitle,
    required int partCid,
    required int partPageNumber,
    required String partTitle,
    required bool isPlaying,
    String? framePath,
    Duration position = Duration.zero,
  }) async {
    final FocusSession? session = _activeSession;
    if (session == null || !session.isActive) {
      return;
    }
    _activeSession = session.associateVideo(
      now: _clock(),
      bvid: bvid,
      videoTitle: videoTitle,
      partCid: partCid,
      partPageNumber: partPageNumber,
      partTitle: partTitle,
      isPlaying: isPlaying,
      framePath: framePath,
      position: position,
    );
    _syncTicker();
    notifyListeners();
    await _persist();
    if (_activeSession?.status == FocusSessionStatus.running) {
      unawaited(_notificationService.cancelReminder(session.id));
    }
  }

  /// 更新活动任务 Pin 中的最后视频画面和播放位置。
  Future<void> updateLastSeen({
    required String? framePath,
    required Duration position,
  }) async {
    final FocusSession? session = _activeSession;
    if (session == null || !session.hasVideoAssociation) {
      return;
    }
    _activeSession = session.updateLastSeen(
      framePath: framePath,
      position: position,
    );
    notifyListeners();
    await _persist();
  }

  /// 更新刚结束记录的最后画面和时间点，确保完成记录仍能从真实进度继续播放。
  Future<void> updateFinishedLastSeen({
    required String sessionId,
    required String? framePath,
    required Duration position,
  }) async {
    final int index = _history.indexWhere(
      (FocusSession session) => session.id == sessionId,
    );
    if (index < 0) {
      return;
    }
    final FocusSession updated = _history[index].updateLastSeen(
      framePath: framePath,
      position: position,
    );
    if (identical(updated, _history[index])) {
      return;
    }
    final List<FocusSession> nextHistory = List<FocusSession>.of(_history);
    nextHistory[index] = updated;
    _history = List<FocusSession>.unmodifiable(nextHistory);
    if (_lastFinishedSession?.id == sessionId) {
      _lastFinishedSession = updated;
    }
    notifyListeners();
    await _persist();
  }

  /// 给当前活动专注增加时长；总计划超过三小时或没有活动记录时返回 false。
  Future<bool> extendFocus(Duration extension) async {
    final FocusSession? session = _activeSession;
    if (session == null ||
        !session.isActive ||
        session.mode == FocusSessionMode.free ||
        extension <= Duration.zero ||
        session.plannedDuration + extension > maximumDuration) {
      return false;
    }
    _activeSession = session.extendBy(extension);
    _syncTicker();
    notifyListeners();
    await _persist();
    return true;
  }

  /// 将刚完成的任务以实际已投入时长为起点续时。
  Future<bool> extendCompletedFocus(Duration extension) async {
    final FocusSession? finished = _lastFinishedSession;
    if (finished == null ||
        hasActiveSession ||
        finished.status != FocusSessionStatus.completed ||
        finished.mode == FocusSessionMode.free ||
        extension <= Duration.zero) {
      return false;
    }
    final previousDuration = finished.mode == FocusSessionMode.part
        ? finished.accumulatedFocusDuration
        : finished.plannedDuration;
    final nextDuration = previousDuration + extension;
    if (nextDuration > maximumDuration || nextDuration.inMilliseconds == 0) {
      return false;
    }
    _history = _history
        .where((FocusSession item) => item.id != finished.id)
        .toList(growable: false);
    _activeSession = finished.reopenAt(_clock(), extension);
    _lastFinishedSession = null;
    _syncTicker();
    notifyListeners();
    await _persist();
    return true;
  }

  /// 主动终止当前任务并保存终止原因；只有此操作计入提前结束次数。
  Future<void> endFocusEarly({String? reason}) async {
    final FocusSession? session = _activeSession;
    if (session == null || !session.isActive) {
      return;
    }
    _finalizeSession(
      session.finishAt(
        _clock(),
        finalStatus: FocusSessionStatus.endedEarly,
        terminationReason: reason ?? '未填写原因',
      ),
    );
    await _persist();
    unawaited(_notificationService.cancelReminder(session.id));
  }

  /// 清除首页最近完成提示，不删除历史记录。
  void dismissLastFinishedSession() {
    if (_lastFinishedSession == null) {
      return;
    }
    _lastFinishedSession = null;
    notifyListeners();
  }

  /// 删除指定编号的单条历史记录，不影响活动任务。
  Future<void> deleteHistoryEntry(String id) async {
    final List<FocusSession> nextHistory = _history
        .where((FocusSession session) => session.id != id)
        .toList(growable: false);
    if (nextHistory.length == _history.length) {
      return;
    }
    _history = nextHistory;
    if (_lastFinishedSession?.id == id) {
      _lastFinishedSession = null;
    }
    notifyListeners();
    await _persist();
    unawaited(_notificationService.cancelReminder(id));
  }

  /// 清空所有已结束历史记录，但保留当前活动任务。
  Future<void> clearHistory() async {
    if (_history.isEmpty && _lastFinishedSession == null) {
      return;
    }
    final List<String> removedIds = _history
        .map((FocusSession session) => session.id)
        .toList(growable: false);
    _history = const <FocusSession>[];
    _lastFinishedSession = null;
    notifyListeners();
    await _persist();
    for (final String id in removedIds) {
      unawaited(_notificationService.cancelReminder(id));
    }
  }

  /// 统计今天已经真实投入的专注时长，并包含当前活动任务。
  Duration todayFocusedDuration() {
    final DateTime now = _clock();
    final FocusStatisticsSnapshot snapshot = FocusStatisticsCalculator.build(
      history: _history,
      range: FocusStatisticsRange.sevenDays,
      now: now,
      activeSession: _activeSession,
    );
    return snapshot.dailyTrend.isEmpty
        ? Duration.zero
        : snapshot.dailyTrend.last.focusedDuration;
  }

  /// 统计今天按计划正常完成的专注次数。
  int todayCompletedCount() {
    final DateTime now = _clock();
    return _history
        .where(
          (FocusSession session) =>
              session.status == FocusSessionStatus.completed &&
              _isSameLocalDay(session.finishedAt, now),
        )
        .length;
  }

  /// 应用退到后台时记录一次意外打断，回前台后等待用户主动继续。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_ready) {
      return;
    }
    if (state == AppLifecycleState.resumed) {
      _backgroundInterruptionRecorded = false;
      _tick();
      return;
    }
    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden ||
            state == AppLifecycleState.detached) &&
        !_backgroundInterruptionRecorded &&
        _activeSession?.status == FocusSessionStatus.running) {
      _backgroundInterruptionRecorded = true;
      unawaited(
        interruptFocus(
          kind: FocusInterruptionKind.appBackground,
          reason: '专注被打断',
        ),
      );
      return;
    }
    if (state == AppLifecycleState.inactive) {
      unawaited(_persist());
    }
  }

  /// 每次刷新都从绝对时间重新计算；到时后只触发一次完成归档。
  void _tick() {
    final FocusSession? session = _activeSession;
    if (session == null || session.status != FocusSessionStatus.running) {
      _syncTicker();
      return;
    }
    final DateTime now = _clock();
    final deadline = session.pauseGraceDeadlineAt;
    if (_hasReachedPlan(session, now)) {
      final finishedAt = deadline != null && now.isAfter(deadline)
          ? deadline
          : now;
      unawaited(
        _completeNaturally(
          session.finishAt(
            finishedAt,
            finalStatus: FocusSessionStatus.completed,
          ),
        ),
      );
      return;
    }
    if (deadline != null && !now.isBefore(deadline)) {
      unawaited(_applyPlaybackTransition(session.suspendForPauseTimeout()));
      return;
    }
    if (_lastCheckpointAt == null ||
        now.difference(_lastCheckpointAt!) >= const Duration(seconds: 15)) {
      _activeSession = session.checkpointAt(now);
      _lastCheckpointAt = now;
      unawaited(_persist());
    }
    notifyListeners();
  }

  /// 判断有计划的会话是否已经用完计时时长。
  bool _hasReachedPlan(FocusSession session, DateTime now) =>
      session.mode != FocusSessionMode.free &&
      session.remainingAt(now) <= Duration.zero;

  /// 同步移除活动会话并归档，再落盘和发送通知，防止相邻事件重复结算。
  Future<void> _completeNaturally(FocusSession session) async {
    _finalizeSession(session);
    await _persist();
    unawaited(_notificationService.cancelReminder(session.id));
    unawaited(
      _notificationService.showFocusCompleted(
        sessionId: session.id,
        goal: session.goal,
        focusedMinutes: session.accumulatedFocusDuration.inMinutes,
      ),
    );
  }

  /// 统一把结束记录放入历史首位、停止计时器并通知所有页面刷新。
  void _finalizeSession(FocusSession finishedSession) {
    _activeSession = null;
    _lastFinishedSession = finishedSession;
    _history = <FocusSession>[
      finishedSession,
      ..._history.where((FocusSession item) => item.id != finishedSession.id),
    ].take(FocusSessionService.maximumHistoryEntries).toList(growable: false);
    _syncTicker();
    notifyListeners();
  }

  /// 只在任务真实运行时保留一个周期刷新器。
  void _syncTicker() {
    final bool shouldRun =
        _ready && _activeSession?.status == FocusSessionStatus.running;
    if (!shouldRun) {
      _ticker?.cancel();
      _ticker = null;
      unawaited(_syncDoNotDisturbForCurrentState());
      return;
    }
    _ticker ??= Timer.periodic(_tickInterval, (_) => _tick());
    unawaited(_syncDoNotDisturbForCurrentState());
  }

  /// 根据最新专注状态异步进入或恢复勿扰模式，并用代次号忽略过期权限检查结果。
  Future<void> _syncDoNotDisturbForCurrentState() async {
    if (!_ready || !_notificationService.supportsDoNotDisturb) {
      return;
    }
    final int generation = ++_doNotDisturbSyncGeneration;
    final bool running = _activeSession?.status == FocusSessionStatus.running;
    if (!running) {
      await _requestDoNotDisturbState(false);
      return;
    }
    try {
      final FocusPreferences preferences = await _focusPreferencesService
          .load();
      if (generation != _doNotDisturbSyncGeneration) {
        return;
      }
      if (!preferences.enableDoNotDisturb) {
        await _requestDoNotDisturbState(false);
        return;
      }
      final bool permitted = await _notificationService.hasDoNotDisturbAccess();
      if (generation != _doNotDisturbSyncGeneration || !permitted) {
        return;
      }
      await _requestDoNotDisturbState(true);
    } on Object {
      // 本机设置或系统权限暂时不可用时不影响专注计时本身。
    }
  }

  /// 合并连续的勿扰请求并按顺序执行；播放器会过滤快进抖动，真实暂停仍会关闭勿扰。
  Future<bool> _requestDoNotDisturbState(bool enabled) async {
    _desiredDoNotDisturbState = enabled;
    if (_appliedDoNotDisturbState == enabled && _doNotDisturbDrain == null) {
      return true;
    }
    final Future<void> drain = _doNotDisturbDrain ??=
        _drainDoNotDisturbRequests();
    await drain;
    return _appliedDoNotDisturbState == enabled;
  }

  /// 串行执行最新勿扰目标；处理中目标改变时会完成旧请求后立即应用最终状态，避免异步先后颠倒。
  Future<void> _drainDoNotDisturbRequests() async {
    try {
      while (_desiredDoNotDisturbState != null &&
          _desiredDoNotDisturbState != _appliedDoNotDisturbState) {
        final bool target = _desiredDoNotDisturbState!;
        final bool applied = await _notificationService.setFocusDoNotDisturb(
          target,
        );
        if (!applied) {
          _desiredDoNotDisturbState = _appliedDoNotDisturbState;
          return;
        }
        _appliedDoNotDisturbState = target;
      }
    } finally {
      _doNotDisturbDrain = null;
      if (_desiredDoNotDisturbState != _appliedDoNotDisturbState) {
        unawaited(_requestDoNotDisturbState(_desiredDoNotDisturbState!));
      }
    }
  }

  /// 把当前活动任务和历史列表保存到设备。
  Future<void> _persist() async {
    if (!_ready) return;
    await _service.saveState(activeSession: _activeSession, history: _history);
  }

  /// 截取目标的前 60 个 Unicode 码点，避免切断代理对。
  String _limitGoal(String goal) {
    return String.fromCharCodes(goal.runes.take(maximumGoalCharacters));
  }

  String _newSessionId(DateTime now) {
    final used = _history.map((session) => session.id).toSet();
    var id = '${now.microsecondsSinceEpoch}';
    while (used.contains(id)) {
      id = '${id}_';
    }
    return id;
  }

  /// 判断可空时间是否与参照时间处于同一个本地自然日。
  bool _isSameLocalDay(DateTime? value, DateTime reference) {
    if (value == null) {
      return false;
    }
    final DateTime localValue = value.toLocal();
    final DateTime localReference = reference.toLocal();
    return localValue.year == localReference.year &&
        localValue.month == localReference.month &&
        localValue.day == localReference.day;
  }

  /// 取消计时器和生命周期监听，应用销毁后不再触发刷新。
  @override
  void dispose() {
    _disposed = true;
    _ticker?.cancel();
    if (_observingLifecycle) {
      WidgetsBinding.instance.removeObserver(this);
      _observingLifecycle = false;
    }
    unawaited(_requestDoNotDisturbState(false));
    super.dispose();
  }
}
