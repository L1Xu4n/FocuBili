import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/offline_download_task.dart';
import '../../models/playback_preferences.dart';
import '../../models/public_profile.dart';
import '../../models/video_preview.dart';
import '../../platform/app_platform.dart';
import '../../services/bilibili_service.dart';
import '../../services/download_notification_service.dart';
import '../../services/offline_cache_locations.dart';
import '../../services/offline_download_queue.dart';
import '../../services/offline_video_service.dart';
import '../../services/playback_preferences_service.dart';

typedef _PartId = (String, int);
typedef _CachePart = ({VideoPreview video, VideoPart part, _PartId id});
typedef _BatchResult = ({String message, bool succeeded});

/// Prepares ordinary video parts and adds the confirmed selection to the queue.
class VideoOfflineCacheBatchDialog extends StatefulWidget {
  /// Receives the same services used by the other batch destinations.
  const VideoOfflineCacheBatchDialog({
    super.key,
    required this.items,
    required this.videoService,
    required this.downloadQueue,
    required this.playbackPreferencesService,
    this.sourceIsCurrent,
  });

  final List<CreatorVideo> items;
  final BilibiliService videoService;
  final OfflineDownloadQueue downloadQueue;
  final PlaybackPreferencesService playbackPreferencesService;
  final bool Function()? sourceIsCurrent;

  /// Opens the picker and reports the actual queue-write results on the source page.
  static Future<bool> show(
    BuildContext context, {
    required List<CreatorVideo> items,
    required BilibiliService videoService,
    required OfflineDownloadQueue downloadQueue,
    required PlaybackPreferencesService playbackPreferencesService,
    bool Function()? sourceIsCurrent,
  }) async {
    final result = await showDialog<_BatchResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => VideoOfflineCacheBatchDialog(
        items: items,
        videoService: videoService,
        downloadQueue: downloadQueue,
        playbackPreferencesService: playbackPreferencesService,
        sourceIsCurrent: sourceIsCurrent,
      ),
    );
    if (result == null ||
        !context.mounted ||
        sourceIsCurrent?.call() == false) {
      return false;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(result.message)));
    return result.succeeded;
  }

  /// Owns loading, part selection, and confirmation for this dialog only.
  @override
  State<VideoOfflineCacheBatchDialog> createState() =>
      _VideoOfflineCacheBatchDialogState();
}

