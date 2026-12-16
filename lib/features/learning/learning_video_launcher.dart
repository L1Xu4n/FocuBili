import 'package:flutter/material.dart';

import '../../models/focus_session.dart';
import '../../models/learning_list_entry.dart';
import '../../models/playback_queue.dart';
import '../../models/video_preview.dart';
import '../../services/bilibili_service.dart';
import '../../services/learning_list_service.dart';
import '../../services/offline_video_service.dart';
import '../../services/playback_preferences_service.dart';
import '../focus/focus_timer_scope.dart';
import '../player/player_page.dart';
import 'learning_add_sheet.dart';
import 'learning_video_lookup.dart';

/// 统一从学习清单查询视频详情，并恢复任务保存的分P和播放时间点。
abstract final class LearningVideoLauncher {
  /// 打开指定分 P；需要专注时，在确认原分 P 可用后尝试启动绑定会话。
  static Future<bool> open(
    BuildContext context,
    LearningListEntry entry, {
    BilibiliService? service,
    LearningListService? learningListService,
    List<LearningListEntry>? playlist,
    OfflineVideoService? offlineVideoService,
    bool startFocusMode = false,
    PlaybackPreferencesService preferencesService =
        const PlaybackPreferencesService(),
  }) async {
    final String bvid = entry.bvid.trim();
    if (bvid.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('这条学习任务没有有效的视频编号')));
      return false;
    }
    final library = offlineVideoService ?? OfflineVideoService();
    final videoService =
        service ?? BilibiliVideoInfoService(offlineVideoService: library);
    try {
      var preferCache = false;
      try {
        preferCache = (await preferencesService.load()).preferOfflineCache;
      } catch (_) {
        // A broken preference must not prevent playback.
      }
      final video = await lookupLearningVideo(
        entry,
        videoService: videoService,
        offlineVideoService: library,
        preferCache: preferCache,
      );
      if (!context.mounted) {
        return false;
      }
      if (!video.parts.any((part) => part.cid == entry.partCid)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('原分 P 已失效，请重新选择；旧任务进度保留。')),
        );
        await LearningAddSheet.show(
          context,
          video: video,
          service: learningListService ?? LearningListService(),
        );
        return false;
      }
      if (startFocusMode) {
        await _startPartFocus(context, entry, _findPart(video, entry));
        if (!context.mounted) return false;
      }
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          // 播放页构建函数恢复学习任务的分P、时间点和同一份本机清单服务。
          builder: (BuildContext pageContext) => buildPlayerPage(
            video,
            entry,
            videoService: videoService,
            learningListService: learningListService,
            playlist: playlist,
            offlineVideoService: library,
            preferencesService: preferencesService,
          ),
        ),
      );
      return true;
    } on Object {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('暂时无法打开学习视频，请检查网络后重试')));
      }
      return false;
    }
  }

  /// 用真实分 P 的剩余时长启动专注，已有会话或时长不足时继续打开该节。
  static Future<void> _startPartFocus(
    BuildContext context,
    LearningListEntry entry,
    VideoPart part,
  ) async {
    final controller = FocusTimerScope.maybeOf(context);
    final duration = part.duration > Duration.zero
        ? part.duration
        : entry.duration;
    final remaining = duration - entry.position;
    if (controller == null || remaining < FocusSession.minimumPartDuration) {
      return;
    }
    await controller.initialize();
    if (!context.mounted || controller.hasActiveSession) return;
    await controller.startFocus(
      goal: '看完 ${part.title.isEmpty ? entry.title : part.title}',
      duration: remaining,
      sourceBvid: entry.bvid,
      sourceVideoTitle: entry.title,
      sourcePartCid: part.cid,
      sourcePartPageNumber: part.pageNumber,
      sourcePartTitle: part.title,
      sourcePosition: entry.position,
      mode: FocusSessionMode.part,
      targetBvid: entry.bvid,
      targetPartCid: part.cid,
    );
  }

  /// 按保存的 CID 创建播放器；未传整份清单时只播放所选任务，不能进入视频自带合集。
  static PlayerPage buildPlayerPage(
    VideoPreview video,
    LearningListEntry entry, {
    BilibiliService? videoService,
    LearningListService? learningListService,
    List<LearningListEntry>? playlist,
    OfflineVideoService? offlineVideoService,
    PlaybackPreferencesService? preferencesService,
  }) {
    final VideoPart part = _findPart(video, entry);
    return PlayerPage(
      video: video,
      playbackQueue: PlaybackQueue(
        title: '学习清单',
        items: (playlist ?? [entry]).map(
          (item) => PlaybackQueueItem(
            bvid: item.bvid,
            title: '${item.title} · P${item.partPageNumber} ${item.partTitle}',
            learningEntry: item,
          ),
        ),
      ),
      bilibiliService: videoService,
      learningListService: learningListService,
      offlineVideoService: offlineVideoService,
      playbackPreferencesService: preferencesService,
      learningContinuationScope: playlist
          ?.map((entry) => entry.stableId)
          .toSet(),
      initialPartCid: part.cid,
      initialPosition: entry.position,
      initialPositionSource: PlayerInitialPositionSource.learning,
    );
  }

  /// 按 CID 找回同一分 P；页码变化不会把旧进度应用到其他分 P。
  static VideoPart _findPart(VideoPreview video, LearningListEntry entry) {
    if (video.bvid != entry.bvid.trim()) {
      throw const BilibiliLookupException('视频编号与学习任务不匹配。');
    }
    for (final VideoPart part in video.parts) {
      if (part.cid == entry.partCid) {
        return part;
      }
    }
    throw const BilibiliLookupException('原分 P 已失效，请重新选择');
  }
}
