import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Allows callers to load a test or application preference store.
typedef VisualPreferencesLoader = Future<SharedPreferences> Function();

/// The three presentation options, enabled for fresh and upgraded installs.
@immutable
class VisualPreferences {
  /// Creates a snapshot with the default V7 presentation options.
  const VisualPreferences({
    this.showUnreadBadge = true,
    this.showCoverProgress = true,
    this.tabularTime = true,
  });

  final bool showUnreadBadge;
  final bool showCoverProgress;
  final bool tabularTime;

  /// Replaces only the supplied options.
  VisualPreferences copyWith({
    bool? showUnreadBadge,
    bool? showCoverProgress,
    bool? tabularTime,
  }) {
    return VisualPreferences(
      showUnreadBadge: showUnreadBadge ?? this.showUnreadBadge,
      showCoverProgress: showCoverProgress ?? this.showCoverProgress,
      tabularTime: tabularTime ?? this.tabularTime,
    );
  }

  /// Compares the values so saving the current selection is a no-op.
  @override
  bool operator ==(Object other) =>
      other is VisualPreferences &&
      other.showUnreadBadge == showUnreadBadge &&
      other.showCoverProgress == showCoverProgress &&
      other.tabularTime == tabularTime;

  /// Hashes the same fields that participate in equality.
  @override
  int get hashCode =>
      Object.hash(showUnreadBadge, showCoverProgress, tabularTime);
}

/// Stores local appearance options under stable export and restore keys.
class VisualPreferencesService {
  /// Uses device preferences by default and accepts a test store or loader.
  const VisualPreferencesService({
    SharedPreferences? preferences,
    VisualPreferencesLoader? preferencesLoader,
  }) : _preferences = preferences,
       _preferencesLoader = preferencesLoader;

  static const showUnreadBadgeKey = 'appearance.show_unread_badge';
  static const showCoverProgressKey = 'appearance.show_cover_progress';
  static const tabularTimeKey = 'appearance.tabular_time';
  static final _pendingWrites = Expando<Future<void>>();

  final SharedPreferences? _preferences;
  final VisualPreferencesLoader? _preferencesLoader;

  /// Reads the three options, using the default for missing or invalid values.
  Future<VisualPreferences> load() async {
    final prefs = await _loadPreferences();
    final pending = _pendingWrites[prefs];
    if (pending != null) await pending;
    return VisualPreferences(
      showUnreadBadge: _readBool(prefs, showUnreadBadgeKey),
      showCoverProgress: _readBool(prefs, showCoverProgressKey),
      tabularTime: _readBool(prefs, tabularTimeKey),
    );
  }

  /// Saves a full snapshot and restores earlier values if a write fails.
  Future<void> save(VisualPreferences value) => _save({
    showUnreadBadgeKey: value.showUnreadBadge,
    showCoverProgressKey: value.showCoverProgress,
    tabularTimeKey: value.tabularTime,
  });

  /// Persists the unread badge option independently.
  Future<void> saveShowUnreadBadge(bool value) =>
      _save({showUnreadBadgeKey: value});

  /// Persists the cover progress option independently.
  Future<void> saveShowCoverProgress(bool value) =>
      _save({showCoverProgressKey: value});

  /// Persists the tabular time option independently.
  Future<void> saveTabularTime(bool value) => _save({tabularTimeKey: value});

  /// Reads one boolean without letting an old invalid value block the others.
  bool _readBool(SharedPreferences prefs, String key) {
    final value = prefs.get(key);
    return value is bool ? value : true;
  }

  /// Gets the injected store, the injected loader, or the default instance.
  Future<SharedPreferences> _loadPreferences() async =>
      _preferences ??
      await (_preferencesLoader?.call() ?? SharedPreferences.getInstance());

  /// Serializes writes across service instances sharing the same local store.
  Future<void> _save(Map<String, bool> values) async {
    final prefs = await _loadPreferences();
    final pending = _pendingWrites[prefs] ?? Future<void>.value();
    final write = pending.then((_) => _write(prefs, values));
    // Individual callers get the original error. The queue stays usable.
    _pendingWrites[prefs] = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    await write;
  }

