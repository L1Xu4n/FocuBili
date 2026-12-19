/// 视频网格的统一度量：列数断点、间距与 16:9 封面高度。
///
/// 订阅、学习清单、UP 主页都用同一套数字，避免「同一个窗口里三处网格
/// 列数不同、卡片大小不一样」。断点按官方 PC 客户端的观感取：
/// 内容区（含左右 24 内边距）≥940 四列、680–940 三列、更窄两列，
/// 换算成「扣完内边距的可用宽度」就是 892 / 632。
abstract final class VideoGridMetrics {
  /// 内容区左右内边距。
  static const double pagePadding = 24;

  /// 列间距。
  static const double crossSpacing = 16;

  /// 行间距。
  static const double mainSpacing = 22;

  /// 封面圆角。
  static const double coverRadius = 8;

  /// 依据「可用宽度」（已扣左右内边距）决定列数。
  static int columnsFor(double availableWidth) {
    if (availableWidth >= 892) return 4;
    if (availableWidth >= 632) return 3;
    return 2;
  }

  /// 单卡宽度：可用宽度扣掉列间距后等分。
  static double cellWidth(double availableWidth, int columns) {
    final double width =
        (availableWidth - crossSpacing * (columns - 1)) / columns;
    return width < 120 ? 120 : width;
  }

  /// 16:9 封面高度。
  static double coverHeight(double cellWidth) => cellWidth * 9 / 16;
}
