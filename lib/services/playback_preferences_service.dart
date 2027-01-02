import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../features/player/player_page_theme.dart';
import '../models/playback_preferences.dart';

/// 在设备本地读取和保存播放器个性化配置，不会上传任何用户偏好。
class PlaybackPreferencesService {
  /// 创建播放器配置服务；默认通过 SharedPreferences 保存开关。
  const PlaybackPreferencesService();

  /// 播放页外观三态（跟随主界面 / 浅色 / 深色）持久化 key。
  static const String playerThemeModeKey =
      'playback_preferences.player_theme_mode';

  /// 读取播放页外观模式；没有存过时默认深色（对齐官方播放页）。
  Future<PlayerThemeMode> loadPlayerThemeMode() async {
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final String? raw = preferences.getString(playerThemeModeKey);
    if (raw != null) {
      for (final PlayerThemeMode mode in PlayerThemeMode.values) {
        if (mode.name == raw) return mode;
      }
    }
    return PlayerThemeMode.dark;
  }

  /// 保存播放页外观模式。
  Future<void> savePlayerThemeMode(PlayerThemeMode mode) async {
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    final bool ok = await preferences.setString(playerThemeModeKey, mode.name);
    if (!ok) {
      throw StateError('播放页外观保存失败');
    }
  }

  static const linePreferenceKey = 'playback_preferences.line_preference';
  static const modeKey = 'playback_preferences.mode';
  static const subtitlePositionKey = 'playback_preferences.subtitle_position';
  static const subtitleOpacityKey = 'playback_preferences.subtitle_opacity';
  static const autoEnableSubtitlesKey =
      'playback_preferences.auto_enable_subtitles';
  static const defaultAudioOnlyKey = 'playback_preferences.default_audio_only';
  static const subtitlePriorityKey = 'playback_preferences.subtitle_priority';
  static const appVolumeKey = 'playback_preferences.app_volume';
  static const preferNonPcdnKey = 'playback_preferences.prefer_non_pcdn';
  static const codecPreferenceKey = 'playback_preferences.codec_preference';
  static const wifiOnlyOfflineDownloadsKey =
      'playback_preferences.wifi_only_offline_downloads';

