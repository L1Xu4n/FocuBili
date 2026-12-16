#ifndef RUNNER_WINDOWS_EXPERIENCE_H_
#define RUNNER_WINDOWS_EXPERIENCE_H_

#include <windows.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <functional>
#include <memory>

/// Owns image clipboard, native fullscreen and its shell integration.
class WindowsExperience {
 public:
  /// Registers the bridge against this runner window and its Flutter messenger.
  WindowsExperience(HWND window, flutter::BinaryMessenger* messenger,
                    std::function<void()> on_window_manager_ready = nullptr);
  /// Releases shell fullscreen state before window teardown.
  ~WindowsExperience();
  /// Handles activation/geometry changes without consuming normal window messages.
  void OnWindowMessage(UINT message, WPARAM wparam);
  /// Reports whether fullscreen currently owns the window geometry.
  bool IsFullscreenGeometryActive() const {
    return window_fullscreen_ || transitioning_fullscreen_;
  }
  /// Fits the fullscreen client area to the current display after a change.
  bool RefreshFullscreenGeometry(const RECT* preferred_rect = nullptr);

 private:
  struct SavedWindowState {
    LONG_PTR style = 0;
    LONG_PTR ex_style = 0;
    WINDOWPLACEMENT placement{};
    bool was_maximized = false;
    bool valid = false;  // Native changes may still require restoring this state.
  };

  /// Applies or restores native fullscreen on the window thread.
  bool SetWindowFullscreen(bool enabled);
  /// Restores the saved frame and reports whether the native changes succeeded.
  bool RestoreWindowState(const SavedWindowState& state,
                          bool fit_work_area = true);
  /// Rolls back a failed entry while the caller holds the transition guard.
  void RollbackFullscreenEntry();
  /// Reapplies and verifies fullscreen after an incomplete restoration.
  bool ReapplyFullscreenAfterFailedExit();
  /// Releases fullscreen resources without repositioning a closing window.
  void ClearFullscreenState();
  /// Marks fullscreen and protects its bottom trigger edge while this window is active.
  bool SetFullscreen(bool enabled);
  /// Installs the bottom-edge hook only while the fullscreen window owns foreground input.
  bool RefreshMouseGuard();
  /// Releases the hook immediately on focus loss, fullscreen exit or window teardown.
  void ReleaseMouseGuard();
  /// Moves only bottom-edge points inward or directly into the monitor below.
  bool GuardBottomEdge(const POINT& point);
  /// Filters edge movement before the shell can activate an auto-hidden taskbar.
  static LRESULT CALLBACK LowLevelMouseProc(int code, WPARAM message, LPARAM data);
  static WindowsExperience* active_mouse_guard_;
  HWND window_;
  std::function<void()> on_window_manager_ready_;
  SavedWindowState saved_state_;
  bool window_fullscreen_ = false;
  bool transitioning_fullscreen_ = false;
  bool pending_fullscreen_refresh_ = false;
  bool has_pending_refresh_rect_ = false;
  RECT pending_refresh_rect_{};
  HMONITOR current_fullscreen_monitor_ = nullptr;
  bool fullscreen_ = false;
  HHOOK mouse_hook_ = nullptr;
  HMONITOR fullscreen_monitor_ = nullptr;
  RECT fullscreen_screen_{};
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif
