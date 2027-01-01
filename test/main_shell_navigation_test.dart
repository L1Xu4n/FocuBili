import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:focubili/core/router/app_router.dart';
import 'package:focubili/features/focus/focus_timer_controller.dart';
import 'package:focubili/features/focus/focus_timer_scope.dart';
import 'package:focubili/features/learning/learning_list_page.dart';
import 'package:focubili/features/shell/main_shell.dart';
import 'package:focubili/features/subscriptions/subscription_updates_page.dart';
import 'package:focubili/services/subscription_onboarding_service.dart';
import 'package:focubili/services/subscription_service.dart';
import 'package:focubili/services/visual_preferences_service.dart';

import 'subscription_performance_probe_test.dart'
    show feedFixture, feedFixtureClock;

/// 在固定手机尺寸中创建主框架，并注入已经初始化的专注控制器。
Future<void> _pumpMainShell(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(420, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final FocusTimerController focusController = FocusTimerController(
    tickInterval: const Duration(days: 1),
  );
  addTearDown(focusController.dispose);
  await focusController.initialize();
  await tester.pumpWidget(
    MaterialApp(
      onGenerateRoute: AppRouter.onGenerateRoute,
      home: FocusTimerScope(
        controller: focusController,
        child: const MainShell(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 在固定平板横屏尺寸中创建主框架，验证工作台导航不会退化成手机切页。
Future<FocusTimerController> _pumpLandscapeMainShell(
  WidgetTester tester,
  SubscriptionService subscriptions,
  VisualPreferencesController visualPreferences,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1067, 600);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  final FocusTimerController focusController = FocusTimerController(
    tickInterval: const Duration(days: 1),
  );
  addTearDown(focusController.dispose);
  await focusController.initialize();
  await tester.pumpWidget(
    MaterialApp(
      onGenerateRoute: AppRouter.onGenerateRoute,
      home: FocusTimerScope(
        controller: focusController,
        child: VisualPreferencesScope(
          controller: visualPreferences,
          child: MainShell(subscriptionService: subscriptions),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return focusController;
}

/// 注册主框架的系统返回和隐藏输入焦点回归测试。
void main() {
  /// 每项测试清空本机偏好，避免学习清单或搜索历史影响页面状态。
  setUp(() {
    SharedPreferences.setMockInitialValues({
      SubscriptionOnboardingService.choiceKey: 'declined',
    });
    // 主框架账号读取使用空内存容器，不依赖系统凭据插件。
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
  });

  /// 验证搜索页和“我的”页先返回首页，只有首页把返回继续交给系统。
  testWidgets('一级子页系统返回首页且首页允许退出', (WidgetTester tester) async {
    await _pumpMainShell(tester);

    await tester.tap(find.byKey(const Key('home-start-search')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('search-back-button')), findsOneWidget);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('home-start-search')), findsOneWidget);

    await tester.tap(find.byKey(const Key('home-profile-button')));
    await tester.pumpAndSettle();
    final drawer = find.byKey(const Key('mobile-nav-drawer'));
    final profile = find.byKey(const Key('mobile-nav-item-profile'));
    final learning = find.byKey(const Key('mobile-nav-item-learning'));
    expect(drawer, findsOneWidget);
    expect(find.byKey(const Key('profile-back-button')), findsNothing);
    expect(
      find.byKey(const Key('home-scroll-hint')).hitTestable(),
      findsNothing,
    );
    expect(find.byType(LearningListPage, skipOffstage: false), findsNothing);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(drawer, findsNothing);
    expect(find.byKey(const Key('home-start-search')), findsOneWidget);

    await tester.tap(find.byKey(const Key('home-profile-button')));
    await tester.pumpAndSettle();
    await tester.tap(learning);
    await tester.pumpAndSettle();
    expect(drawer, findsNothing);
    expect(find.byType(LearningListPage), findsOneWidget);
    await tester.tap(find.byKey(const Key('mobile-library-avatar-btn')));
    await tester.pumpAndSettle();
    expect(drawer, findsOneWidget);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(drawer, findsNothing);
    expect(find.byType(LearningListPage), findsOneWidget);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('home-profile-button')));
    await tester.pumpAndSettle();
    await tester.tap(profile);
    await tester.pumpAndSettle();
    expect(drawer, findsNothing);
    expect(find.byKey(const Key('profile-back-button')), findsOneWidget);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('home-start-search')), findsOneWidget);

    expect(await tester.binding.handlePopRoute(), isFalse);
  });

  /// 验证离开搜索页会断开输入焦点，设置页返回后隐藏搜索框不会接收文字。
  testWidgets('设置页返回不会恢复隐藏搜索框焦点', (WidgetTester tester) async {
    await _pumpMainShell(tester);

    await tester.tap(find.byKey(const Key('home-start-search')));
    await tester.pumpAndSettle();
    final Finder visibleSearchInput = find.byKey(
      const Key('search-input-field'),
    );
    await tester.tap(visibleSearchInput);
    await tester.enterText(visibleSearchInput, '原有搜索');
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);

    await tester.tap(find.byKey(const Key('search-back-button')));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isFalse);

    await tester.tap(find.byKey(const Key('home-profile-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mobile-nav-item-profile')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('设置'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.text('个性化设置'), findsOneWidget);

    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    final TextField hiddenSearchInput = tester.widget<TextField>(
      find.byKey(const Key('search-input-field'), skipOffstage: false),
    );
    expect(hiddenSearchInput.focusNode?.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);

    await tester.tap(find.byKey(const Key('profile-back-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home-start-search')));
    await tester.pumpAndSettle();
    final TextField restoredSearchInput = tester.widget<TextField>(
      find.byKey(const Key('search-input-field')),
    );
    expect(restoredSearchInput.controller?.text, '原有搜索');

    await tester.dragFrom(const Offset(418, 420), const Offset(-250, 0));
    await tester.pumpAndSettle();
    final drawer = find.byKey(const Key('mobile-nav-drawer'));
    expect(drawer, findsOneWidget);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(drawer, findsNothing);
    expect(visibleSearchInput, findsOneWidget);

    await tester.dragFrom(const Offset(418, 420), const Offset(-250, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mobile-nav-item-settings')));
    await tester.pumpAndSettle();
    expect(find.text('个性化设置'), findsOneWidget);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(drawer, findsNothing);
    expect(visibleSearchInput, findsOneWidget);
  });

  /// 验证平板侧栏固定，且订阅未读随专注开始和结束隐藏与恢复。
  testWidgets('平板横屏使用左侧一级导航', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({
      SubscriptionOnboardingService.choiceKey: 'declined',
      SubscriptionService.storageKey: feedFixture(count: 2, sourceCount: 1),
    });
    final subscriptions = SubscriptionService(clock: () => feedFixtureClock);
    addTearDown(subscriptions.dispose);
    final visualPreferences = VisualPreferencesController();
    addTearDown(visualPreferences.dispose);
    await visualPreferences.initialize();
    final focus = await _pumpLandscapeMainShell(
      tester,
      subscriptions,
      visualPreferences,
    );

    final Finder rail = find.byKey(const Key('workspace-navigation-rail'));
    final subscription = find.byKey(
      const Key('workspace-navigation-open-subscription'),
    );
    final badge = find.descendant(
      of: subscription,
      matching: find.byType(Badge),
    );
    final unread = find.descendant(
      of: rail,
      matching: find.bySemanticsLabel(RegExp('2 条未读')),
    );
    final semantics = tester.ensureSemantics();
    try {
      await tester.pump();
      expect(rail, findsOneWidget);
      expect(
        find.byKey(const Key('workspace-navigation-open-about')),
        findsOneWidget,
      );
      expect(subscription, findsOneWidget);
      expect(
        find.byType(SubscriptionUpdatesPage, skipOffstage: false),
        findsNothing,
      );
      expect(badge, findsOneWidget);
      expect(unread, findsOneWidget);
      expect(
        await focus.startFocus(
          goal: '验证护航',
          duration: const Duration(minutes: 25),
          startImmediately: true,
        ),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(subscription, findsOneWidget);
      expect(badge, findsNothing);
      expect(unread, findsNothing);
      expect(find.byKey(const Key('workspace-focus-timer')), findsOneWidget);
      await focus.endFocusEarly(reason: '结束验证');
      await tester.pumpAndSettle();
      expect(badge, findsOneWidget);
      expect(unread, findsOneWidget);
      expect(find.byKey(const Key('desktop-learning-dock')), findsOneWidget);
      expect(find.byKey(const Key('desktop-dock-collapse')), findsOneWidget);
      expect(await visualPreferences.setShowUnreadBadge(false), isTrue);
      await tester.pumpAndSettle();
      expect(badge, findsNothing);
      expect(unread, findsNothing);

      await tester.tap(find.descendant(of: rail, matching: find.text('搜索')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('search-workspace-layout')), findsOneWidget);
      expect(find.byKey(const Key('search-back-button')), findsNothing);
      expect(
        find.byKey(const Key('workspace-navigation-open-about')),
        findsOneWidget,
      );

      await tester.tap(find.descendant(of: rail, matching: find.text('我的')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('profile-workspace-layout')), findsOneWidget);
      expect(find.byKey(const Key('profile-back-button')), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });
}