  /// 播放链只读取线路与编码字段；存储不可用时仍以默认策略播放，不受其他损坏偏好影响。
  Future<PlaybackPreferences> loadRoutePreferences() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      return PlaybackPreferences(
        linePreference: PlaybackLinePreference.fromName(
          preferences.get(linePreferenceKey),
        ),
        preferNonPcdn: preferences.get(preferNonPcdnKey) != false,
        codecPreference: PlaybackCodecPreference.fromName(
          preferences.get(codecPreferenceKey),
        ),
      );
    } catch (_) {
      return const PlaybackPreferences();
    }
  }

  static const String _doubleTapSeekKey =
      'playback_preferences.enable_double_tap_seek';
  static const _speedsKey = 'playback_preferences.speeds';
  static const longPressSpeedKey = 'playback_preferences.long_press_speed';
  static const steplessPlaybackSpeedKey =
      'playback_preferences.enable_stepless_playback_speed';
  static const _regionsKey = 'playback_preferences.double_tap_regions';
  static const _actionAnimationKey = 'playback_preferences.action_animation';
  static const _controlScaleKey = 'playback_preferences.control_scale';
  static const _noteMarkersKey = 'playback_preferences.show_note_time_markers';
  static const _subtitleFontSizeKey = 'playback_preferences.subtitle_font_size';
  static const _twoFingerTransformKey =
      'playback_preferences.two_finger_video_transform';
  static const _preferOfflineCacheKey =
      'playback_preferences.prefer_offline_cache';
  static const String _wifiDefaultQualityKey =
      'playback_preferences.wifi_default_quality';
  static const String _mobileDefaultQualityKey =
      'playback_preferences.mobile_default_quality';

  /// 读取播放器配置；首次安装或旧版本没有该字段时默认开启双击快进快退。
  Future<PlaybackPreferences> load() async {
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    return PlaybackPreferences(
      mode: PlaybackMode.fromName(preferences.get(modeKey)),
      subtitlePosition: _readUnitValue(preferences.get(subtitlePositionKey)),
      subtitleOpacity: PlaybackPreferences.normalizeSubtitleOpacity(
        switch (preferences.get(subtitleOpacityKey)) {
          final num value => value.toDouble(),
          _ => PlaybackPreferences.defaultSubtitleOpacity,
        },
      ),
      autoEnableSubtitles: preferences.get(autoEnableSubtitlesKey) == true,
      defaultAudioOnly: preferences.get(defaultAudioOnlyKey) == true,
      subtitlePriority: SubtitlePriority.fromName(
        preferences.get(subtitlePriorityKey),
      ),
      appVolume: _readUnitValue(preferences.get(appVolumeKey)),
      linePreference: PlaybackLinePreference.fromName(
        preferences.get(linePreferenceKey),
      ),
      preferNonPcdn: preferences.get(preferNonPcdnKey) != false,
      longPressPlaybackSpeed:
          PlaybackPreferences.normalizeLongPressPlaybackSpeed(
            switch (preferences.get(longPressSpeedKey)) {
              final num value => value.toDouble(),
              _ => PlaybackPreferences.defaultLongPressPlaybackSpeed,
            },
          ),
      enableSteplessPlaybackSpeed:
          preferences.get(steplessPlaybackSpeedKey) != false,
      playbackSpeeds: PlaybackPreferences.normalizeSpeeds(
        preferences
                .getStringList(_speedsKey)
                ?.map((value) => double.tryParse(value) ?? double.nan) ??
            PlaybackPreferences.defaultSpeeds,
      ),
      preferOfflineCache: preferences.getBool(_preferOfflineCacheKey) ?? false,
      codecPreference: PlaybackCodecPreference.fromName(
        preferences.get(codecPreferenceKey),
      ),
      wifiOnlyOfflineDownloads:
          preferences.get(wifiOnlyOfflineDownloadsKey) == true,
      enableDoubleTapSeek: preferences.getBool(_doubleTapSeekKey) ?? true,
      doubleTapRegions: _readDoubleTapRegions(
        preferences.getString(_regionsKey),
      ),
      showPlaybackActionAnimation:
          preferences.getBool(_actionAnimationKey) ?? true,
      controlScale: PlaybackPreferences.normalizeControlScale(
        switch (preferences.get(_controlScaleKey)) {
          final num value => value.toDouble(),
          _ => PlaybackPreferences.defaultControlScale,
        },
      ),
      showNoteTimeMarkers: preferences.getBool(_noteMarkersKey) ?? true,
      subtitleFontSize: PlaybackPreferences.normalizeSubtitleFontSize(
        switch (preferences.get(_subtitleFontSizeKey)) {
          final num value => value.toDouble(),
          _ => PlaybackPreferences.defaultSubtitleFontSize,
        },
      ),
      enableTwoFingerVideoTransform:
          preferences.getBool(_twoFingerTransformKey) ?? true,
      wifiDefaultQuality: PreferredPlaybackQuality.fromId(
        preferences.getInt(_wifiDefaultQualityKey),
      ),
      mobileDefaultQuality: PreferredPlaybackQuality.fromId(
        preferences.getInt(_mobileDefaultQualityKey),
      ),
    );
  }

  /// 保存线路策略或 PCDN 偏好；失败后重新读取磁盘，避免内存保留未保存值。
  /// 把持久化比例限制到 0–1，缺失和损坏值保持原有默认行为。
  double _readUnitValue(Object? value) =>
      value is num ? DoubleTapRegions.normalize(value.toDouble(), 0, 1, 1) : 1;

  /// 保存播放模式，拒绝写入失败，避免界面与下次打开的模式不一致。
  Future<void> saveMode(PlaybackMode mode) => _saveValue(modeKey, mode.name);

  /// 保存字幕在可见视频区域中的相对位置。
  Future<void> saveSubtitlePosition(double value) => _saveValue(
    subtitlePositionKey,
    PlaybackPreferences.normalizeSubtitlePosition(value),
  );

  Future<void> saveSubtitleOpacity(double value) => _saveValue(
    subtitleOpacityKey,
    PlaybackPreferences.normalizeSubtitleOpacity(value),
  );

  Future<void> saveAutoEnableSubtitles(bool enabled) =>
      _saveValue(autoEnableSubtitlesKey, enabled);

  /// 保存进入播放页时默认开启听视频的开关。
  Future<void> saveDefaultAudioOnly(bool enabled) =>
      _saveValue(defaultAudioOnlyKey, enabled);

  Future<void> saveSubtitlePriority(SubtitlePriority priority) =>
      _saveValue(subtitlePriorityKey, priority.name);

  static const _lastAudibleAppVolumeKey =
      'playback_preferences.last_audible_app_volume';

  /// Older installations can have a persisted mute but no known audible level.
  Future<double?> loadLastAudibleAppVolume() async {
    final preferences = await SharedPreferences.getInstance();
    final value = preferences.get(_lastAudibleAppVolumeKey);
    return value is num && value.isFinite && value > 0
        ? _readUnitValue(value)
        : null;
  }

  /// 保存应用音量；单独记住解除静音的音量，不改变系统音量。
  Future<void> saveAppVolume(double value, {double? lastAudibleVolume}) async {
    final volume = _readUnitValue(value);
    final audible = volume > 0 ? volume : lastAudibleVolume;
    if (audible != null && audible.isFinite && audible > 0) {
      await _saveValue(_lastAudibleAppVolumeKey, _readUnitValue(audible));
    }
    await _saveValue(appVolumeKey, volume);
  }

  /// 统一检查新偏好写入并在失败时恢复存储缓存。
  Future<void> _saveValue(String key, Object value) async {
    final preferences = await SharedPreferences.getInstance();
    try {
      final saved = switch (value) {
        final String text => await preferences.setString(key, text),
        final bool flag => await preferences.setBool(key, flag),
        final double number => await preferences.setDouble(key, number),
        _ => throw ArgumentError.value(value),
      };
      if (saved) return;
    } catch (_) {
      // 失败由下面统一报告。
    }
    await preferences.reload();
    throw StateError('播放偏好保存失败');
  }

  /// 保存线路策略或 PCDN 偏好；失败后重新读取磁盘，避免内存保留未保存值。
  Future<void> saveRoutePreference({
    PlaybackLinePreference? line,
    bool? preferNonPcdn,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    try {
      final saved = line != null
          ? await preferences.setString(linePreferenceKey, line.name)
          : preferNonPcdn != null &&
                await preferences.setBool(preferNonPcdnKey, preferNonPcdn);
      if (saved) return;
    } catch (_) {
      // 下面恢复存储缓存，并向界面报告保存失败。
    }
    try {
      await preferences.reload();
    } catch (_) {
      /* 保留原始失败原因。 */
    }
    throw StateError('播放线路设置保存失败');
  }

  /// 安全读取区域 JSON；旧版本和损坏配置均恢复默认范围。
  DoubleTapRegions _readDoubleTapRegions(String? value) {
    try {
      final decoded = value == null ? null : jsonDecode(value);
      if (decoded is Map<String, dynamic>) {
        return DoubleTapRegions.fromMap(decoded);
      }
    } catch (_) {
      // 无效配置不阻止进入播放器。
    }
    return const DoubleTapRegions();
  }

  /// 保存完整区域配置，并让编辑器在写入失败时继续保留草稿。
  Future<void> saveDoubleTapRegions(DoubleTapRegions regions) async {
    final preferences = await SharedPreferences.getInstance();
    if (!await preferences.setString(
      _regionsKey,
      jsonEncode(regions.copyWith().toMap()),
    )) {
      throw StateError('双击触发区域保存失败');
    }
  }

  /// 保存播放暂停动画开关；首次安装默认开启。
  Future<void> savePlaybackActionAnimation(bool enabled) async {
    final preferences = await SharedPreferences.getInstance();
    if (!await preferences.setBool(_actionAnimationKey, enabled)) {
      throw StateError('播放暂停动画设置保存失败');
    }
  }

  /// 保存播放栏比例；写入失败让预览窗口保留草稿供重试。
  Future<void> saveControlScale(double scale) async {
    final preferences = await SharedPreferences.getInstance();
    if (!await preferences.setDouble(
      _controlScaleKey,
      PlaybackPreferences.normalizeControlScale(scale),
    )) {
      throw StateError('播放栏大小保存失败');
    }
  }

  /// 保存字幕字号并检查写入结果，失败时由字幕设置恢复最近成功的字号。
  Future<void> saveSubtitleFontSize(double fontSize) => _saveValue(
    _subtitleFontSizeKey,
    PlaybackPreferences.normalizeSubtitleFontSize(fontSize),
  );

  /// 立即保存笔记标记开关；写入失败交给设置页恢复原值。
  Future<void> saveShowNoteTimeMarkers(bool enabled) async {
    final preferences = await SharedPreferences.getInstance();
    if (!await preferences.setBool(_noteMarkersKey, enabled)) {
      throw StateError('笔记时间标记设置保存失败');
    }
  }

  /// Saves the fullscreen two-finger switch and rejects unsuccessful disk writes.
  Future<void> saveTwoFingerVideoTransformEnabled(bool enabled) async {
    final preferences = await SharedPreferences.getInstance();
    if (!await preferences.setBool(_twoFingerTransformKey, enabled)) {
      throw StateError('Two-finger video transform preference was not saved');
    }
  }

  /// Saves sanitized speed choices while retaining 1x and checking disk failures.
  Future<void> savePlaybackSpeeds(List<double> speeds) async {
    final preferences = await SharedPreferences.getInstance();
    if (!await preferences.setStringList(
      _speedsKey,
      PlaybackPreferences.normalizeSpeeds(
        speeds,
      ).map((speed) => speed.toString()).toList(),
    )) {
      throw StateError('Playback speeds were not saved');
    }
  }

  Future<void> saveSteplessPlaybackSpeedEnabled(bool enabled) =>
      _saveValue(steplessPlaybackSpeedKey, enabled);

  /// 保存长按期间使用的临时倍速；普通播放倍速与松手恢复值保持独立。
  Future<void> saveLongPressPlaybackSpeed(double speed) async {
    final preferences = await SharedPreferences.getInstance();
    if (!await preferences.setDouble(
      longPressSpeedKey,
      PlaybackPreferences.normalizeLongPressPlaybackSpeed(speed),
    )) {
      await preferences.reload();
      throw StateError('长按倍速保存失败');
    }
  }

  /// Saves source priority and reports rejected disk writes to the settings page.
  Future<void> savePreferOfflineCache(bool enabled) async {
    final preferences = await SharedPreferences.getInstance();
    if (!await preferences.setBool(_preferOfflineCacheKey, enabled)) {
      await preferences.reload();
      throw StateError('Playback source preference was not saved');
    }
  }

  /// 保存视频编码偏好，写入失败时恢复磁盘快照并报错。
  Future<void> saveCodecPreference(PlaybackCodecPreference preference) =>
      _saveValue(codecPreferenceKey, preference.name);

  /// 保存“仅在未计量网络下载离线缓存”偏好，写入失败时恢复磁盘快照并报错。
  Future<void> saveWifiOnlyOfflineDownloads(bool enabled) =>
      _saveValue(wifiOnlyOfflineDownloadsKey, enabled);

  /// 保存双击手势开关，下一次进入播放器时继续沿用用户选择。
  Future<void> saveDoubleTapSeekEnabled(bool enabled) async {
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_doubleTapSeekKey, enabled);
  }

  /// 保存 Wi-Fi 或有线网络默认清晰度，下一次打开播放器时生效。
  Future<void> saveWifiDefaultQuality(PreferredPlaybackQuality quality) async {
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    await preferences.setInt(_wifiDefaultQualityKey, quality.id);
  }

  /// 保存移动网络默认清晰度，避免与 Wi-Fi 选择互相覆盖。
  Future<void> saveMobileDefaultQuality(
    PreferredPlaybackQuality quality,
  ) async {
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    await preferences.setInt(_mobileDefaultQualityKey, quality.id);
  }
}
