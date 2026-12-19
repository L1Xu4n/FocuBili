import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/focus_design.dart';
import '../common/workspace_layout_controller.dart';

/// 桌面界面尺寸设置：右栏宽度、清单封面、条目间距与「继续学习」封面。
///
/// 这些数值只影响观感，所以做成滑杆即时预览：用户不用来回退出设置页
/// 就能判断某个宽度在自己屏幕上是不是合适。
class DesktopLayoutPage extends StatefulWidget {
  /// 创建界面尺寸设置页。
  const DesktopLayoutPage({super.key});

  @override
  State<DesktopLayoutPage> createState() => _DesktopLayoutPageState();
}

class _DesktopLayoutPageState extends State<DesktopLayoutPage> {
  WorkspaceLayoutController? _controller;
  bool _ownsController = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) {
      return;
    }
    _controller = WorkspaceLayoutScope.maybeOf(context);
    _ownsController = _controller == null;
    _controller ??= WorkspaceLayoutController();
    unawaited(_controller!.initialize());
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller?.dispose();
    }
    super.dispose();
  }

  /// 应用一份新尺寸；写入失败时控制器已恢复旧值，这里只负责提示。
  Future<void> _save(WorkspaceLayoutPreferences next) async {
    final bool saved = await _controller!.update(next);
    if (!saved && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('界面尺寸保存失败，已恢复上次设置。')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final WorkspaceLayoutController controller = _controller!;
    final FocusPalette palette = FocusPalette.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('界面布局')),
      body: SafeArea(
        top: false,
        child: ListenableBuilder(
          listenable: controller,
          builder: (BuildContext context, Widget? _) {
            final WorkspaceLayoutPreferences value = controller.preferences;
            return ListView(
              padding: const EdgeInsets.fromLTRB(
                FocusSpace.page,
                FocusSpace.lg,
                FocusSpace.page,
                FocusSpace.section,
              ),
              children: <Widget>[
                Text(
                  '这些尺寸只影响首页与学习清单的排版，不改变视频清晰度和播放行为。',
                  style: FocusText.caption.copyWith(color: palette.ink3),
                ),
                const SizedBox(height: FocusSpace.xl),
                _LayoutSlider(
                  sliderKey: const Key('layout-rail-width-slider'),
                  icon: Icons.view_sidebar_outlined,
                  title: '右栏宽度',
                  description: '学习清单固定栏的宽度；窗口不够宽时会自动收起右栏。',
                  value: value.railWidth,
                  min: WorkspaceLayoutPreferences.minRailWidth,
                  max: WorkspaceLayoutPreferences.maxRailWidth,
                  divisions: 10,
                  formatter: (double v) => '${v.round()} px',
                  onChanged: controller.saving
                      ? null
                      : (double v) =>
                            unawaited(_save(value.copyWith(railWidth: v))),
                ),
                _LayoutSlider(
                  sliderKey: const Key('layout-rail-cover-slider'),
                  icon: Icons.image_outlined,
                  title: '清单封面大小',
                  description: '学习清单里每条视频的缩略图宽度，封面越大行高越高。',
                  value: value.railCoverWidth,
                  min: WorkspaceLayoutPreferences.minRailCoverWidth,
                  max: WorkspaceLayoutPreferences.maxRailCoverWidth,
                  divisions: 12,
                  formatter: (double v) => '${v.round()} px',
                  onChanged: controller.saving
                      ? null
                      : (double v) =>
                            unawaited(_save(value.copyWith(railCoverWidth: v))),
                ),
                _LayoutSlider(
                  sliderKey: const Key('layout-rail-gap-slider'),
                  icon: Icons.format_line_spacing_rounded,
                  title: '清单条目间距',
                  description: '条目之间的留白；想一屏看更多就调小，想更松弛就调大。',
                  value: value.railRowGap,
                  min: WorkspaceLayoutPreferences.minRailRowGap,
                  max: WorkspaceLayoutPreferences.maxRailRowGap,
                  divisions: 7,
                  formatter: (double v) => '${v.round()} px',
                  onChanged: controller.saving
                      ? null
                      : (double v) =>
                            unawaited(_save(value.copyWith(railRowGap: v))),
                ),
                _LayoutSlider(
                  sliderKey: const Key('layout-continue-cover-slider'),
                  icon: Icons.play_circle_outline_rounded,
                  title: '继续学习封面',
                  description: '首页「继续学习」卡片左侧封面的宽度。',
                  value: value.continueCoverWidth,
                  min: WorkspaceLayoutPreferences.minContinueCoverWidth,
                  max: WorkspaceLayoutPreferences.maxContinueCoverWidth,
                  divisions: 16,
                  formatter: (double v) => '${v.round()} px',
                  onChanged: controller.saving
                      ? null
                      : (double v) => unawaited(
                          _save(value.copyWith(continueCoverWidth: v)),
                        ),
                ),
                const SizedBox(height: FocusSpace.md),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    key: const Key('layout-reset-button'),
                    onPressed: controller.saving
                        ? null
                        : () => unawaited(controller.reset()),
                    icon: const Icon(Icons.restart_alt_rounded, size: 18),
                    label: const Text('恢复默认尺寸'),
                  ),
                ),
                const SizedBox(height: FocusSpace.section),
                _LayoutPreview(value: value),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 一条带说明的尺寸滑杆。
class _LayoutSlider extends StatelessWidget {
  const _LayoutSlider({
    required this.sliderKey,
    required this.icon,
    required this.title,
    required this.description,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.formatter,
    required this.onChanged,
  });

  final Key sliderKey;
  final IconData icon;
  final String title;
  final String description;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final String Function(double value) formatter;
  final ValueChanged<double>? onChanged;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: FocusSpace.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(icon, size: 18, color: palette.ink2),
              const SizedBox(width: FocusSpace.sm),
              Expanded(
                child: Text(
                  title,
                  style: FocusText.cardTitle.copyWith(color: palette.ink1),
                ),
              ),
              Text(
                formatter(value),
                style: FocusText.meta.copyWith(
                  color: palette.accent,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            description,
            style: FocusText.meta.copyWith(color: palette.ink3),
          ),
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            ),
            child: Slider(
              key: sliderKey,
              min: min,
              max: max,
              divisions: divisions,
              value: value.clamp(min, max),
              label: formatter(value),
              semanticFormatterCallback: formatter,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }
}

/// 右栏预览：按当前数值画两条清单行，直观看到封面与间距的变化。
class _LayoutPreview extends StatelessWidget {
  const _LayoutPreview({required this.value});

  final WorkspaceLayoutPreferences value;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    final double coverHeight = value.railCoverWidth * 9 / 16;
    return Container(
      padding: const EdgeInsets.all(FocusSpace.md),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: FocusRadius.allLg,
        border: Border.all(color: palette.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '清单预览 · ${value.railWidth.round()} px 宽',
            style: FocusText.meta.copyWith(color: palette.ink3),
          ),
          const SizedBox(height: FocusSpace.sm),
          for (int index = 0; index < 2; index++) ...<Widget>[
            Padding(
              padding: EdgeInsets.only(bottom: value.railRowGap),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: value.railCoverWidth,
                    height: coverHeight,
                    decoration: BoxDecoration(
                      color: palette.surface3,
                      borderRadius: BorderRadius.circular(FocusRadius.sm),
                    ),
                  ),
                  const SizedBox(width: FocusSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Container(
                          height: 10,
                          width: double.infinity,
                          decoration: BoxDecoration(
                            color: palette.surface3,
                            borderRadius: FocusRadius.allSm,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Container(
                          height: 10,
                          width: value.railWidth * 0.45,
                          decoration: BoxDecoration(
                            color: palette.surface3,
                            borderRadius: FocusRadius.allSm,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