  /// Captures previous values, including the key whose write was rejected.
  Future<void> _write(SharedPreferences prefs, Map<String, bool> values) async {
    final previous = <String, Object?>{};
    try {
      for (final entry in values.entries) {
        final oldValue = prefs.get(entry.key);
        if (oldValue == entry.value) continue;
        previous[entry.key] = oldValue;
        if (!await prefs.setBool(entry.key, entry.value)) {
          throw StateError('无法保存外观偏好 ${entry.key}');
        }
      }
    } on Object catch (error) {
      Object? rollbackError;
      for (final entry in previous.entries.toList().reversed) {
        try {
          if (!await _restore(prefs, entry.key, entry.value)) {
            rollbackError ??= StateError('无法恢复外观偏好 ${entry.key}');
          }
        } on Object catch (restoreError) {
          rollbackError ??= restoreError;
        }
      }
      if (rollbackError != null) {
        // SharedPreferences updates its cache before the platform write.
        await prefs.reload();
        throw StateError('外观偏好写入失败 ($error)，恢复失败 ($rollbackError)');
      }
      rethrow;
    }
  }

  /// Restores the exact old stored value or the absence of the key.
  Future<bool> _restore(SharedPreferences prefs, String key, Object? value) {
    return switch (value) {
      null => prefs.remove(key),
      bool value => prefs.setBool(key, value),
      int value => prefs.setInt(key, value),
      double value => prefs.setDouble(key, value),
      String value => prefs.setString(key, value),
      List<String> value => prefs.setStringList(key, value),
      _ => throw StateError('无法恢复外观偏好 $key 的原始类型'),
    };
  }
}

/// Makes local appearance changes immediately visible and rolls back failures.
class VisualPreferencesController extends ChangeNotifier {
  /// Creates the controller with an optional substitute persistence service.
  VisualPreferencesController({VisualPreferencesService? service})
    : _service = service ?? const VisualPreferencesService();

  final VisualPreferencesService _service;
  VisualPreferences _preferences = const VisualPreferences();
  Future<void>? _loading;
  bool _loaded = false;
  bool _saving = false;
  bool _disposed = false;

  /// The visible snapshot, including an optimistic change during persistence.
  VisualPreferences get preferences => _preferences;

  /// Whether the initial load has finished.
  bool get loaded => _loaded;

  /// Whether an appearance change is currently being written.
  bool get saving => _saving;

  /// Shares the initial read across all callers.
  Future<void> initialize() => _loading ??= _loadInitialPreferences();

  /// Updates the unread badge and returns whether the change was accepted.
  Future<bool> setShowUnreadBadge(bool value) => _update(
    (current) => current.copyWith(showUnreadBadge: value),
    () => _service.saveShowUnreadBadge(value),
  );

  /// Updates the cover progress and returns whether the change was accepted.
  Future<bool> setShowCoverProgress(bool value) => _update(
    (current) => current.copyWith(showCoverProgress: value),
    () => _service.saveShowCoverProgress(value),
  );

  /// Updates the time typography and returns whether the change was accepted.
  Future<bool> setTabularTime(bool value) => _update(
    (current) => current.copyWith(tabularTime: value),
    () => _service.saveTabularTime(value),
  );

  /// Starts with default options when the preference store cannot be read.
  Future<void> _loadInitialPreferences() async {
    if (_disposed) return;
    try {
      _preferences = await _service.load();
    } on Object {
      _preferences = const VisualPreferences();
    }
    _loaded = true;
    if (!_disposed) notifyListeners();
  }

  /// Publishes an optimistic value, then confirms or restores it.
  Future<bool> _update(
    VisualPreferences Function(VisualPreferences) change,
    Future<void> Function() save,
  ) async {
    if (!_loaded) await initialize();
    if (_saving || _disposed) return false;
    final previous = _preferences;
    final next = change(previous);
    if (next == previous) return true;
    _preferences = next;
    _saving = true;
    notifyListeners();
    try {
      await save();
      return true;
    } on Object {
      _preferences = previous;
      return false;
    } finally {
      _saving = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Stops notifications from work that finishes after the owner is disposed.
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Exposes the application-owned visual preferences to dependent widgets.
class VisualPreferencesScope
    extends InheritedNotifier<VisualPreferencesController> {
  /// Registers the controller and rebuilds dependents when its values change.
  const VisualPreferencesScope({
    super.key,
    required VisualPreferencesController controller,
    required super.child,
  }) : super(notifier: controller);

  /// Subscribes to the nearest controller when used inside a scope.
  static VisualPreferencesController? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<VisualPreferencesScope>()
        ?.notifier;
  }

  /// Subscribes to the required application-owned controller.
  static VisualPreferencesController of(BuildContext context) {
    final controller = maybeOf(context);
    assert(controller != null, 'No VisualPreferencesScope found in context.');
    return controller!;
  }
}
