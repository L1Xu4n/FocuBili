import 'package:flutter/foundation.dart';

/// 左侧导航「订阅」上的未读角标。
///
/// 订阅页是主框架里常驻的同级页面，未读数来自订阅服务本身；
/// 订阅页每次刷新后写这个 notifier，导航栏直接监听即可，
/// 不需要把服务实例一路透传到 Rail 里。
final ValueNotifier<int> subscriptionUnreadBadge = ValueNotifier<int>(0);

/// 写入未读数；负数按 0 处理，避免出现「-1」角标。
void updateSubscriptionUnreadBadge(int unread) {
  final int next = unread < 0 ? 0 : unread;
  if (subscriptionUnreadBadge.value != next) {
    subscriptionUnreadBadge.value = next;
  }
}
