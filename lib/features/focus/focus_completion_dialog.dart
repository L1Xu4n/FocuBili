import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/v7_palette.dart';
import '../../core/widgets/v7_surface.dart';
import '../../models/focus_session.dart';
import '../../services/focus_notification_service.dart';
import 'focus_share_preview.dart';
import 'focus_timer_controller.dart';

/// 区分结算后的完成、续时、五分钟休息与下一节操作。
enum FocusSettlementAction { finish, extend, rest, nextPart }

/// 把用户确认的操作和学习清单勾选意图交给根层处理。
class FocusSettlementResult {
  /// 创建结算结果，仅 extend 带续时时长。
  const FocusSettlementResult({
    required this.action,
    this.extendDuration,
    this.markLearningEntryCompleted = false,
  });

  final FocusSettlementAction action;
  final Duration? extendDuration;
  final bool markLearningEntryCompleted;
}

/// 显示手动确认的结算卡；关闭返回 null，分享预览不会提交结果。
Future<FocusSettlementResult?> showFocusSettlementDialog(
  BuildContext context,
  FocusSession session, {
  bool hasLearningEntry = false,
  String? linkedPartLabel,
  bool canOpenNextPart = false,
  bool? canExtend,
}) => _showSettlement(
  context,
  session,
  hasLearningEntry: hasLearningEntry,
  linkedPartLabel: linkedPartLabel,
  canOpenNextPart: canOpenNextPart,
  canExtend:
      canExtend ??
      (session.status == FocusSessionStatus.completed &&
          session.mode != FocusSessionMode.free &&
          (session.mode == FocusSessionMode.part
                      ? session.accumulatedFocusDuration
                      : session.plannedDuration) +
                  const Duration(minutes: 5) <=
              FocusTimerController.maximumDuration),
);

/// 显示专注完成庆祝弹窗，返回用户选择的续时时长或空值。
Future<Duration?> showFocusCompletionDialog(
  BuildContext context,
  FocusSession session,
) async {
  final result = await _showSettlement(context, session, legacy: true);
  return result?.extendDuration;
}

/// 两个入口共享同一张结算卡和全屏礼花层。
Future<FocusSettlementResult?> _showSettlement(
  BuildContext context,
  FocusSession session, {
  bool legacy = false,
  bool hasLearningEntry = false,
  String? linkedPartLabel,
  bool canOpenNextPart = false,
  bool canExtend = true,
}) {
  return showDialog<FocusSettlementResult>(
    context: context,
    barrierDismissible: false,
    useSafeArea: false,
    builder: (BuildContext dialogContext) => _FocusCompletionDialog(
      session: session,
      legacy: legacy,
      hasLearningEntry: hasLearningEntry,
      linkedPartLabel: linkedPartLabel,
      canOpenNextPart: canOpenNextPart,
      canExtend: canExtend,
    ),
  );
}

/// 展示完成目标、礼花小动画和继续五分钟操作。
class _FocusCompletionDialog extends StatefulWidget {
  /// 创建一次专注完成弹窗。
  const _FocusCompletionDialog({
    required this.session,
    required this.legacy,
    required this.hasLearningEntry,
    required this.linkedPartLabel,
    required this.canOpenNextPart,
    required this.canExtend,
  });

  final FocusSession session;
  final bool legacy;
  final bool hasLearningEntry;
  final String? linkedPartLabel;
  final bool canOpenNextPart;
  final bool canExtend;

  /// 创建驱动礼花动画的状态。
  @override
  State<_FocusCompletionDialog> createState() => _FocusCompletionDialogState();
}

