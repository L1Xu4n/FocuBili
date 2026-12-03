import 'package:flutter/material.dart';
import '../../models/public_profile.dart';
import '../../services/bilibili_account_data_service.dart';
import '../../services/app_favorites_service.dart';
import '../../services/bilibili_interaction_service.dart';
import '../../services/bilibili_service.dart';
import '../../services/learning_list_service.dart';
import '../../services/offline_download_queue.dart';
import '../../services/playback_preferences_service.dart';
import '../learning/learning_add_sheet.dart';
import 'video_offline_cache_batch_dialog.dart';
import 'video_save_destination_dialog.dart';
import 'video_favorites_batch_dialog.dart';

/// 视频列表的共同保存路径。
class VideoBatchActions {
  /// 为各保存目标配置现有服务，也允许调用方注入本机队列。
  VideoBatchActions({
    required this.learningService,
    required this.videoService,
    AppFavoritesService? appFavoritesService,
    BilibiliAccountDataService? accountService,
    BilibiliInteractionService? interactionService,
    OfflineDownloadQueue? downloadQueue,
    PlaybackPreferencesService? playbackPreferencesService,
  }) : appFavoritesService = appFavoritesService ?? AppFavoritesService(),
       accountService = accountService ?? BilibiliAccountDataService(),
       interactionService = interactionService ?? BilibiliInteractionService(),
       _downloadQueue = downloadQueue,
       playbackPreferencesService =
           playbackPreferencesService ?? const PlaybackPreferencesService();

  final LearningListService learningService;
  final BilibiliService videoService;
  final AppFavoritesService appFavoritesService;
  final BilibiliAccountDataService accountService;
  final BilibiliInteractionService interactionService;
  final OfflineDownloadQueue? _downloadQueue;
  final PlaybackPreferencesService playbackPreferencesService;

  /// Resolves the queue only when the offline cache destination is opened.
  OfflineDownloadQueue get downloadQueue =>
      _downloadQueue ?? OfflineDownloadQueue.instance;

  /// 验证选择来源并交给对应的保存弹窗处理。
  Future<bool> run(
    BuildContext context, {
    required List<CreatorVideo> videos,
    String ownerName = '',
    VideoSaveDestination? destination,
    bool Function()? sourceIsCurrent,
  }) async {
    final seen = <String>{};
    final items = videos
        .where((e) => e.bvid.isNotEmpty && seen.add(e.bvid))
        .toList(growable: false);
    if (items.isEmpty || sourceIsCurrent?.call() == false) return false;
    try {
      final target =
          destination ??
          await chooseVideoSaveDestination(context, count: items.length);
      if (!context.mounted || target == null) return false;
      if (sourceIsCurrent?.call() == false) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('投稿筛选已变化，请重新选择。')));
        return false;
      }
      if (target == VideoSaveDestination.learning) {
        final result = await LearningAddSheet.showSelectedVideos(
          context,
          items: items,
          canConfirm: sourceIsCurrent,
          service: learningService,
          videoService: videoService,
        );
        if (result == null || !context.mounted) return false;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '学习清单：新增 ${result.addedIds.length} 项、已有 ${result.existingIds.length} 项，原有进度已保留。',
            ),
          ),
        );
        return true;
      }
      if (target == VideoSaveDestination.offlineCache) {
        return await VideoOfflineCacheBatchDialog.show(
          context,
          items: items,
          videoService: videoService,
          downloadQueue: downloadQueue,
          playbackPreferencesService: playbackPreferencesService,
          sourceIsCurrent: sourceIsCurrent,
        );
      }
      return await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (_) => VideoFavoritesBatchDialog(
              items: items,
              ownerName: ownerName,
              local: appFavoritesService,
              account: accountService,
              interactions: interactionService,
              details: videoService,
              sourceIsCurrent: sourceIsCurrent,
            ),
          ) ??
          false;
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('未完成保存，请检查后重试。')));
      }
      return false;
    }
  }
}
