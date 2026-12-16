import 'package:focubili/core/theme/app_theme.dart';
import 'package:focubili/core/theme/v7_palette.dart';
import 'package:focubili/core/widgets/settings_icon_slot.dart';
import 'package:focubili/core/widgets/v7_surface.dart';
import 'package:focubili/features/profile/settings_search_section.dart';
import 'package:focubili/services/visual_preferences_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const _presets = [
  (
    0xFF1677FF,
    Color(0xFF2B5CE6),
    Color(0xFF3C6DF0),
    Color(0xFF3366EA),
    Color(0xFF4476F2),
    Color(0xFF7EA9FF),
  ),
  (
    0xFFCE2D35,
    Color(0xFFC82D35),
    Color(0xFFD93B43),
    Color(0xFFCE3840),
    Color(0xFFDF4951),
    Color(0xFFFF8087),
  ),
  (
    0xFFFB7299,
    Color(0xFFD94378),
    Color(0xFFE85488),
    Color(0xFFDA487C),
    Color(0xFFE95B8E),
    Color(0xFFFF8AB3),
  ),
  (
    0xFFC2188B,
    Color(0xFFAE267A),
    Color(0xFFC1348B),
    Color(0xFFB63284),
    Color(0xFFC74295),
    Color(0xFFF286C8),
  ),
  (
    0xFFFF7043,
    Color(0xFFD2522E),
    Color(0xFFE2623E),
    Color(0xFFD45836),
    Color(0xFFE36947),
    Color(0xFFFF987A),
  ),
  (
    0xFF00A870,
    Color(0xFF0F855E),
    Color(0xFF18986E),
    Color(0xFF148B64),
    Color(0xFF1E9E74),
    Color(0xFF49D9A6),
  ),
  (
    0xFF00B8D4,
    Color(0xFF0C7D99),
    Color(0xFF158FAE),
    Color(0xFF1285A2),
    Color(0xFF1D97B5),
    Color(0xFF56D4F0),
  ),
  (
    0xFF7C4DFF,
    Color(0xFF614CE0),
    Color(0xFF725EEE),
    Color(0xFF6753E4),
    Color(0xFF7865F0),
    Color(0xFFACA0FF),
  ),
];

/// Computes the WCAG contrast ratio for two opaque colors.
double _contrast(Color a, Color b) {
  final first = a.computeLuminance();
  final second = b.computeLuminance();
  return first >= second
      ? (first + 0.05) / (second + 0.05)
      : (second + 0.05) / (first + 0.05);
}

/// Rejects one write without changing the backing preference store.
class _RejectOneWriteStore extends InMemorySharedPreferencesStore {
  /// Starts with an existing badge preference to exercise rollback.
  _RejectOneWriteStore()
    : super.withData({'flutter.appearance.show_unread_badge': true});

  String? rejectKey;

  /// Reports the same false result as a failed native write.
  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == rejectKey) {
      rejectKey = null;
      return false;
    }
    return super.setValue(valueType, key, value);
  }
}

/// Checks the V7 palette and the visual preference contract for consumers.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// Confirms all eight raw mappings and their readable presentation roles.
  test('V7 preserves both preset palettes and readable text', () {
    for (final (id, light, lightTop, darkFill, darkTop, darkText) in _presets) {
      for (final brightness in Brightness.values) {
        final seedColor = Color(id);
        final dark = brightness == Brightness.dark;
        final theme = dark
            ? AppTheme.dark(seedColor: seedColor)
            : AppTheme.light(seedColor: seedColor);
        final tokens = theme.extension<V7ThemeTokens>()!;
        expect(theme.extension<AppThemeAccent>()?.seedColor, seedColor);
        expect(tokens.accent, dark ? darkText : light);
        expect(tokens.accentFill, dark ? darkFill : light);
        expect(tokens.accentFillTop, dark ? darkTop : lightTop);
        expect(tokens.onAccent, Colors.white);
        expect(tokens.bg, Color(dark ? 0xFF11151D : 0xFFF9FAFC));
        expect(tokens.railBg, Color(dark ? 0xFF0D1017 : 0xFFF3F5F9));
        expect(tokens.surface, Color(dark ? 0xFF181E2A : 0xFFFFFFFF));
        expect(theme.scaffoldBackgroundColor, tokens.bg);
        expect(theme.cardTheme.color, tokens.surface);
        final soft = Color.alphaBlend(tokens.accentSoft, tokens.surface);
        for (final backdrop in [tokens.bg, tokens.surface, soft]) {
          expect(_contrast(tokens.accentText, backdrop), greaterThan(4.5));
          expect(_contrast(tokens.text, backdrop), greaterThan(4.5));
        }
        for (final step in [0.0, 0.5, 1.0]) {
          final fill = Color.lerp(
            tokens.buttonFill,
            tokens.buttonFillTop,
            step,
          )!;
          expect(_contrast(tokens.onAccent, fill), greaterThan(4.5));
        }
      }
    }
    final coral = V7ThemeTokens.resolve(
      brightness: Brightness.light,
      seedColor: const Color(0xFFFF7043),
    );
    expect(_contrast(coral.onAccent, coral.accentFillTop), lessThan(4.5));
    expect(coral.buttonFillTop, isNot(coral.buttonFill));
  });

  /// Exercises custom colors at both luminance extremes and with legacy alpha.
  test('custom seeds produce opaque, readable accents in both modes', () {
    for (final brightness in Brightness.values) {
      for (final seed in [const Color(0x80F6ED02), const Color(0xFF02030A)]) {
        final tokens = V7ThemeTokens.resolve(
          brightness: brightness,
          seedColor: seed,
        );
        expect(tokens.accent.a, 1);
        expect(_contrast(tokens.accentText, tokens.surface), greaterThan(4.5));
        expect(
          _contrast(tokens.buttonFillTop, tokens.onAccent),
          greaterThan(4.5),
        );
      }
    }
  });

  /// Verifies copying explicit roles and interpolating color and depth.
  test('copyWith and lerp preserve or blend V7 theme roles', () {
    final light = V7ThemeTokens.resolve(brightness: Brightness.light);
    final dark = V7ThemeTokens.resolve(brightness: Brightness.dark);
    final copy = light.copyWith(
      bg: Colors.pink,
      buttonFill: Colors.blue,
      cardShadows: const [],
    );
    expect(copy.bg, Colors.pink);
    expect(copy.buttonFill, Colors.blue);
    expect(copy.surface, light.surface);
    expect(copy.cardShadows, isEmpty);
    expect(copy.sheetShadows, light.sheetShadows);
    expect(light.lerp(null, 0.5), same(light));
    final middle = light.lerp(dark, 0.5);
    expect(middle.bg, Color.lerp(light.bg, dark.bg, 0.5));
    expect(
      middle.buttonFillTop,
      Color.lerp(light.buttonFillTop, dark.buttonFillTop, 0.5),
    );
    expect(
      middle.cardShadows,
      BoxShadow.lerpList(light.cardShadows, dark.cardShadows, 0.5),
    );
    expect(
      middle.sheetShadows,
      BoxShadow.lerpList(light.sheetShadows, dark.sheetShadows, 0.5),
    );
  });

  /// Checks the standalone fallback and standard settings semantics together.
  testWidgets('icon slots keep setting tiles searchable', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      V7ThemeTokens? fallback;
      var changed = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            colorScheme: const ColorScheme.dark(primary: Color(0xFFFB7299)),
          ),
          themeMode: ThemeMode.light,
          home: Scaffold(
            body: Builder(
              builder: (context) {
                fallback = V7ThemeTokens.of(context);
                return SettingsSearchSection(
                  icon: Icons.settings,
                  title: '外观',
                  query: '显示',
                  children: [
                    const ListTile(
                      leading: SettingsIconSlot(icon: Icons.photo_outlined),
                      title: Text('显示封面'),
                    ),
                    SwitchListTile(
                      secondary: const SettingsIconSlot(
                        icon: Icons.notifications_outlined,
                        compact: true,
                        foregroundColor: Colors.cyan,
                      ),
                      title: const Text('显示未读角标'),
                      value: false,
                      onChanged: (value) => changed = value,
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
      expect(fallback?.accent, const Color(0xFFFF8AB3));
      expect(fallback?.bg, const Color(0xFF11151D));
      final slots = find.byType(SettingsIconSlot);
      expect(tester.getSize(slots.first), const Size(28, 28));
      expect(tester.getSize(slots.last), const Size(26, 26));
      final icon = tester.widget<Icon>(
        find.byIcon(Icons.notifications_outlined),
      );
      expect(icon.size, 15);
      expect(icon.color, Colors.cyan);
      expect(find.bySemanticsLabel('显示未读角标'), findsOneWidget);
      await tester.tap(find.text('显示未读角标'));
      expect(changed, isTrue);
    } finally {
      semantics.dispose();
    }
  });

  /// Ensures the gradient button still has the native disabled behavior.
  testWidgets('V7 primary button keeps enabled and disabled semantics', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    try {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(seedColor: const Color(0xFFFF7043)),
          home: Scaffold(
            body: Column(
              children: [
                V7PrimaryButton(
                  onPressed: () => taps++,
                  child: const Text('开始'),
                ),
                const V7PrimaryButton(onPressed: null, child: Text('暂停')),
              ],
            ),
          ),
        ),
      );
      final disabled = find.widgetWithText(FilledButton, '暂停');
      expect(tester.widget<FilledButton>(disabled).onPressed, isNull);
      expect(find.bySemanticsLabel('暂停'), findsOneWidget);
      await tester.tap(disabled, warnIfMissed: false);
      await tester.tap(find.widgetWithText(FilledButton, '开始'));
      expect(taps, 1);
    } finally {
      semantics.dispose();
    }
  });

  /// Verifies defaults, the exact persisted keys, and cold reads.
  test('visual preferences round-trip under their appearance keys', () async {
    final prefs = await SharedPreferences.getInstance();
    final service = VisualPreferencesService(preferences: prefs);
    expect(await service.load(), const VisualPreferences());
    const updated = VisualPreferences(
      showUnreadBadge: false,
      showCoverProgress: false,
      tabularTime: false,
    );
    await service.save(updated);
    expect(prefs.getKeys(), {
      'appearance.show_unread_badge',
      'appearance.show_cover_progress',
      'appearance.tabular_time',
    });
    expect(prefs.getBool('appearance.show_unread_badge'), isFalse);
    expect(prefs.getBool('appearance.show_cover_progress'), isFalse);
    expect(prefs.getBool('appearance.tabular_time'), isFalse);
    await prefs.reload();
    expect(await const VisualPreferencesService().load(), updated);
  });

  /// Verifies rollback for a partially written snapshot and a live choice.
  test('a rejected write restores store and controller state', () async {
    final store = _RejectOneWriteStore()
      ..rejectKey = 'flutter.appearance.show_cover_progress';
    SharedPreferencesStorePlatform.instance = store;
    final service = VisualPreferencesService(
      preferencesLoader: SharedPreferences.getInstance,
    );
    await expectLater(
      service.save(
        const VisualPreferences(
          showUnreadBadge: false,
          showCoverProgress: false,
        ),
      ),
      throwsStateError,
    );
    expect(await service.load(), const VisualPreferences());
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    expect(prefs.getBool('appearance.show_unread_badge'), isTrue);
    expect(prefs.containsKey('appearance.show_cover_progress'), isFalse);

    final controller = VisualPreferencesController(service: service);
    addTearDown(controller.dispose);
    await controller.initialize();
    store.rejectKey = 'flutter.appearance.tabular_time';
    final result = controller.setTabularTime(false);
    expect(controller.preferences.tabularTime, isFalse);
    expect(controller.saving, isTrue);
    expect(await result, isFalse);
    expect(controller.preferences, const VisualPreferences());
    expect(controller.saving, isFalse);
    expect(prefs.containsKey('appearance.tabular_time'), isFalse);
    expect(await controller.setTabularTime(false), isTrue);
    expect((await service.load()).tabularTime, isFalse);
  });

  /// Verifies optional lookups and rebuilds from an inherited controller.
  testWidgets('visual scope rebuilds its dependents', (tester) async {
    final controller = VisualPreferencesController();
    addTearDown(controller.dispose);
    await tester.runAsync(controller.initialize);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            expect(VisualPreferencesScope.maybeOf(context), isNull);
            return VisualPreferencesScope(
              controller: controller,
              child: Builder(
                builder: (context) {
                  final scope = VisualPreferencesScope.of(context);
                  expect(scope, same(controller));
                  return Text(scope.preferences.showUnreadBadge ? '显示' : '隐藏');
                },
              ),
            );
          },
        ),
      ),
    );
    expect(find.text('显示'), findsOneWidget);
    final saved = await tester.runAsync(
      () => controller.setShowUnreadBadge(false),
    );
    expect(saved, isTrue);
    await tester.pump();
    expect(find.text('隐藏'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