class _VideoOfflineCacheBatchDialogState
    extends State<VideoOfflineCacheBatchDialog> {
  final _videos = <String, List<_CachePart>>{};
  final _failed = <String, String>{};
  final _cached = <_PartId>{};
  final _selected = <_PartId>{};
  PreferredPlaybackQuality _quality = PreferredPlaybackQuality.p720;
  bool _loading = true;
  bool _saving = false;
  bool _closed = false;
  int _loaded = 0;
  int _total = 0;
  String? _message;

  /// Checks that an asynchronous result still belongs to the open picker.
  bool get _active => mounted && !_closed;

  /// Starts preparation as soon as the dialog opens.
  @override
  void initState() {
    super.initState();
    unawaited(_prepare());
  }

  /// Validates the app's active storage location before preparing or writing.
  Future<void> _checkStorage() async {
    if (AppPlatformDetector.current == AppPlatform.unsupported) {
      throw const OfflineVideoException('当前平台暂不支持离线缓存。');
    }
    final queue = widget.downloadQueue;
    final location = await queue.library.cacheLocations.activeId();
    if (location != null) {
      await queue.library.cacheLocations.requireRoot(location);
    }
    await queue.initialize();
    if (queue.storageError case final message?) {
      throw OfflineVideoException(message);
    }
  }

  /// Loads the shared queue, verified cached files, and the playback default.
  Future<void> _prepare() async {
    try {
      await _checkStorage();
      if (!_active) return;
      final queue = widget.downloadQueue;
      final downloads = await queue.library.loadDownloads();
      if (!_active) return;
      final preferences = await widget.playbackPreferencesService.load();
      if (!_active) return;
      _cached.addAll(downloads.map((entry) => (entry.bvid, entry.cid)));
      _quality = preferences.wifiDefaultQuality;
      await _loadDetails(widget.items);
    } catch (error) {
      if (!_active) return;
      setState(() {
        _loading = false;
        _message = switch (error) {
          OfflineCacheLocationException() => error.message,
          OfflineVideoException() => error.message,
          _ => '无法读取离线缓存设置，请检查存储位置后重试。',
        };
      });
    }
  }

  /// Resolves details in input order and retains successful rows across retries.
  Future<void> _loadDetails(List<CreatorVideo> items) async {
    setState(() {
      _loading = true;
      _loaded = 0;
      _total = items.length;
    });
    for (final item in items) {
      try {
        final video = await widget.videoService.lookupVideo(item.bvid);
        if (!_active) return;
        if (video.isCourse) {
          throw const OfflineVideoException('课程请使用播放器的独立下载入口。');
        }
        final seen = <int>{};
        final parts = [
          for (final part
              in video.parts.isEmpty ? [video.initialPart] : video.parts)
            if (part.cid > 0 && seen.add(part.cid))
              (video: video, part: part, id: (video.bvid, part.cid)),
        ];
        if (video.bvid != item.bvid || parts.isEmpty) {
          throw const OfflineVideoException('视频缺少有效的分 P 信息。');
        }
        final initial = (video.bvid, video.initialPart.cid);
        setState(() {
          _failed.remove(item.bvid);
          _videos[item.bvid] = parts;
          if (seen.contains(initial.$2) &&
              !_unavailable().containsKey(initial)) {
            _selected.add(initial);
          }
        });
      } catch (error) {
        if (!_active) return;
        setState(() {
          _failed[item.bvid] = error is OfflineVideoException
              ? error.message
              : '详情读取失败';
        });
      }
      setState(() => _loaded++);
    }
    setState(() => _loading = false);
  }

  /// Lists known files and task states by the same identity as the queue.
  Map<_PartId, String> _unavailable() => {
    for (final task in widget.downloadQueue.tasks)
      if (task.courseMid == null)
        (task.video.bvid, task.part.cid): switch (task.status) {
          DownloadTaskStatus.queued => '已在队列',
          DownloadTaskStatus.downloading => '下载中',
          DownloadTaskStatus.paused => '已暂停',
          DownloadTaskStatus.failed => '任务失败 · 可在队列重试',
          DownloadTaskStatus.completed => '已有任务 · 可在队列查看',
        },
    for (final id in _cached) id: '已缓存',
  };

  /// Replaces the selection with the requested eligible parts.
  void _select(Iterable<_PartId> ids, Map<_PartId, String> unavailable) {
    setState(() {
      _selected
        ..clear()
        ..addAll(ids.where((id) => !unavailable.containsKey(id)));
    });
  }

  /// Reuses the player's quality negotiation and atomic queue deduplication.
  Future<void> _enqueue(
    List<_CachePart> parts,
    Map<_PartId, String> unavailable,
  ) async {
    if (_saving) return;
    if (widget.sourceIsCurrent?.call() == false) {
      setState(() => _message = '视频选择已变化，请返回后重新选择。');
      return;
    }
    // Both the dialog lifetime and the source selection must survive the wait.
    bool isCurrent() => _active && widget.sourceIsCurrent?.call() != false;

    final selected = parts
        .where((part) => _selected.contains(part.id))
        .toList();
    final alreadyUnavailable = parts
        .where((part) => unavailable.containsKey(part.id))
        .length;
    final pending = selected
        .where((part) => !unavailable.containsKey(part.id))
        .toList();
    var added = 0;
    var selectedSkipped = 0;
    var failed = 0;
    var lowered = 0;
    setState(() {
      _saving = true;
      _message = null;
      _loaded = 0;
      _total = pending.length;
    });
    try {
      await _checkStorage();
    } catch (error) {
      if (!_active) return;
      setState(() {
        _saving = false;
        _message = error is OfflineCacheLocationException
            ? error.message
            : error is OfflineVideoException
            ? error.message
            : '缓存位置不可用，请检查后重试。';
      });
      return;
    }
    if (!_active) return;
    final queue = widget.downloadQueue;
    for (final entry in pending) {
      if (!isCurrent()) break;
      try {
        final available = await queue.library.availableQualities(
          entry.video,
          entry.part,
        );
        final effective = available
            .where((quality) => quality.id <= _quality.id)
            .fold<int>(
              0,
              (best, quality) => quality.id > best ? quality.id : best,
            );
        if (!isCurrent()) break;
        if (effective == 0) {
          failed++;
        } else {
          final task = await queue.enqueueOrdinaryIfMissingAndCurrent(
            entry.video,
            part: entry.part,
            quality: effective,
            isCurrent: isCurrent,
          );
          if (!isCurrent()) break;
          if (task == null) {
            selectedSkipped++;
          } else {
            added++;
            if (task.quality < _quality.id) lowered++;
          }
        }
      } catch (_) {
        failed++;
      }
      if (!isCurrent()) break;
      setState(() => _loaded++);
    }
    if (!mounted || _closed) return;
    if (!isCurrent()) {
      Navigator.of(context).pop();
      return;
    }
    if (added > 0) {
      unawaited(DownloadNotificationService.instance.requestPermission());
    }
    final skipped = alreadyUnavailable + selectedSkipped;
    final allFailed = added == 0 && selectedSkipped == 0 && failed > 0;
    Navigator.of(context).pop<_BatchResult>((
      succeeded: added > 0 || (failed == 0 && selectedSkipped > 0),
      message: [
        if (allFailed) '未能加入离线缓存队列，请重试' else '已加入离线缓存队列 $added 项',
        if (skipped > 0) '已有缓存或任务 $skipped 项',
        if (lowered > 0) '$lowered 项使用较低清晰度',
        if (_failed.isNotEmpty) '${_failed.length} 支视频详情未载入',
        if (failed > 0) '$failed 个分 P 未加入',
      ].join('，'),
    ));
  }

  /// Builds a scrollable picker with an always reachable confirmation row.
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.downloadQueue,
    builder: (context, _) {
      final unavailable = _unavailable();
      final parts = [for (final item in widget.items) ...?_videos[item.bvid]];
      final count = _selected
          .where((id) => !unavailable.containsKey(id))
          .length;
      final busy = _loading || _saving;
      return PopScope(
        canPop: !_saving,
        onPopInvokedWithResult: (popped, _) {
          if (popped) _closed = true;
        },
        child: AlertDialog(
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 16,
          ),
          scrollable: true,
          title: const Text('批量缓存'),
          content: SizedBox(
            width: 460,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (busy) ...[
                  Text(
                    _total == 0
                        ? '正在检查离线缓存位置'
                        : '${_saving ? '正在加入队列' : '正在读取视频详情'} $_loaded/$_total',
                  ),
                  const SizedBox(height: 8),
                  LinearProgressIndicator(
                    value: _total == 0 ? null : _loaded / _total,
                  ),
                ],
                if (_message case final message?) Text(message),
                if (!busy && parts.isNotEmpty) ...[
                  DropdownButton<PreferredPlaybackQuality>(
                    isExpanded: true,
                    itemHeight: null,
                    value: _quality,
                    items: [
                      for (final quality
                          in PreferredPlaybackQuality.values.reversed)
                        DropdownMenuItem(
                          value: quality,
                          child: Text(quality.label),
                        ),
                    ],
                    onChanged: (quality) => setState(() => _quality = quality!),
                  ),
                  const Text('下载清晰度 · 所选档位不可用时尝试较低档位'),
                  Wrap(
                    spacing: 4,
                    children: [
                      TextButton(
                        onPressed: () => _select(
                          parts
                              .where(
                                (entry) =>
                                    entry.part.cid ==
                                    entry.video.initialPart.cid,
                              )
                              .map((entry) => entry.id),
                          unavailable,
                        ),
                        child: const Text('默认 P'),
                      ),
                      TextButton(
                        onPressed: () => _select(
                          parts.map((entry) => entry.id),
                          unavailable,
                        ),
                        child: const Text('全部 P'),
                      ),
                      TextButton(
                        onPressed: () => _select(const [], unavailable),
                        child: const Text('清空选择'),
                      ),
                    ],
                  ),
                  Text('已选 $count 个分 P'),
                ],
                if (!busy)
                  for (final item in widget.items) ...[
                    if (_failed[item.bvid] case final message?)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(item.title),
                        subtitle: Text(message),
                      ),
                    if (_videos[item.bvid] case final group?) ...[
                      const Divider(),
                      Text(
                        group.first.video.title,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      for (final entry in group)
                        CheckboxListTile(
                          key: ValueKey(
                            'batch-cache-part-${entry.id.$1}-${entry.id.$2}',
                          ),
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(
                            'P${entry.part.pageNumber} ${entry.part.title}',
                          ),
                          subtitle: switch (unavailable[entry.id]) {
                            final status? => Text(status),
                            null => null,
                          },
                          value:
                              _selected.contains(entry.id) &&
                              !unavailable.containsKey(entry.id),
                          onChanged: unavailable.containsKey(entry.id)
                              ? null
                              : (checked) => setState(() {
                                  if (checked == true) {
                                    _selected.add(entry.id);
                                  } else {
                                    _selected.remove(entry.id);
                                  }
                                }),
                        ),
                    ],
                  ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: _saving ? null : () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
            if (!busy && _failed.isNotEmpty)
              TextButton(
                onPressed: () => unawaited(
                  _loadDetails([
                    for (final item in widget.items)
                      if (_failed.containsKey(item.bvid)) item,
                  ]),
                ),
                child: const Text('重试详情'),
              ),
            FilledButton(
              onPressed: busy || count == 0
                  ? null
                  : () => unawaited(_enqueue(parts, unavailable)),
              child: const Text('开始缓存'),
            ),
          ],
        ),
      );
    },
  );
}
