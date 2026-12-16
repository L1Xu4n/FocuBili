import 'package:flutter/material.dart';

import '../../core/theme/v7_palette.dart';
import '../../core/widgets/v7_surface.dart';
import '../../models/focus_session.dart';
import 'custom_focus_duration_dialog.dart';

/// 提供播放器、首页和学习入口共用的三模式选择器，选择由调用方持有。
class FocusModePicker extends StatelessWidget {
  /// 创建选择器；无可用分 P 时传 null，未绑定视频时可隐藏缓冲说明。
  const FocusModePicker({
    super.key,
    required this.mode,
    required this.onModeChanged,
    required this.pomodoroMinutes,
    required this.onPomodoroMinutesChanged,
    this.partRemainingDuration,
    this.pauseGraceMinutes = FocusSession.defaultPauseGraceMinutes,
    this.showPauseGrace = true,
    this.keyPrefix = 'focus-mode',
  });

  final FocusSessionMode mode;
  final ValueChanged<FocusSessionMode> onModeChanged;
  final int pomodoroMinutes;
  final ValueChanged<int> onPomodoroMinutesChanged;
  final Duration? partRemainingDuration;
  final int pauseGraceMinutes;
  final bool showPauseGrace;
  final String keyPrefix;

  static const _presets = [25, 45, 60];

  /// 将所选模式转换成传给计时控制器的时长；不可用的按 P 模式返回 null。
  static Duration? plannedDurationFor({
    required FocusSessionMode mode,
    required int pomodoroMinutes,
    Duration? partRemainingDuration,
  }) => switch (mode) {
    FocusSessionMode.part =>
      partRemainingDuration != null &&
              partRemainingDuration >= FocusSession.minimumPartDuration
          ? partRemainingDuration
          : null,
    FocusSessionMode.free => Duration.zero,
    FocusSessionMode.pomodoro ||
    FocusSessionMode.legacy => Duration(minutes: pomodoroMinutes),
  };

  /// 选中番茄模式并把新的分钟数交还给调用方。
  void _selectPomodoro(int minutes) {
    onModeChanged(FocusSessionMode.pomodoro);
    onPomodoroMinutesChanged(minutes);
  }

  /// 使用现有时长输入弹窗，确认后才改变选择。
  Future<void> _selectCustomDuration(BuildContext context) async {
    final minutes = await showCustomFocusDurationDialog(
      context,
      initialMinutes: pomodoroMinutes,
    );
    if (context.mounted && minutes != null) _selectPomodoro(minutes);
  }

  /// 构建带可聚焦选择区的陶瓷模式卡，独立托管卡内的预设按钮。
  Widget _modeCard(
    BuildContext context, {
    required FocusSessionMode option,
    required IconData icon,
    required String title,
    String? detail,
    String? badge,
    bool enabled = true,
    Widget? options,
  }) {
    final tokens = V7ThemeTokens.of(context);
    final selected = mode == option;
    final foreground = selected ? tokens.accentText : tokens.text;
    final borderRadius = BorderRadius.circular(14);
    return V7CeramicCard(
      key: Key('focus-mode-card-${option.name}'),
      radius: 14,
      highlight: false,
      child: Ink(
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          color: selected ? tokens.accentSoft : null,
          border: Border.all(
            color: selected ? tokens.accent : tokens.border,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              selected: selected,
              button: true,
              enabled: enabled,
              child: InkWell(
                key: option == FocusSessionMode.part
                    ? Key('$keyPrefix-current-part')
                    : null,
                borderRadius: borderRadius,
                onTap: enabled ? () => onModeChanged(option) : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        icon,
                        size: 19,
                        color: enabled ? foreground : tokens.textMuted,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 6,
                              children: [
                                Text(
                                  title,
                                  style: TextStyle(
                                    color: foreground,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (badge != null)
                                  DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: tokens.accentSoft,
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 1,
                                      ),
                                      child: Text(
                                        badge,
                                        style: TextStyle(
                                          color: tokens.accentText,
                                          fontSize: 11,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            if (detail != null)
                              Text(
                                detail,
                                style: v7TabularFiguresStyle(
                                  TextStyle(
                                    color: tokens.textSecondary,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (selected) ...[
                        const SizedBox(width: 8),
                        Icon(
                          Icons.check_circle_rounded,
                          size: 18,
                          color: foreground,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            ?options,
          ],
        ),
      ),
    );
  }

  /// 布置三个模式、番茄预设和当前设置的暂停缓冲说明。
  @override
  Widget build(BuildContext context) {
    final tokens = V7ThemeTokens.of(context);
    final partDuration = plannedDurationFor(
      mode: FocusSessionMode.part,
      pomodoroMinutes: pomodoroMinutes,
      partRemainingDuration: partRemainingDuration,
    );
    final partMinutes = ((partDuration?.inMilliseconds ?? 0) / 60000).ceil();
    final pomodoro = mode == FocusSessionMode.pomodoro;
    final custom = !_presets.contains(pomodoroMinutes);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        _modeCard(
          context,
          option: FocusSessionMode.part,
          icon: Icons.play_circle_outline_rounded,
          title: '按本 P 时长',
          badge: partDuration == null ? null : '推荐',
          detail: partDuration == null
              ? '暂无可用分 P 余量'
              : '参考当前 P（$partMinutes 分钟）',
          enabled: partDuration != null,
        ),
        _modeCard(
          context,
          option: FocusSessionMode.pomodoro,
          icon: Icons.timer_outlined,
          title: '番茄倒计时',
          options: Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 4),
            child: Wrap(
              spacing: 6,
              children: [
                for (final minutes in _presets)
                  V7PillChip(
                    key: Key('$keyPrefix-$minutes'),
                    label: '$minutes 分钟',
                    compact: true,
                    selected: pomodoro && pomodoroMinutes == minutes,
                    onTap: () => _selectPomodoro(minutes),
                  ),
                V7PillChip(
                  key: Key('$keyPrefix-custom'),
                  label: custom ? '$pomodoroMinutes 分钟' : '自定义',
                  compact: true,
                  selected: pomodoro && custom,
                  onTap: () => _selectCustomDuration(context),
                ),
              ],
            ),
          ),
        ),
        _modeCard(
          context,
          option: FocusSessionMode.free,
          icon: Icons.timelapse_rounded,
          title: '自由正计时',
          detail: '00:00 →',
        ),
        if (showPauseGrace)
          DecoratedBox(
            decoration: BoxDecoration(
              color: tokens.surfaceSubtle,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Icon(
                    Icons.coffee_outlined,
                    size: 16,
                    color: tokens.textSecondary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '暂停视频保留 $pauseGraceMinutes 分钟思考缓冲',
                      style: TextStyle(
                        color: tokens.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
