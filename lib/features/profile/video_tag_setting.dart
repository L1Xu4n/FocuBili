import 'package:flutter/material.dart';

import '../../core/theme/v7_palette.dart';
import '../../core/widgets/settings_icon_slot.dart';
import '../../core/widgets/v7_surface.dart';
import '../../services/video_tag_preferences.dart';

/// Loads and edits the saved visibility mode of player video tags.
class VideoTagSetting extends StatefulWidget {
  /// Creates the settings row with its existing search key.
  const VideoTagSetting({super.key});

  /// Owns loading and saving for the current row.
  @override
  State<VideoTagSetting> createState() => _VideoTagSettingState();
}

class _VideoTagSettingState extends State<VideoTagSetting> {
  VideoTagMode? mode;
  bool saving = false;

  /// Reads the current mode as soon as the settings row appears.
  @override
  void initState() {
    super.initState();
    _read();
  }

  /// Publishes the stored value only while the row is still mounted.
  Future<void> _read() async {
    final found = await VideoTagPreferences.load();
    if (mounted) setState(() => mode = found);
  }

  /// Opens the available modes and keeps the previous one if saving fails.
  Future<void> _choose() async {
    final value = await showModalBottomSheet<VideoTagMode>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: V7ThemeTokens.of(context).surface,
      builder: (context) => SafeArea(
        top: false,
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: V7SectionHeader(title: '视频标签'),
            ),
            for (final option in VideoTagMode.values)
              ListTile(
                key: Key('video-tag-choice-${option.name}'),
                onTap: () => Navigator.of(context).pop(option),
                selected: option == mode,
                leading: SettingsIconSlot(
                  icon: option == mode
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                ),
                title: Text(option.label),
              ),
          ],
        ),
      ),
    );
    if (!mounted || value == null || value == mode) return;
    setState(() => saving = true);
    final ok = await VideoTagPreferences.save(value);
    if (!mounted) return;
    setState(() {
      if (ok) mode = value;
      saving = false;
    });
    if (!ok) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('视频标签设置未保存，请重试。')));
    }
  }

  /// Preserves a native row and gives the current mode a tappable pill.
  @override
  Widget build(BuildContext context) => ListTile(
    leading: const SettingsIconSlot(icon: Icons.sell_outlined),
    title: const Text('视频标签'),
    subtitle: Align(
      alignment: AlignmentDirectional.centerStart,
      child: V7PillChip(
        label: mode?.label ?? '正在读取…',
        icon: Icons.expand_more_rounded,
        selected: mode != null,
        onTap: mode == null || saving ? null : _choose,
      ),
    ),
    onTap: mode == null || saving ? null : _choose,
  );
}
