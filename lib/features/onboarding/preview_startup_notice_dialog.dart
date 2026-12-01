import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme/v7_palette.dart';
import '../../services/app_update_service.dart';

/// 预览版启动提示的固定强调文案，供弹窗展示与自动化测试共享。
const String previewStartupNoticeHeadline = '你正在使用Preview预览版！';

/// 预览版启动提示的固定正文说明。
const String previewStartupNoticeBody =
    '你正在使用Preview预览版！\n'
    '预览版仅供提前预览功能和反馈Bug，与正式版数据隔离，预览版不包含正式版本的一系列优化，不建议将预览版当作正式版长期使用';

/// 管理“当天不再显示”记录，仅存储在当前设备本地偏好中。
class PreviewStartupNoticePreferences {
  const PreviewStartupNoticePreferences();

  static const String dismissedDayKey = 'preview_notice.dismissed_day_key';
  static const String dismissedStableVersionKey =
      'preview_notice.dismissed_stable_version';

  /// 把本地日期格式化为稳定的 YYYY-MM-DD 键值。
  static String dayKeyFor(DateTime time) {
    final DateTime local = time.toLocal();
    final String month = local.month.toString().padLeft(2, '0');
    final String day = local.day.toString().padLeft(2, '0');
    return '${local.year}-$month-$day';
  }

  /// 判断今天是否应当显示预览版启动提示。
  ///
  /// 用户平时点“关闭”不会写入记录，下次启动仍会弹出；
  /// 点“当天不再显示”则当天不再弹出，但若检测到新的正式版发布，会再次提示。
  Future<bool> shouldShowToday({
    required DateTime now,
    String? availableStableVersion,
  }) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String today = dayKeyFor(now);
    final String? savedDay = prefs.getString(dismissedDayKey);
    if (savedDay != today) {
      return true;
    }
    final String normalizedStable = (availableStableVersion ?? '').trim();
    if (normalizedStable.isNotEmpty) {
      final String savedStable =
          (prefs.getString(dismissedStableVersionKey) ?? '').trim();
      if (savedStable != normalizedStable) {
        return true;
      }
    }
    return false;
  }

  /// 记录用户在今天选择不再显示当前预览版提示。
  Future<void> dismissForToday({
    required DateTime now,
    String? availableStableVersion,
  }) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(dismissedDayKey, dayKeyFor(now));
    await prefs.setString(
      dismissedStableVersionKey,
      (availableStableVersion ?? '').trim(),
    );
  }
}

/// 预览版启动弹窗操作结果。
enum PreviewStartupNoticeAction { close, dismissToday, openUpdateCheck }

/// 弹出 Preview 预览版启动提示；若后台检测到新正式版，弹窗内会实时展示正式版说明与跳转按钮。
Future<PreviewStartupNoticeAction> showPreviewStartupNoticeDialog(
  BuildContext context, {
  required AppUpdateController updateController,
  PreviewStartupNoticePreferences preferences =
      const PreviewStartupNoticePreferences(),
  DateTime Function()? clock,
}) async {
  final DateTime Function() readNow = clock ?? DateTime.now;
  final PreviewStartupNoticeAction action =
      await showDialog<PreviewStartupNoticeAction>(
        context: context,
        barrierDismissible: true,
        builder: (BuildContext dialogContext) => PreviewStartupNoticeDialog(
          updateController: updateController,
          onDismissToday: () async {
            await preferences.dismissForToday(
              now: readNow(),
              availableStableVersion: updateController.availableStableVersion,
            );
          },
        ),
      ) ??
      PreviewStartupNoticeAction.close;
  return action;
}

/// 预览版启动提示弹窗，响应式订阅更新控制器以便同步呈现“新的正式版”说明。
class PreviewStartupNoticeDialog extends StatelessWidget {
  const PreviewStartupNoticeDialog({
    super.key,
    required this.updateController,
    required this.onDismissToday,
  });

  final AppUpdateController updateController;
  final Future<void> Function() onDismissToday;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final V7ThemeTokens v7 = V7ThemeTokens.of(context);

    return AnimatedBuilder(
      animation: updateController,
      builder: (BuildContext context, Widget? _) {
        final String? stableVersion = updateController.availableStableVersion;
        final bool hasNewStable =
            stableVersion != null && stableVersion.isNotEmpty;

        return AlertDialog(
          key: const Key('preview-startup-notice-dialog'),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          icon: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: hasNewStable
                  ? scheme.primaryContainer
                  : scheme.tertiaryContainer,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(
              hasNewStable
                  ? Icons.new_releases_rounded
                  : Icons.science_outlined,
              color: hasNewStable
                  ? scheme.onPrimaryContainer
                  : scheme.onTertiaryContainer,
              size: 24,
            ),
          ),
          title: const Text(
            previewStartupNoticeHeadline,
            textAlign: TextAlign.center,
          ),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    previewStartupNoticeBody,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      height: 1.55,
                      color: v7.textSecondary,
                    ),
                  ),
                  if (hasNewStable) ...<Widget>[
                    const SizedBox(height: 14),
                    Container(
                      key: const Key('preview-startup-stable-banner'),
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: scheme.primary.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Icon(
                                Icons.verified_rounded,
                                size: 18,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '发现新的正式版 v$stableVersion',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: scheme.onSurface,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            '正式版 v$stableVersion 已发布，建议前往检查更新页面下载并切换。',
                            style: theme.textTheme.bodySmall?.copyWith(
                              height: 1.45,
                              color: v7.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actionsAlignment: MainAxisAlignment.end,
          actionsOverflowButtonSpacing: 8,
          actions: <Widget>[
            TextButton(
              key: const Key('preview-notice-dismiss-today'),
              onPressed: () async {
                await onDismissToday();
                if (context.mounted) {
                  Navigator.of(
                    context,
                  ).pop(PreviewStartupNoticeAction.dismissToday);
                }
              },
              child: const Text('当天不再显示'),
            ),
            TextButton(
              key: const Key('preview-notice-close'),
              onPressed: () =>
                  Navigator.of(context).pop(PreviewStartupNoticeAction.close),
              child: const Text('关闭'),
            ),
            if (hasNewStable)
              FilledButton.icon(
                key: const Key('preview-notice-open-updates'),
                onPressed: () => Navigator.of(
                  context,
                ).pop(PreviewStartupNoticeAction.openUpdateCheck),
                icon: const Icon(Icons.system_update_alt_rounded, size: 18),
                label: const Text('前往检查更新'),
              ),
          ],
        );
      },
    );
  }
}
