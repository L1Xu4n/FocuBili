import 'package:flutter/foundation.dart';

/// 标题栏浮动搜索提交的一次请求。
///
/// 用递增序号而不是只比较字符串：连续搜索同一个关键词也应当刷新结果。
class DesktopSearchRequest {
  const DesktopSearchRequest(this.query, this.serial);

  final String query;
  final int serial;
}

/// 把标题栏的提交转交给常驻的 SearchPage；主页和搜索页因此可以共存。
final ValueNotifier<DesktopSearchRequest?> desktopSearchSubmission =
    ValueNotifier<DesktopSearchRequest?>(null);

int _searchSerial = 0;

/// 提交一次标题栏搜索。
void submitDesktopSearch(String query) {
  final String normalized = query.trim();
  if (normalized.isEmpty) return;
  desktopSearchSubmission.value = DesktopSearchRequest(
    normalized,
    ++_searchSerial,
  );
}
