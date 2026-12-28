import 'package:flutter_test/flutter_test.dart';

import 'package:focubili/models/danmaku_presentation_window.dart';
import 'package:focubili/models/player_overlay_data.dart';

/// 创建指定秒数的滚动弹幕，便于测试呈现窗口对时间点的筛选。
DanmakuEntry _entry(int seconds, String content) {
  return DanmakuEntry(
    position: Duration(seconds: seconds),
    content: content,
    color: 0xFFFFFF,
    mode: 1,
  );
}

/// 验证晚到片段、重新开启和进度跳转都只让后续弹幕从右侧完整进入。
void main() {
  test('当前片段晚到时丢弃已经错过的历史弹幕', () {
    final DanmakuPresentationWindow window = DanmakuPresentationWindow();
    final List<DanmakuEntry> entries = <DanmakuEntry>[
      _entry(205, '历史一'),
      _entry(211, '历史二'),
      _entry(212, '当前边界'),
      _entry(213, '未来弹幕'),
    ];

    window.prepareSegment(
      segmentIndex: 1,
      currentPosition: const Duration(seconds: 212),
    );
    final List<DanmakuEntry> visible = window.filterEntries(
      segmentIndex: 1,
      entries: entries,
    );

    expect(visible.map((DanmakuEntry entry) => entry.content), <String>[
      '当前边界',
      '未来弹幕',
    ]);
    expect(
      DanmakuTimeline.horizontalOffset(
        elapsed: Duration.zero,
        canvasWidth: 1200,
        textWidth: 180,
      ),
      1200,
    );
  });

  test('提前下载的下一片段仍保留片段开头弹幕', () {
    final DanmakuPresentationWindow window = DanmakuPresentationWindow();
    final List<DanmakuEntry> entries = <DanmakuEntry>[
      _entry(360, '六分钟边界'),
      _entry(361, '下一秒'),
    ];

    window.prepareSegment(
      segmentIndex: 2,
      currentPosition: const Duration(minutes: 5, seconds: 50),
    );

    expect(
      window.filterEntries(segmentIndex: 2, entries: entries),
      same(entries),
    );
    expect(window.floorForSegment(2), DanmakuSegmentLoadResult.segmentDuration);
  });

  test('跳转或重新开启后用新位置替换旧呈现起点', () {
    final DanmakuPresentationWindow window = DanmakuPresentationWindow();
    final List<DanmakuEntry> entries = <DanmakuEntry>[
      _entry(30, '三十秒'),
      _entry(60, '一分钟'),
      _entry(90, '一分半'),
      _entry(120, '两分钟'),
    ];
    window.restartFrom(const Duration(seconds: 90));
    expect(
      window
          .filterEntries(segmentIndex: 1, entries: entries)
          .map((DanmakuEntry entry) => entry.content),
      <String>['一分半', '两分钟'],
    );

    window.restartFrom(const Duration(seconds: 60));
    expect(
      window
          .filterEntries(segmentIndex: 1, entries: entries)
          .map((DanmakuEntry entry) => entry.content),
      <String>['一分钟', '一分半', '两分钟'],
    );
  });

  test('淘汰片段和切换分P会释放呈现起点', () {
    final DanmakuPresentationWindow window = DanmakuPresentationWindow();
    window.restartFrom(const Duration(minutes: 7));
    expect(window.floorForSegment(2), const Duration(minutes: 7));

    window.forgetSegment(2);
    expect(window.floorForSegment(2), const Duration(minutes: 6));

    window.restartFrom(const Duration(minutes: 8));
    window.clear();
    expect(window.floorForSegment(2), const Duration(minutes: 6));
  });

  test('segment render window retains only its previous visible tail', () {
    final window = DanmakuSegmentRenderWindow();
    final oldEarly = _entry(340, 'old');
    final oldTail = _entry(359, 'tail');
    final nextStart = _entry(360, 'next');
    final nextTail = _entry(719, 'second tail');
    final thirdStart = _entry(720, 'third');
    const carry = Duration(seconds: 11);
    final first = <DanmakuEntry>[oldEarly, oldTail];
    final second = <DanmakuEntry>[nextStart, nextTail];
    final third = <DanmakuEntry>[thirdStart];

    List<DanmakuEntry> render(int seconds, List<DanmakuEntry> entries) =>
        window.entriesFor(
          position: Duration(seconds: seconds),
          currentEntries: entries,
          carryDuration: carry,
        );

    expect(render(359, first), same(first));
    final overlap = render(360, second);
    expect(overlap, [oldTail, nextStart, nextTail]);
    expect(render(361, second), same(overlap));
    expect(render(371, second), same(second));
    expect(render(719, second), same(second));
    expect(render(720, third), [nextTail, thirdStart]);
    expect(render(731, third), same(third));
  });

  test('late next segment can arrive without discarding the old tail', () {
    final window = DanmakuSegmentRenderWindow();
    final tail = _entry(359, 'tail');
    final next = _entry(362, 'next');
    const carry = Duration(seconds: 11);
    List<DanmakuEntry> render(int seconds, List<DanmakuEntry> entries) =>
        window.entriesFor(
          position: Duration(seconds: seconds),
          currentEntries: entries,
          carryDuration: carry,
        );

    render(359, [tail]);
    expect(render(360, const []), [tail]);
    expect(render(362, [next]), [tail, next]);
    window.clear(); // Explicit seek/disable/part change starts a new epoch.
    expect(render(362, [next]), [next]);
    expect(render(720, const []), isEmpty);
  });

  test('seeking back resets stale future segment floors', () {
    final window = DanmakuPresentationWindow();
    window.restartFrom(const Duration(seconds: 380));
    expect(window.floorForSegment(2), const Duration(seconds: 380));
    window.restartFrom(const Duration(seconds: 350));
    expect(window.floorForSegment(2), const Duration(seconds: 360));
    expect(window.floorForSegment(1), const Duration(seconds: 350));
  });
}
