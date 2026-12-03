import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'windows_experience_service.dart' show WindowsExperienceService;

/// Shares ownership of the Runner's fullscreen window across app routes.
class WindowsFullscreenCoordinator {
  /// Uses the Runner channel unless a test provides a replacement service.
  WindowsFullscreenCoordinator({
    WindowsExperienceService service = const WindowsExperienceService(),
  }) : _service = service;

  static final WindowsFullscreenCoordinator instance =
      WindowsFullscreenCoordinator();

  WindowsExperienceService _service;
  Future<void>? _queue;
  final Set<Object> _ownedTokens = <Object>{};
  final Set<Object> _externalTokens = <Object>{};
  bool _nativeFullscreenActive = false;
  bool _pendingExitRecovery = false;
  bool _needsNativeReentryCheck = false;

  /// Resets the coordinator after a test has drained its pending operations.
  @visibleForTesting
  void resetForTesting({WindowsExperienceService? service}) {
    _service = service ?? const WindowsExperienceService();
    _queue = null;
    _ownedTokens.clear();
    _externalTokens.clear();
    _nativeFullscreenActive = false;
    _pendingExitRecovery = false;
    _needsNativeReentryCheck = false;
  }

  /// Runs operations in order and leaves the queue usable after an error.
  Future<T> _enqueue<T>(Future<T> Function() operation) {
    final completer = Completer<T>();
    final Future<void>? previous = _queue;
    Future<void> run() async {
      try {
        completer.complete(await operation());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    }

    late final Future<void> tail;
    tail =
        (previous == null
                ? Future<void>.sync(run)
                : previous.then((_) => run()))
            .whenComplete(() {
              if (identical(_queue, tail)) {
                _queue = null;
              }
            });
    _queue = tail;
    return completer.future;
  }

  /// Joins the current fullscreen session or starts one for [token].
  Future<bool> acquire(Object token, {bool checkExternalFullscreen = false}) =>
      _enqueue(() async {
        if (_ownedTokens.contains(token) || _externalTokens.contains(token)) {
          return true;
        }
        if (_ownedTokens.isNotEmpty) {
          if (_needsNativeReentryCheck) {
            try {
              if (!await _service.setWindowFullscreen(true)) return false;
              _needsNativeReentryCheck = false;
            } on MissingPluginException {
              _needsNativeReentryCheck = false;
            } on PlatformException {
              return false;
            }
          }
          _ownedTokens.add(token);
          return true;
        }
        if (_externalTokens.isNotEmpty) {
          _externalTokens.add(token);
          return true;
        }
        if (_pendingExitRecovery) {
          try {
            if (!await _service.setWindowFullscreen(true)) {
              await _scheduleRecoveryIfNativeUnrestored();
              return false;
            }
          } on MissingPluginException {
            _pendingExitRecovery = false;
            _nativeFullscreenActive = false;
            _needsNativeReentryCheck = false;
            _externalTokens.add(token);
            return true;
          } on PlatformException {
            await _scheduleRecoveryIfNativeUnrestored();
            return false;
          }
          _pendingExitRecovery = false;
          _nativeFullscreenActive = true;
          _needsNativeReentryCheck = false;
          _ownedTokens.add(token);
          return true;
        }

        try {
          if (checkExternalFullscreen && await _service.isWindowFullscreen()) {
            _externalTokens.add(token);
            return true;
          }
          if (!await _service.setWindowFullscreen(true)) {
            await _scheduleRecoveryIfNativeUnrestored();
            return false;
          }
          _nativeFullscreenActive = true;
          _needsNativeReentryCheck = false;
          _ownedTokens.add(token);
          return true;
        } on MissingPluginException {
          _externalTokens.add(token);
          return true;
        } on PlatformException {
          await _scheduleRecoveryIfNativeUnrestored();
          return false;
        }
      });

  /// Releases [token] and restores the window when the last owner leaves.
  Future<bool> release(Object token, {bool dropOwnerOnFailure = false}) =>
      _enqueue(() async {
        if (_externalTokens.remove(token) || !_ownedTokens.contains(token)) {
          return true;
        }
        if (_ownedTokens.length > 1 || !_nativeFullscreenActive) {
          _ownedTokens.remove(token);
          return true;
        }
        if (await _exitNativeFullscreen()) {
          _ownedTokens.remove(token);
          return true;
        }
        if (dropOwnerOnFailure) {
          _ownedTokens.remove(token);
          _pendingExitRecovery = true;
          _needsNativeReentryCheck = false;
          unawaited(recoverPendingExit().catchError((Object _) => false));
        } else {
          _needsNativeReentryCheck = true;
        }
        return false;
      });

  /// Retries a failed exit while no page owns the fullscreen session.
  Future<bool> recoverPendingExit() => _enqueue(() async {
    if (!_pendingExitRecovery ||
        _ownedTokens.isNotEmpty ||
        !_nativeFullscreenActive) {
      return !_pendingExitRecovery;
    }
    return _exitNativeFullscreen();
  });

  /// Schedules native restore if a failed entry left an unrestored snapshot.
  Future<void> _scheduleRecoveryIfNativeUnrestored() async {
    var hasUnrestoredSnapshot = false;
    try {
      hasUnrestoredSnapshot = await _service.isWindowFullscreen();
    } catch (_) {
      return;
    }
    if (hasUnrestoredSnapshot) {
      _nativeFullscreenActive = true;
      _pendingExitRecovery = true;
      unawaited(recoverPendingExit().catchError((Object _) => false));
    }
  }

  /// Clears native ownership when the Runner confirms exit or is unavailable.
  Future<bool> _exitNativeFullscreen() async {
    try {
      if (!await _service.setWindowFullscreen(false)) return false;
    } on MissingPluginException {
      // Without a Runner, there is no native window to restore.
    } on PlatformException {
      return false;
    }
    _nativeFullscreenActive = false;
    _pendingExitRecovery = false;
    _needsNativeReentryCheck = false;
    return true;
  }
}