/// 管理一次性全屏礼花动画，弹窗关闭时自动释放动画控制器。
class _FocusCompletionDialogState extends State<_FocusCompletionDialog>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late bool _markCompleted;

  /// 判断是否自然完成，以决定庆祝反馈和学习清单默认值。
  bool get _completed => widget.session.status == FocusSessionStatus.completed;

  /// 启动一整幕同时从顶部落下的礼花，并触发震动和用户提供的完成音效。
  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3000),
    );
    _markCompleted = widget.hasLearningEntry && _completed;
    if (_completed || widget.legacy) {
      _controller.forward();
      unawaited(HapticFeedback.mediumImpact());
      unawaited(const FocusNotificationService().playCelebrationSound());
    }
  }

  /// 续时会重新打开同一会话，学习清单勾选只随结束该会话的操作提交。
  void _submit(FocusSettlementAction action) {
    final extending = action == FocusSettlementAction.extend;
    Navigator.of(context).pop(
      FocusSettlementResult(
        action: action,
        extendDuration: extending ? const Duration(minutes: 5) : null,
        markLearningEntryCompleted: !extending && _markCompleted,
      ),
    );
  }

  /// 展示实际结算时长，短会话保留秒数。
  String _formatEffectiveDuration(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds.remainder(60);
    if (minutes == 0) return '$seconds 秒';
    return seconds == 0 ? '$minutes 分钟' : '$minutes 分 $seconds 秒';
  }

  /// 优先展示调用方验证过的分 P，只有书签匹配固定目标时才回退至书签标题。
  String? _linkedPartLabel() {
    final provided = widget.linkedPartLabel?.trim();
    if (provided != null && provided.isNotEmpty) return provided;
    final session = widget.session;
    if (session.targetBvid != null &&
        (session.targetBvid != session.sourceBvid ||
            (session.targetPartCid != null &&
                session.targetPartCid != session.sourcePartCid))) {
      return session.targetBvid;
    }
    final parts = [
      if (session.sourceVideoTitle?.trim().isNotEmpty == true)
        session.sourceVideoTitle!.trim()
      else if (session.hasBrowsableVideo)
        session.sourceBvid!,
      if (session.sourcePartPageNumber != null)
        'P${session.sourcePartPageNumber}',
      if (session.sourcePartTitle?.trim().isNotEmpty == true)
        session.sourcePartTitle!.trim(),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// 构建礼花、完成说明和续时按钮。
  @override
  Widget build(BuildContext context) {
    final tokens = V7ThemeTokens.of(context);
    final linkedPart = _linkedPartLabel();
    return Stack(
      children: <Widget>[
        if (_completed || widget.legacy)
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                key: const Key('focus-completion-confetti'),
                animation: _controller,
                // 礼花构建函数让整幕彩片同时从全屏顶部落到底部。
                builder: (BuildContext context, Widget? child) => CustomPaint(
                  painter: _ConfettiPainter(progress: _controller.value),
                ),
              ),
            ),
          ),
        Center(
          child: SafeArea(
            child: AlertDialog(
              backgroundColor: tokens.surface,
              surfaceTintColor: Colors.transparent,
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 16,
              ),
              constraints: const BoxConstraints(maxWidth: 460),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: BorderSide(color: tokens.border),
              ),
              scrollable: true,
              icon: Icon(
                Icons.check_circle_rounded,
                size: 34,
                color: tokens.accentText,
              ),
              title: Text(
                _completed || widget.legacy ? '专注已结束，做得好！' : '本次专注已结束',
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.legacy)
                    Text(
                      '你完成了“${widget.session.goal}”\n'
                      '本次专注 ${widget.session.plannedDuration.inMinutes} 分钟。',
                      textAlign: TextAlign.center,
                    )
                  else
                    Text(
                      widget.session.goal,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  if (linkedPart != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      linkedPart,
                      style: TextStyle(color: tokens.textSecondary),
                    ),
                  ],
                  const SizedBox(height: 12),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: tokens.surfaceSubtle,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '有效专注时长',
                            style: TextStyle(color: tokens.textSecondary),
                          ),
                          Text(
                            _formatEffectiveDuration(
                              widget.session.accumulatedFocusDuration,
                            ),
                            style: v7TabularFiguresStyle(
                              TextStyle(
                                color: tokens.accentText,
                                fontSize: 24,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (widget.hasLearningEntry) ...[
                    const SizedBox(height: 8),
                    CheckboxListTile(
                      key: const Key('settlement-mark-done-checkbox'),
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: const Text('在学习清单中将本节标为已完成'),
                      value: _markCompleted,
                      onChanged: (value) =>
                          setState(() => _markCompleted = value == true),
                    ),
                  ],
                ],
              ),
              actionsAlignment: MainAxisAlignment.center,
              actions: <Widget>[
                TextButton.icon(
                  key: const Key('share-completed-focus'),
                  // 分享函数保留完成弹窗，并在其上方打开本地生成的分享预览。
                  onPressed: () => unawaited(
                    showFocusSessionSharePreview(context, widget.session),
                  ),
                  icon: const Icon(Icons.ios_share_rounded),
                  label: Text(widget.legacy ? '分享' : '分享冻结卡片'),
                ),
                if (!widget.legacy)
                  TextButton.icon(
                    key: const Key('rest-after-focus'),
                    onPressed: () => _submit(FocusSettlementAction.rest),
                    icon: const Icon(Icons.coffee_outlined),
                    label: const Text('休息 5 分钟'),
                  ),
                if (widget.canExtend)
                  FilledButton.icon(
                    key: const Key('extend-completed-focus'),
                    onPressed: () => _submit(FocusSettlementAction.extend),
                    icon: const Icon(Icons.more_time_rounded),
                    label: const Text('再专注 5 分钟'),
                  ),
                TextButton(
                  key: const Key('finish-focus-celebration'),
                  // 完成函数关闭庆祝弹窗，记录继续保留在统计中。
                  onPressed: () => _submit(FocusSettlementAction.finish),
                  child: const Text('完成'),
                ),
                if (widget.canOpenNextPart)
                  V7PrimaryButton(
                    key: const Key('settlement-next-part'),
                    onPressed: () => _submit(FocusSettlementAction.nextPart),
                    child: const Text('下一 P'),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// 弹窗移除后停止并释放动画控制器。
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}

/// 使用 Canvas 绘制从屏幕顶部飘落的彩色礼花片。
class _ConfettiPainter extends CustomPainter {
  /// 创建指定动画进度的一帧礼花。
  const _ConfettiPainter({required this.progress});

  final double progress;

  static const List<Color> _colors = <Color>[
    Colors.redAccent,
    Colors.amber,
    Colors.lightBlueAccent,
    Colors.greenAccent,
    Colors.purpleAccent,
  ];

  /// 根据短延迟绘制 120 片全宽礼花，避免按批次循环形成分段下落。
  @override
  void paint(Canvas canvas, Size size) {
    const int particleCount = 120;
    for (int index = 0; index < particleCount; index += 1) {
      final double delay = (index % 5) * 0.025;
      final double phase = ((progress - delay) / (1 - delay)).clamp(0.0, 1.0);
      if (progress < delay || phase >= 1) {
        continue;
      }
      final double baseX = ((index * 47) % particleCount) / particleCount;
      final double sway = math.sin(phase * math.pi * 3 + index) * 18;
      final double x = baseX * size.width + sway;
      final double fallProgress = Curves.easeIn.transform(phase);
      final double y = -30 + fallProgress * (size.height + 70);
      final double width = 4 + (index % 3) * 2;
      final double height = 8 + (index % 4) * 2;
      final Paint paint = Paint()
        ..color = _colors[index % _colors.length].withValues(alpha: 0.9);
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(phase * math.pi * 5 + index * 0.4);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset.zero, width: width, height: height),
          const Radius.circular(2),
        ),
        paint,
      );
      canvas.restore();
    }
  }

  /// 动画进度变化时请求下一帧礼花。
  @override
  bool shouldRepaint(covariant _ConfettiPainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}
